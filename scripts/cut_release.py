#!/usr/bin/env python3
"""The decisions behind the "Cut release" button, kept out of workflow shell.

`.github/workflows/cut-release.yml` and `bump-version.yml` call this for every
judgement they make, so each one can be tested here rather than discovered on
a release day:

  validate <version> <tags-file>
      Is <version> one the button may release? It must be semver (with or
      without a leading v), and sort above every v-prefixed release tag listed
      in <tags-file> (one ref or tag name per line, as `git ls-remote --tags`
      or the matching-refs API prints them). Equal means the tag exists.
      Prints tag=, version=, base_version= and prerelease= lines.

  checks <rules.json> <check-runs.jsonl>
      Has every status check that main's rulesets require passed on a commit?
      <rules.json> is `GET /repos/{repo}/rules/branches/main`; the second file
      holds one check run per line, {"id", "name", "status", "conclusion",
      "app_id"}. Exit 0 when all passed, 1 when one failed, 10 while any is
      still queued, running or not yet reported.

  next-pre <tag> <sha>
      The version main moves to after a stable release: the next patch, as a
      pre-release labelled with the released commit. v4.0.0 at 9c9c964...
      gives 4.0.1-pre.9c9c964, the shape the old bump job produced.

  current <version-file>
      Prints the version the file holds, read the way check_release_version.py
      reads it.

With --output FILE (before the subcommand), key=value lines are appended to
FILE, which is how a workflow step writes $GITHUB_OUTPUT; messages, including
`::error::` lines, always go to stdout so the runner sees them.
"""

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from check_release_version import CANDIDATE_TAG, STABLE_TAG, VERSION_LINE  # noqa: E402

PENDING = 10

# What GitHub itself accepts from a required check. A skipped job reports as
# "skipped" and satisfies the rule; neutral does too.
PASSING = {"success", "neutral", "skipped"}


def error(message):
    print(f"::error::{message}")
    return 1


# --- versions -------------------------------------------------------------


def parse(version):
    """(major, minor, patch, [pre-release identifiers]) or None."""
    tag = "v" + version
    if not (STABLE_TAG.match(tag) or CANDIDATE_TAG.match(tag)):
        return None
    core, _, pre = version.partition("-")
    major, minor, patch = (int(part) for part in core.split("."))
    return major, minor, patch, pre.split(".") if pre else []


def _identifier_key(identifier):
    # Semver 2.0.0, section 11: numeric identifiers compare numerically and
    # sort below alphanumeric ones, which compare in ASCII order.
    if identifier.isdigit():
        return (0, int(identifier), "")
    return (1, 0, identifier)


def precedence(version):
    """A sort key that orders versions as semver does."""
    major, minor, patch, pre = parse(version)
    # A release sorts above every pre-release of the same core.
    return (major, minor, patch, not pre, [_identifier_key(i) for i in pre])


def release_tags(lines):
    """Versions of every v-prefixed semver tag among `lines`."""
    found = []
    for line in lines:
        name = line.strip().split()[-1] if line.strip() else ""
        name = name.removeprefix("refs/tags/").removesuffix("^{}")
        if name.startswith("v") and parse(name[1:]):
            found.append(name[1:])
    return found


def validate(raw, tag_lines):
    version = raw.strip()
    if version.startswith("v"):
        version = version[1:]
    if not parse(version):
        return error(
            f"'{raw}' is not a version: expected X.Y.Z, or X.Y.Z-<pre-release> for a "
            "candidate (4.0.1, 4.1.0-rc.1)"
        ), None
    existing = release_tags(tag_lines)
    if version in existing:
        return error(f"v{version} already exists; a release is never cut twice"), None
    newest = max(existing, key=precedence, default=None)
    if newest and precedence(version) < precedence(newest):
        return error(
            f"{version} sorts below v{newest}, the newest release tag. The button cuts "
            "releases from main forward; tag an older line by hand (docs/releasing.md)."
        ), None
    prerelease = bool(parse(version)[3])
    return 0, {
        "tag": f"v{version}",
        "version": version,
        "base_version": version.partition("-")[0],
        "prerelease": "true" if prerelease else "false",
    }


def next_pre(tag, sha):
    if not STABLE_TAG.match(tag):
        return error(f"'{tag}' is not a stable release tag (vX.Y.Z); candidates get no bump"), None
    if len(sha) < 7 or any(c not in "0123456789abcdef" for c in sha.lower()):
        return error(f"'{sha}' is not a commit sha"), None
    major, minor, patch, _ = parse(tag[1:])
    return 0, {"version": f"{major}.{minor}.{patch + 1}-pre.{sha.lower()[:7]}"}


# --- required checks ------------------------------------------------------


def required_checks(rules):
    """[(context, integration_id or None)] from a rules-for-a-branch answer."""
    found = []
    for rule in rules:
        if rule.get("type") != "required_status_checks":
            continue
        for check in rule.get("parameters", {}).get("required_status_checks", []):
            entry = (check["context"], check.get("integration_id"))
            if entry not in found:
                found.append(entry)
    return found


def evaluate(required, runs):
    """(exit status, [lines]) for the required checks against the runs."""
    if not required:
        return 1, ["main's rulesets require no status checks, so there is nothing to call green"]
    failed, pending, passed = [], [], []
    for context, app_id in required:
        candidates = [
            run for run in runs if run.get("name") == context and (app_id is None or run.get("app_id") == app_id)
        ]
        if not candidates:
            pending.append(f"{context}: not reported yet")
            continue
        # A re-run adds a new check run under the same name; the newest counts.
        latest = max(candidates, key=lambda run: run.get("id", 0))
        if latest.get("status") != "completed":
            pending.append(f"{context}: {latest.get('status')}")
        elif latest.get("conclusion") in PASSING:
            passed.append(f"{context}: {latest.get('conclusion')}")
        else:
            failed.append(f"{context}: {latest.get('conclusion')}")
    lines = [f"failed  {line}" for line in failed] + [f"waiting {line}" for line in pending]
    lines += [f"passed  {line}" for line in passed]
    if failed:
        return 1, lines
    if pending:
        return PENDING, lines
    return 0, lines


def read_runs(path):
    with open(path, encoding="utf-8") as handle:
        return [json.loads(line) for line in handle if line.strip()]


# --- entry point ----------------------------------------------------------


def emit(values, output):
    lines = [f"{key}={value}" for key, value in values.items()]
    for line in lines:
        print(line)
    if output:
        with open(output, "a", encoding="utf-8") as handle:
            handle.write("".join(line + "\n" for line in lines))


USAGE = """usage: cut_release.py [--output FILE] validate <version> <tags-file>
       cut_release.py [--output FILE] checks <rules.json> <check-runs.jsonl>
       cut_release.py [--output FILE] next-pre <tag> <sha>
       cut_release.py [--output FILE] current <version-file>"""


def main(argv):
    args = argv[1:]
    output = None
    if len(args) >= 2 and args[0] == "--output":
        output, args = args[1], args[2:]
    if not args:
        print(USAGE, file=sys.stderr)
        return 2
    command, rest = args[0], args[1:]

    if command == "validate" and len(rest) == 2:
        with open(rest[1], encoding="utf-8") as handle:
            status, values = validate(rest[0], handle.read().splitlines())
    elif command == "next-pre" and len(rest) == 2:
        status, values = next_pre(rest[0], rest[1])
    elif command == "current" and len(rest) == 1:
        with open(rest[0], encoding="utf-8") as handle:
            found = VERSION_LINE.findall(handle.read())
        if len(found) != 1:
            return error(f'{rest[0]} must hold exactly one line of the form let version = "..."')
        status, values = 0, {"current": found[0]}
    elif command == "checks" and len(rest) == 2:
        with open(rest[0], encoding="utf-8") as handle:
            required = required_checks(json.load(handle))
        status, lines = evaluate(required, read_runs(rest[1]))
        for line in lines:
            print(line)
        return status
    else:
        print(USAGE, file=sys.stderr)
        return 2

    if status == 0:
        emit(values, output)
    return status


if __name__ == "__main__":
    sys.exit(main(sys.argv))
