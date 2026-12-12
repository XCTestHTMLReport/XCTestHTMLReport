# Source builds skip the release workflow's version stamp

`release.yml` writes the tag's version into `Version.swift` before it builds,
and checks the binary's `--version` against the tag. That proves the attached
binary only. Homebrew, Mint and `swift build` from the release tarball build
the tag's source as committed, and v4.0.0's said `4.0.0-pre`: every source
build of 4.0.0 reported that, while the release run printed 4.0.0.

Homebrew worked around it in the formula with an `inreplace` of
`/let version = ".*"/` (Homebrew/homebrew-core#331702), so that line's shape is
now an interface.

**A stable tag must point at a commit that already says `X.Y.Z`.**
`scripts/check_release_version.py` refuses one that does not, first thing in the
release run, and `docs/releasing.md` step 3 sets the version before tagging.
When a workflow fixes up the tree before building, ask who else builds that
tree without the fix-up.
