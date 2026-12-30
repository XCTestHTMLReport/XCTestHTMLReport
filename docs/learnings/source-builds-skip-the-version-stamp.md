# Source builds skip the release workflow's version stamp

`release.yml` writes the tag's version into `Version.swift` before it builds,
and checks the binary's `--version` against the tag. That proves the attached
binary only. Homebrew, Mint and `swift build` from the release tarball build
the tag's source as committed, and v4.0.0's said `4.0.0-pre`: every source
build of 4.0.0 reported that, while the release run printed 4.0.0.

Homebrew's formula does not correct it: it runs `swift build` on the source as
it is, with no `inreplace` of the version. The line's shape matters to this
repository's own scripts, `check_release_version.py` and `cut_release.py`, which
read it.

**A stable tag must point at a commit that already says `X.Y.Z`.**
`scripts/check_release_version.py` refuses one that does not, first thing in the
release run, and `docs/releasing.md` step 3 sets the version before tagging.
When a workflow fixes up the tree before building, ask who else builds that
tree without the fix-up.
