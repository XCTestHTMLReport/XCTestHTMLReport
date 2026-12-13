#!/bin/bash
# The GitHub API calls behind .github/workflows/cut-release.yml's `publish`
# job: open the version pull request, wait for its required checks, merge it,
# tag the result. Each step of that job is one call of this script, so the
# token each step holds is the token the job gave it (see the workflow for why
# there are several). The decisions -- which checks are required, whether
# they passed -- are scripts/cut_release.py's, where they are tested.
#
# Usage: cut_release.sh open <base-sha>
#        cut_release.sh wait <pr>
#        cut_release.sh merge <pr> <head-sha> [--last]
#        cut_release.sh tag <sha>
#
# Reads GH_TOKEN, GH_REPO, VERSION, TAG, BRANCH and FILE from the environment,
# and writes its results as key=value lines to $GITHUB_OUTPUT. Every failure
# is a `::error::` line saying what to do next; nothing dies silently under
# `set -e` with only gh's message to go on.
#
# Every step resumes. Running the button again after a failure picks up an
# open pull request, a branch, or a commit already on it, rather than making a
# second one.
#
# THE VERSION BRANCH IS NEVER REBASED. When main moves under the pull request,
# `merge` closes it, deletes the branch, and opens a new one from main's tip.
# Rebasing or force-updating the branch onto a main that gained commits
# touching .github/workflows/ (a Renovate pin bump, say) is refused to a
# GitHub App without the Workflows permission, and the App does not have it
# and should not need it. Creating a branch at a commit already on main is not
# refused, and the one commit this adds touches Version.swift alone.

set -euo pipefail

: "${GH_REPO:?}" "${VERSION:?}" "${TAG:?}" "${BRANCH:?}" "${FILE:?}" "${GITHUB_OUTPUT:?}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(dirname "$HERE")"
WORK="${RUNNER_TEMP:-$(mktemp -d)}"
LINE="let version = \"${VERSION}\""

fail() {
  echo "::error::$*"
  exit 1
}

output() {
  echo "$1"
  echo "$1" >> "$GITHUB_OUTPUT"
}

# An open pull request from BRANCH into main carrying the version commit,
# opening whatever part of that is missing. The branch is made at <base>.
# With --fresh (a replacement), no existing pull request or branch is reused:
# the branch must be created at <base> now, or nothing is opened.
open_pr() {
  local base="$1" fresh="${2:-}" pr url
  # Same-repository pull requests only: --head matches the branch name alone,
  # and a fork can open a pull request from a branch of the same name.
  pr="$(gh pr list --head "$BRANCH" --base main --state open --json number,isCrossRepository \
    --jq '[.[] | select(.isCrossRepository | not)][0].number // empty')" \
    || fail "could not list the pull requests on ${BRANCH}"
  if [[ -n "$pr" && "$fresh" == "--fresh" ]]; then
    fail "#${pr} is still open on ${BRANCH} after it was closed. Close it and delete ${BRANCH}, then run this workflow again."
  elif [[ -n "$pr" ]]; then
    echo "pull request #${pr} is already open on ${BRANCH}"
    output "number=${pr}"
    return
  fi
  if [[ "$fresh" == "--fresh" ]] || ! gh api "repos/${GH_REPO}/git/ref/heads/${BRANCH}" > /dev/null 2>&1; then
    gh api -X POST "repos/${GH_REPO}/git/refs" -f ref="refs/heads/${BRANCH}" -f sha="$base" > /dev/null \
      || fail "could not create ${BRANCH} at ${base}. If the branch still exists, delete it, then run this workflow again."
  fi
  # Through the contents API rather than git push: GitHub makes and signs the
  # commit as the App, and no credential is written to disk.
  gh api "repos/${GH_REPO}/contents/${FILE}?ref=${BRANCH}" > "$WORK/file.json" \
    || fail "could not read ${FILE} on ${BRANCH}"
  if [[ "$(jq -r .content "$WORK/file.json" | base64 -d)" != "$LINE" ]]; then
    gh api -X PUT "repos/${GH_REPO}/contents/${FILE}" \
      -f message="Set the version to ${VERSION}" \
      -f content="$(printf '%s\n' "$LINE" | base64 -w0)" \
      -f sha="$(jq -r .sha "$WORK/file.json")" -f branch="$BRANCH" > /dev/null \
      || fail "could not commit ${FILE} to ${BRANCH}"
  fi
  url="$(gh pr create --base main --head "$BRANCH" \
    --title "Set the version to ${VERSION}" \
    --body "Opened by the Cut release workflow ([run](${GITHUB_SERVER_URL:-https://github.com}/${GH_REPO}/actions/runs/${GITHUB_RUN_ID:-0})). It is merged once main's required checks pass, and \`${TAG}\` is then created on the merge commit. Homebrew, Mint and \`swift build\` from the tag's tarball report what \`Version.swift\` says.")" \
    || fail "could not open a pull request from ${BRANCH}"
  echo "opened ${url}"
  output "number=${url##*/}"
}

# Until every check main's rulesets require has passed on the head of <pr>.
wait_for_checks() {
  local pr="$1" head status deadline=$((SECONDS + 100 * 60))
  head="$(gh pr view "$pr" --json headRefOid --jq .headRefOid)" || fail "could not read #${pr}"
  echo "waiting on #${pr} at ${head}"
  while :; do
    if gh api "repos/${GH_REPO}/rules/branches/main" > "$WORK/rules.json" \
      && gh api --paginate "repos/${GH_REPO}/commits/${head}/check-runs?per_page=100" \
        --jq '.check_runs[] | {id, name, status, conclusion, app_id: .app.id}' > "$WORK/runs.jsonl"; then
      status=0
      python3 "$SCRIPTS/cut_release.py" checks "$WORK/rules.json" "$WORK/runs.jsonl" > "$WORK/checks.txt" || status=$?
      if [[ "$status" == 0 ]]; then
        cat "$WORK/checks.txt"
        output "head=${head}"
        return
      elif [[ "$status" != 10 ]]; then
        cat "$WORK/checks.txt"
        fail "a required check failed on #${pr}. Re-run it there, or fix main, then run this workflow again: it picks the pull request up."
      fi
    else
      echo "could not read the checks this time; trying again"
    fi
    if (( SECONDS > deadline )); then
      cat "$WORK/checks.txt" 2> /dev/null || true
      fail "#${pr}'s required checks did not finish in time. Run this workflow again once they have: it picks the pull request up."
    fi
    sleep 60
  done
}

# Squash-merges <pr> at <head> when <head> sits on main's tip, so that what
# gets tagged is exactly the tree CI ran on. When main has moved, replaces the
# pull request with one on main's new tip and reports retry=true, unless this
# is the last attempt.
merge() {
  local pr="$1" head="$2" last="${3:-}" behind main files merged merged_tree head_tree
  behind="$(gh api "repos/${GH_REPO}/compare/main...${head}" --jq .behind_by)" \
    || fail "could not compare #${pr} with main"
  if [[ "$behind" != 0 ]]; then
    if [[ "$last" == "--last" ]]; then
      fail "main moved again while #${pr}'s checks ran. Run this workflow again when main is quiet: it replaces the pull request with one on main's tip."
    fi
    main="$(gh api "repos/${GH_REPO}/git/ref/heads/main" --jq .object.sha)" || fail "could not read main"
    echo "main moved ${behind} commit(s) while #${pr}'s checks ran; replacing it with a pull request on ${main}"
    gh pr close "$pr" --comment "main moved while the checks ran. Replaced by a pull request on main's tip, ${main}." > /dev/null \
      || fail "could not close #${pr}. Close it and delete ${BRANCH}, then run this workflow again."
    # A delete that fails leaves the old branch, and the replacement must not
    # be opened on it: open_pr --fresh then fails to create the branch, and
    # says so, rather than reusing a head that is still behind.
    gh api -X DELETE "repos/${GH_REPO}/git/refs/heads/${BRANCH}" > /dev/null 2>&1 || true
    open_pr "$main" --fresh
    output "retry=true"
    return
  fi
  # Merge only what this workflow opened: a head whose one difference from
  # main is the version line, whoever pushed to the branch since.
  files="$(gh api "repos/${GH_REPO}/compare/main...${head}" --jq '[.files[].filename] | join(",")')" \
    || fail "could not read what #${pr} changes"
  [[ "$files" == "$FILE" ]] \
    || fail "#${pr} changes ${files:-nothing}, not ${FILE} alone, so it is not the version pull request this workflow opens. It is not merged. Close it, delete ${BRANCH}, then run this workflow again."
  gh api "repos/${GH_REPO}/contents/${FILE}?ref=${head}" --jq .content | base64 -d > "$WORK/head-version" \
    || fail "could not read ${FILE} at ${head}"
  [[ "$(cat "$WORK/head-version")" == "$LINE" ]] \
    || fail "#${pr} does not set ${FILE} to exactly '${LINE}'. It is not merged. Close it, delete ${BRANCH}, then run this workflow again."
  merged="$(gh api -X PUT "repos/${GH_REPO}/pulls/${pr}/merge" \
    -f merge_method=squash -f sha="$head" \
    -f commit_title="Set the version to ${VERSION} (#${pr})" \
    -f commit_message="" --jq .sha)" \
    || fail "GitHub refused to merge #${pr} (above). Nothing is tagged; fix that, then run this workflow again."
  echo "merged #${pr} as ${merged}"
  gh api -X DELETE "repos/${GH_REPO}/git/refs/heads/${BRANCH}" > /dev/null 2>&1 || true
  # main can move in the instant between the comparison and the merge; the
  # squash commit then holds more than CI checked.
  # Read into variables first: a failed read inside [[ ]] would not stop the
  # script, and two empty answers would compare equal.
  merged_tree="$(gh api "repos/${GH_REPO}/git/commits/${merged}" --jq .tree.sha)" \
    || fail "merged #${pr} as ${merged}, but could not read its tree to check it, so it is not tagged. Once main's CI passes, run this workflow again: it tags main's tip."
  head_tree="$(gh api "repos/${GH_REPO}/git/commits/${head}" --jq .tree.sha)" \
    || fail "merged #${pr} as ${merged}, but could not read the checked head's tree, so it is not tagged. Once main's CI passes, run this workflow again: it tags main's tip."
  if [[ -z "$merged_tree" || "$merged_tree" != "$head_tree" ]]; then
    fail "main moved during the merge, so ${merged} is not the tree CI checked on #${pr}, and it is not tagged. The version is on main now: once main's CI passes, run this workflow again and it tags main's tip."
  fi
  output "sha=${merged}"
}

# Lightweight, like a tag pushed by hand, after the guard release.yml runs
# first, so a tag this makes is never one the release refuses.
tag() {
  local target="$1"
  gh api "repos/${GH_REPO}/contents/${FILE}?ref=${target}" --jq .content | base64 -d > "$WORK/Version.swift" \
    || fail "could not read ${FILE} at ${target}"
  python3 "$SCRIPTS/check_release_version.py" "$TAG" "$WORK/Version.swift"
  gh api -X POST "repos/${GH_REPO}/git/refs" -f ref="refs/tags/${TAG}" -f sha="$target" > /dev/null \
    || fail "could not create ${TAG} at ${target}. Is the release App on the \"release tags\" ruleset's bypass list (docs/releasing.md)?"
  echo "tagged ${target} as ${TAG}"
}

case "${1:-}" in
  open) open_pr "${2:?base sha}" ;;
  wait) wait_for_checks "${2:?pull request}" ;;
  merge) merge "${2:?pull request}" "${3:?head sha}" "${4:-}" ;;
  tag) tag "${2:?sha}" ;;
  *)
    echo "usage: cut_release.sh open <base-sha> | wait <pr> | merge <pr> <head> [--last] | tag <sha>" >&2
    exit 2
    ;;
esac
