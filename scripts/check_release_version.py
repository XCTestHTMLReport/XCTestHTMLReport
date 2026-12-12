#!/usr/bin/env python3
"""Refuse a stable release tag whose commit does not carry its own version.

The release workflow stamps the tag's version into `Version.swift` before it
builds, so the notarized binary always reports the right thing. Nobody else
gets that stamp: Homebrew, Mint and `swift build` from the release tarball all
build the tag's source as committed. v4.0.0 was tagged on a commit that still
said `let version = "4.0.0-pre"`, and that is what every source build of it
reported.

So for a stable tag, vX.Y.Z, the committed file must already read
`let version = "X.Y.Z"`, and this check fails the release before anything is
built when it does not. Run it before tagging, too: it reads the working tree,
so it answers the same question about the commit you are about to tag.

A candidate tag (vX.Y.Z-<pre-release>) is not held to this. Its source builds
are opt-in, and asking for a version-only pull request before every candidate
buys little; the workflow's stamp covers its binary. The file must still hold
the one line in its usual shape, because Homebrew's formula rewrites it with
`inreplace` matching /let version = ".*"/.

Usage: check_release_version.py <tag> [version-file]
       (the file defaults to Sources/XCTestHTMLReport/Version.swift)
Exit 0 when the file fits the tag, 1 with an `::error::` line otherwise.
"""

import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
VERSION_FILE = os.path.join("Sources", "XCTestHTMLReport", "Version.swift")

# Semver 2.0.0's core and pre-release grammar, as the release workflow's
# Generate Metadata step spells it, so a tag this passes is one it accepts.
_CORE = r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)"
_IDENT = r"(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)"
STABLE_TAG = re.compile(rf"^v({_CORE})$")
CANDIDATE_TAG = re.compile(rf"^v{_CORE}-{_IDENT}(\.{_IDENT})*$")
# The shape Homebrew's inreplace depends on, anchored to a whole line.
VERSION_LINE = re.compile(r'^let version = "(.*)"$', re.MULTILINE)


def error(message):
    print(f"::error::{message}")
    return 1


def main(argv):
    if len(argv) not in (2, 3):
        print("usage: check_release_version.py <tag> [version-file]", file=sys.stderr)
        return 2
    tag = argv[1]
    path = argv[2] if len(argv) == 3 else VERSION_FILE
    # The default is read from the repository, whatever the working directory,
    # and named relative to it in messages.
    full = path if len(argv) == 3 else os.path.join(REPO, path)
    try:
        with open(full, encoding="utf-8") as handle:
            text = handle.read()
    except OSError as exc:
        return error(f"cannot read {path}: {exc.strerror}")

    found = VERSION_LINE.findall(text)
    if len(found) != 1:
        return error(
            f'{path} must hold exactly one line of the form let version = "...", '
            f"and holds {len(found)}"
        )
    committed = found[0]

    stable = STABLE_TAG.match(tag)
    if stable:
        expected = stable.group(1)
        if committed != expected:
            return error(
                f'{tag} is a stable release, but {path} says let version = "{committed}". '
                f'Land a pull request setting it to "{expected}", then tag that commit.'
            )
        print(f"{tag}: {path} says {committed}")
        return 0
    if CANDIDATE_TAG.match(tag):
        print(f"{tag} is a candidate; {path} says {committed}, and the workflow stamps the tag's version")
        return 0
    return error(f"'{tag}' is not a release tag: expected vX.Y.Z or vX.Y.Z-<pre-release>")


if __name__ == "__main__":
    sys.exit(main(sys.argv))
