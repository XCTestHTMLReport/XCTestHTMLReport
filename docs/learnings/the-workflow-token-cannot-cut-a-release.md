# The workflow token cannot cut a release

The obvious design for a release button is a workflow that commits the
version to `main`, tags it with its own `GITHUB_TOKEN`, and calls
`release.yml` as a reusable workflow, since a tag that token creates starts
no workflow. Here every part of that fails (#TBD):

- **`main`'s ruleset has no bypass actors.** Nothing pushes to it directly,
  admins included. The version has to arrive by pull request.
- **A pull request opened with `GITHUB_TOKEN` gets no CI.** Its required
  checks never report, so it never merges. The old bump job's pull requests
  only got checks because someone closed and reopened them (#549).
- **The `release tags` ruleset refuses it the tag.** Only admins may create
  `*.*.*` tags, and `github-actions[bot]` is not one.
- **`workflow_call` changes what the release records.** A called workflow
  runs with the caller's ref, `refs/heads/main`. The provenance attestation
  would then name `main`, and `gh attestation verify --source-ref
  refs/tags/vX.Y.Z` would fail. `pages-release.yml`, which listens for the
  tag push, would never run.

A GitHub App fixes all four. Its pull requests get CI, its tags start
workflows like a hand-pushed tag, and it can sit on one ruleset's bypass list
without opening the other. Its key lives in an environment that admits only
`main`. One thing a tag-push job then cannot do is read that key, because the
job's ref is the tag. So `release.yml` hands the bump to `bump-version.yml`
with a `workflow_dispatch`, the one event `GITHUB_TOKEN` can cause that still
starts a workflow.

**Before building on `GITHUB_TOKEN`, list every event the design needs it to
cause and every ruleset it must pass.**
