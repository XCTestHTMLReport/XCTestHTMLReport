#!/usr/bin/env python3
"""Refuse a demo bundle that no longer shows what the demo report is for.

prepare_demo.sh ignores the exit status of `xcodebuild`, because tests in
DemoApp fail on purpose, and the Demo Site workflow caches and publishes the
bundle it leaves. So a run that lost its simulator, or its recordings, has to be
caught here.

It asks only for what the demo's sources decide: how many tests there are, and
that every kind of result is there at least once. It does not ask which test
ended how.

Usage: verify_demo.py <bundle.xcresult>
"""

import json
import os
import struct
import subprocess
import sys
import tempfile

# 8 in ShopUITests and 4 in ShopTests. A floor: change it when tests are added.
MINIMUM_TESTS = 12
RESULTS = ("Passed", "Failed", "Skipped", "Expected Failure")
# The recordings of the earlier demo lasted 0.07 seconds.
MINIMUM_SECONDS = 2


def nodes(roots, kind):
    """Every node of one `nodeType` in the tree, at any depth."""
    for node in roots:
        if node.get("nodeType") == kind:
            yield node
        yield from nodes(node.get("children", []), kind)


def recording_seconds(path):
    """The length an .mp4 declares in its `mvhd` box, or 0 without one."""
    with open(path, "rb") as handle:
        data = handle.read()
    start = data.find(b"mvhd") + 4
    if start < 4:
        return 0
    layout, skip = (">IQ", 20) if data[start] == 1 else (">II", 12)
    try:
        timescale, duration = struct.unpack_from(layout, data, start + skip)
    except struct.error:
        return 0
    return duration / timescale if timescale else 0


def problems(tree, files, seconds):
    """What is missing, as sentences. `files` are the names of the exported
    attachments, `seconds` the lengths of the recordings among them."""
    found = []
    cases = list(nodes(tree.get("testNodes", []), "Test Case"))
    if len(cases) < MINIMUM_TESTS:
        found.append(f"{len(cases)} tests, expected at least {MINIMUM_TESTS}")

    results = {case.get("result") for case in cases}
    found += [f"no test with the result {r}" for r in RESULTS if r not in results]

    if not any(
        {"Failed", "Passed"} <= {run.get("result") for run in nodes([case], "Repetition")}
        for case in cases
    ):
        found.append("no test that failed first and passed when it was run again")
    if not any(len(list(nodes([case], "Arguments"))) > 1 for case in cases):
        found.append("no test with several arguments")

    if not any(name.endswith(".png") for name in files):
        found.append("no screenshot")
    if not seconds:
        found.append("no screen recording")
    elif max(seconds) < MINIMUM_SECONDS:
        found.append(
            f"the longest screen recording lasts {max(seconds):.2f} s, "
            f"expected at least {MINIMUM_SECONDS} s"
        )
    return found


def xcresulttool(*args):
    result = subprocess.run(["xcrun", "xcresulttool", *args], capture_output=True, text=True)
    if result.returncode != 0:
        fail(f"xcresulttool {' '.join(args[:3])} failed: {result.stderr.strip()}")
    return result.stdout


def fail(message):
    print(f"::error::{message}", file=sys.stderr)
    sys.exit(1)


def main():
    if len(sys.argv) != 2:
        fail("usage: verify_demo.py <bundle.xcresult>")
    bundle = sys.argv[1]
    if not os.path.isfile(os.path.join(bundle, "Info.plist")):
        fail(f"missing or incomplete demo bundle: {bundle}")

    tree = json.loads(xcresulttool("get", "test-results", "tests", "--path", bundle))
    with tempfile.TemporaryDirectory() as directory:
        xcresulttool("export", "attachments", "--path", bundle, "--output-path", directory)
        files = os.listdir(directory)
        seconds = [
            recording_seconds(os.path.join(directory, name))
            for name in files
            if name.endswith(".mp4")
        ]

    found = problems(tree, files, seconds)
    if found:
        fail(f"{bundle} is not fit for the demo: {'; '.join(found)}")
    lengths = ", ".join(f"{s:.0f} s" for s in sorted(seconds))
    print(f"{bundle}: every kind of result is there; recordings of {lengths}")


if __name__ == "__main__":
    main()
