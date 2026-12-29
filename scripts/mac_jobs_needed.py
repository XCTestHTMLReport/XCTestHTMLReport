#!/usr/bin/env python3
"""Say whether a pull request needs the Mac jobs, or changes only documentation.

Prints `needed=false` when no Mac job reads any changed file, else
`needed=true`. The jobs run whenever this is not sure: a file it does not know,
no changed file at all, or a git error.

Run it on the merge commit that GitHub checks out for a pull request, with its
parents (`fetch-depth: 2`). The first parent is the base branch.

Documentation is `docs/`, `site/` and every `.md` file, except in the folders
below. The checks that do read documentation are in lint.yml, which has no Mac
job and always runs. Before a Mac job or a Swift test starts to read one of
these files, take that file out of the exception here.

Usage: mac_jobs_needed.py [repo-root]   (defaults to the current directory)
"""

import subprocess
import sys

DOCUMENTATION = ("docs/", "site/")
# A build, a test or a cache key takes these folders whole.
INPUTS = ("Sources/", "Tests/", "XCTestHTMLReportSampleApp/", "DemoApp/", "visual/")


def is_documentation(path):
    if path.startswith(DOCUMENTATION):
        return True
    return path.endswith(".md") and not path.startswith(INPUTS)


def changed_files(root):
    # Fails unless HEAD is a merge: on any other commit, the diff with the first
    # parent would leave out the earlier commits of the branch.
    subprocess.run(
        ["git", "-C", root, "rev-parse", "--verify", "--quiet", "HEAD^2"],
        capture_output=True, check=True,
    )
    # --no-renames, so that a source file moved into docs/ shows its old path too.
    listed = subprocess.run(
        ["git", "-C", root, "diff", "--name-only", "--no-renames", "-z", "HEAD^1", "HEAD"],
        capture_output=True, check=True,
    ).stdout.decode("utf-8", "surrogateescape")
    return [path for path in listed.split("\0") if path]


def main(argv):
    root = argv[1] if len(argv) > 1 else "."
    try:
        files = changed_files(root)
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"Could not list the changed files, so the Mac jobs run: {error}", file=sys.stderr)
        print("needed=true")
        return 0
    others = [path for path in files if not is_documentation(path)]
    if files and not others:
        print(f"Only documentation changed ({len(files)} files): no Mac job.", file=sys.stderr)
        print("needed=false")
    else:
        reason = ascii(others[0]) if others else "no changed file found"
        print(f"The Mac jobs run: {reason}", file=sys.stderr)
        print("needed=true")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
