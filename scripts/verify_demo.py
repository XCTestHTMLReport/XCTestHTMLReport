#!/usr/bin/env python3
"""Refuse a demo bundle that is not the demo DemoApp/README.md describes.

prepare_demo.sh ignores the exit status of `xcodebuild`, because tests in
DemoApp fail on purpose, and the Demo Site workflow caches and publishes the
bundle it leaves. So a run that lost its simulator or its recordings, or in which
a test failed that should not, has to be caught here: once cached, a wrong demo
would stay on the site until the cache key changes.

The test fixtures must not be held to exact results (see
docs/learnings/generated-fixture-counts-are-not-exact.md). This is no fixture:
the shop's sources decide how each run ends, and refusing a bundle costs only a
new run, while the old site stays up.

Usage: verify_demo.py <bundle.xcresult>
"""

import json
import os
import struct
import subprocess
import sys
import tempfile

PASSED = [("Passed", "")]
DISCOUNT_TEST = "BasketTests/testDiscountCodeCountsOnlyOnce()"
DISCOUNT_FAILURE = (
    '("$24.30") is not equal to ("$27.00") - SAVE10 was used twice and took 10% off twice'
)
ARGUMENTS_TEST = "PriceTests/deliveryIsFreeFrom30Dollars(coffees:delivery:)"

# Every test of the shop, with the result of each of its runs and the text its
# message must contain. Change it together with the tests.
EXPECTED = {
    "BasketTests/testAddTwoProducts()": PASSED,
    "BasketTests/testRemoveProduct()": PASSED,
    DISCOUNT_TEST: [("Failed", DISCOUNT_FAILURE), ("Failed", DISCOUNT_FAILURE)],
    "CheckoutTests/testOrderNeedsAddress()": PASSED,
    "CheckoutTests/testPlaceOrder()": [
        ("Failed", "The shop did not confirm the order within 6 seconds"),
        ("Passed", ""),
    ],
    "SearchTests/testSearchFindsProduct()": PASSED,
    "SearchTests/testSearchIgnoresAccents()": [
        ("Expected Failure", "Known problem: the search does not ignore accents yet")
    ],
    "SearchTests/testScanBarcode()": [
        ("Skipped", "Scanning a barcode needs a camera, and the simulator has none")
    ],
    "PriceTests/emptyBasketCostsNothing()": PASSED,
    ARGUMENTS_TEST: PASSED,
    "PriceTests/unknownCodeGivesNoDiscount()": PASSED,
    "PriceTests/pricesShowTwoDigitsForCents()": PASSED,
}
MESSAGES = ("Failure Message", "Skip Message", "Expected Failure")

# What a recording must show at least. The earlier demo's had one frame, shown
# for 0.07 seconds; the shop's have hundreds, over 8 seconds and more.
MINIMUM_SECONDS = 2
MINIMUM_FRAMES = 20


def nodes(roots, kind):
    """Every node of one `nodeType` in the tree, at any depth."""
    for node in roots:
        if node.get("nodeType") == kind:
            yield node
        yield from nodes(node.get("children", []), kind)


def boxes(data, *path):
    """The contents of every MP4 box at `path`, such as `moov`, `trak`."""
    at = 0
    while at + 8 <= len(data):
        size, kind = struct.unpack_from(">I4s", data, at)
        header = 8
        if size == 1 and at + 16 <= len(data):
            size, header = struct.unpack_from(">Q", data, at + 8)[0], 16
        elif size == 0:
            size = len(data) - at
        if size < header:
            return
        if kind == path[0]:
            content = data[at + header : at + size]
            if len(path) == 1:
                yield content
            else:
                yield from boxes(content, *path[1:])
        at += size


def picture(data):
    """How many seconds of picture an .mp4 has, and in how many frames.

    Read from the frames of the video track. The length the file declares for
    itself will not do: it is how long the recorder ran, and the recorder adds a
    frame only when the screen changes, so a frozen screen declares seconds too.
    """
    try:
        for media in boxes(data, b"moov", b"trak", b"mdia"):
            if next(boxes(media, b"hdlr"))[8:12] != b"vide":
                continue
            header = next(boxes(media, b"mdhd"))
            timescale = struct.unpack_from(">I", header, 20 if header[0] == 1 else 12)[0]
            times = next(boxes(media, b"minf", b"stbl", b"stts"))
            entries = struct.unpack_from(">I", times, 4)[0]
            runs = [struct.unpack_from(">II", times, 8 + 8 * i) for i in range(entries)]
            return sum(n * each for n, each in runs) / timescale, sum(n for n, _ in runs)
    except (StopIteration, struct.error, IndexError, ZeroDivisionError):
        pass
    return 0, 0


def runs_of(case):
    """The result and the messages of each run of a test."""
    return [
        (run.get("result"), [m["name"] for kind in MESSAGES for m in nodes([run], kind)])
        for run in list(nodes([case], "Repetition")) or [case]
    ]


def as_expected(runs, expected):
    return len(runs) == len(expected) and all(
        result == wanted and (len(texts) == 1 and text in texts[0] if text else not texts)
        for (result, texts), (wanted, text) in zip(runs, expected)
    )


def problems(tree, screenshots, recordings):
    """What is wrong, as sentences.

    `screenshots` holds a (test, run) for each picture, and `recordings` the
    seconds and frames of each recording by (test, run). Runs count from 1.
    """
    found = []
    cases = {c.get("nodeIdentifier"): c for c in nodes(tree.get("testNodes", []), "Test Case")}
    found += [f"{test} did not run" for test in EXPECTED if test not in cases]
    found += [f"{test} is not in EXPECTED" for test in cases if test not in EXPECTED]
    for test, expected in EXPECTED.items():
        if test in cases and not as_expected(runs_of(cases[test]), expected):
            got = ", ".join(
                " ".join([str(result), *(f"({text})" for text in texts)])
                for result, texts in runs_of(cases[test])
            )
            found.append(f"{test} ended differently than it should: {got}")

    if ARGUMENTS_TEST in cases and len(list(nodes([cases[ARGUMENTS_TEST]], "Arguments"))) < 2:
        found.append(f"{ARGUMENTS_TEST} lists no arguments")

    # Xcode keeps the recording of a run that failed.
    for test, expected in EXPECTED.items():
        for run, (result, _) in enumerate(expected, start=1):
            if result != "Failed":
                continue
            seconds, frames = recordings.get((test, run), (0, 0))
            if seconds < MINIMUM_SECONDS or frames < MINIMUM_FRAMES:
                found.append(
                    f"the recording of {test}, run {run}, is missing or shows too little: "
                    f"{frames} frames over {seconds:.2f} s"
                )
            if test == DISCOUNT_TEST and (test, run) not in screenshots:
                found.append(f"{test}, run {run}, has no screenshot")
    return found


def attachments(directory):
    """The screenshots and recordings `xcresulttool export attachments` wrote,
    in the form `problems` takes."""
    with open(os.path.join(directory, "manifest.json"), encoding="utf-8") as handle:
        manifest = json.load(handle)
    screenshots, recordings = set(), {}
    for test in manifest:
        for item in test["attachments"]:
            run = (test["testIdentifier"], item.get("repetitionNumber", 1))
            name = item["exportedFileName"]
            if name.endswith(".png"):
                screenshots.add(run)
            elif name.endswith(".mp4"):
                with open(os.path.join(directory, name), "rb") as handle:
                    recordings[run] = picture(handle.read())
    return screenshots, recordings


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
        screenshots, recordings = attachments(directory)

    found = problems(tree, screenshots, recordings)
    if found:
        fail(f"{bundle} is not fit for the demo: {'; '.join(found)}")
    lengths = ", ".join(f"{seconds:.0f} s" for seconds, _ in recordings.values())
    print(f"{bundle}: every test ended as it should; recordings of {lengths}")


if __name__ == "__main__":
    main()
