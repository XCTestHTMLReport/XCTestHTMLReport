#!/usr/bin/env python3
"""Run SwiftLint, and fail if it warns that a rule may not have run.

SwiftLint needs SourceKit for some rules. Without it -- `swiftlint-static`, which
the `swift` lint job runs, never has it -- an enabled rule is skipped with a
warning on stderr and the run still exits 0, so the gate looks green while a rule
does nothing. The same goes for a rule it drops as invalid: a misspelled or
removed name, an analyzer rule under `opt_in_rules`, a broken custom rule.

This passes SwiftLint's output through and fails on any warning SwiftLint prints
about its own run, except the few in HARMLESS. A new or reworded warning
therefore fails until someone has read it. Lint findings are not affected.

It cannot see a rule skipped for its minimum Swift version: SwiftLint prints
nothing then. `SWIFTLINT_SWIFT_VERSION` in lint.yml covers those. See
docs/learnings/swiftlint-static-assumes-swift-5.md.

Usage: run_swiftlint.py <swiftlint command> [argument ...]
"""

import re
import subprocess
import sys

# SwiftLint's messages about its own run go to stderr and start like this.
# Findings go to stdout, so source text cannot trip it.
WARNING = re.compile(r"(?:warning|error): (.*)", re.IGNORECASE)

# Every rule meant to run still runs after one of these.
HARMLESS = re.compile(
    r"is listed \d+ times"
    r"|has been renamed to"
    r"|rule is (?:now )?deprecated"
    r"|but it is disabled in"
    r"|^Cannot create cache"
)


def main(command):
    if not command:
        print(__doc__, file=sys.stderr)
        return 2

    problems = []
    with subprocess.Popen(
        command, stderr=subprocess.PIPE, encoding="utf-8", errors="replace"
    ) as process:
        for line in process.stderr:
            sys.stderr.write(line)
            sys.stderr.flush()
            match = WARNING.match(line)
            if match and not HARMLESS.search(match.group(1)):
                problems.append(match.group(1))

    for message in problems:
        print(f"::error file=.swiftlint.yml::SwiftLint may not have run every rule: {message}")
    return process.returncode or (1 if problems else 0)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
