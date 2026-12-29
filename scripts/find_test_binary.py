#!/usr/bin/env python3
"""Print the path of the test binary that `swift build --build-tests` made.

`llvm-cov` in codecov.yml needs that path, and the name in it depends on the
toolchain: up to Swift 6.3 the bundle is named after the package
(XCTestHTMLReportPackageTests.xctest), from Swift 6.4 after the test target
(XCTestHTMLReportTests.xctest). This takes the one .xctest bundle in the build
folder, whatever its name.

Exits 1 with nothing on stdout when there is no bundle, more than one, or one
without its binary. It never picks between two: the one an older toolchain left
behind would give the coverage of an old build.

Usage: find_test_binary.py <build folder, such as .build/debug>
"""

import sys
from pathlib import Path


def find_test_binary(folder):
    bundles = sorted(folder.glob("*.xctest"))
    if not bundles:
        raise LookupError(f"No .xctest bundle in {folder}")
    if len(bundles) > 1:
        names = ", ".join(bundle.name for bundle in bundles)
        raise LookupError(f"Expected one .xctest bundle in {folder}, found {len(bundles)}: {names}")
    binary = bundles[0] / "Contents" / "MacOS" / bundles[0].stem
    if not binary.is_file():
        raise LookupError(f"No test binary at {binary}")
    return binary


def main(arguments):
    if len(arguments) != 1:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        print(find_test_binary(Path(arguments[0])))
    except LookupError as error:
        # On stderr, because the caller captures stdout.
        print(f"::error::{error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
