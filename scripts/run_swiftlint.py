#!/usr/bin/env python3
"""Run SwiftLint, and fail if it skipped a rule the configuration enables.

SwiftLint needs SourceKit for some rules. Without it -- `swiftlint-static`, which
the `swift` lint job runs, never has it -- an enabled rule is skipped with a
warning on stderr and the run still exits 0, so the gate looks green while a rule
does nothing. This passes SwiftLint's output through and turns that warning into
a failure.

It cannot see a rule skipped for its minimum Swift version: SwiftLint prints
nothing then. `SWIFTLINT_SWIFT_VERSION` in lint.yml covers those. See
docs/learnings/swiftlint-static-assumes-swift-5.md.

Usage: run_swiftlint.py <swiftlint command> [argument ...]
"""

import re
import subprocess
import sys

# Matches "Skipping enabled rule '...'" and "SourceKit-based rules will be
# skipped". Findings go to stdout, so source text cannot trip this.
SKIP = re.compile(r"(?:warning|error): (.*\bskipp(?:ing|ed)\b.*)", re.IGNORECASE)


def main(command):
    if not command:
        print(__doc__, file=sys.stderr)
        return 2

    skips = []
    with subprocess.Popen(
        command, stderr=subprocess.PIPE, encoding="utf-8", errors="replace"
    ) as process:
        for line in process.stderr:
            sys.stderr.write(line)
            sys.stderr.flush()
            match = SKIP.match(line)
            if match:
                skips.append(match.group(1))

    for message in skips:
        print(f"::error file=.swiftlint.yml::SwiftLint did not run every enabled rule: {message}")
    return process.returncode or (1 if skips else 0)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
