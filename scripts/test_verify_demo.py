#!/usr/bin/env python3
"""Tests for verify_demo.py, which decides whether a demo bundle is published.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import json
import os
import struct
import subprocess
import sys
import tempfile
import unittest

import verify_demo
from verify_demo import ARGUMENTS_TEST, DISCOUNT_TEST, EXPECTED

ORDER_TEST = "CheckoutTests/testPlaceOrder()"
FAILED_RUNS = [(DISCOUNT_TEST, 1), (DISCOUNT_TEST, 2), (ORDER_TEST, 1)]


def run(kind, result, message, **more):
    label = {"Failed": "Failure Message", "Skipped": "Skip Message"}.get(result, result)
    messages = [{"nodeType": label, "name": f"XCTAssert - {message}"}] if message else []
    return {"nodeType": kind, "result": result, "children": messages, **more}


def case(test, runs):
    """A test as xcresulttool writes it: repetitions only if it ran again."""
    if len(runs) == 1:
        node = run("Test Case", *runs[0], nodeIdentifier=test)
    else:
        # In a retried test, the last run decides.
        node = run("Test Case", runs[-1][0], "", nodeIdentifier=test)
        node["children"] = [run("Repetition", *each) for each in runs]
    if test == ARGUMENTS_TEST:
        node["children"] += [run("Arguments", "Passed", "") for _ in range(3)]
    return node


def tree(**changed):
    """The demo as it should be, or with the runs of some tests replaced."""
    tests = {**EXPECTED, **changed}
    cases = [case(test, runs) for test, runs in tests.items() if runs]
    suite = {"nodeType": "Test Suite", "children": cases}
    return {"testNodes": [{"nodeType": "Test Plan", "children": [suite]}]}


def check(results=None, screenshots=FAILED_RUNS, recordings=None):
    if recordings is None:
        recordings = {each: (9.5, 250) for each in FAILED_RUNS}
    return verify_demo.problems(results or tree(), set(screenshots), recordings)


class ResultTests(unittest.TestCase):
    def assert_refused(self, test, runs):
        found = check(tree(**{test: runs}))
        self.assertEqual(len(found), 1, found)
        self.assertIn(f"{test} ended differently than it should", found[0])

    def test_the_demo_as_it_should_be_is_accepted(self):
        self.assertEqual(check(), [])

    def test_a_test_that_should_pass_but_failed_is_refused(self):
        opened = ("Failed", "The shop did not open")
        self.assert_refused("BasketTests/testRemoveProduct()", [opened, opened])

    def test_a_test_that_passed_only_when_run_again_is_refused(self):
        runs = [("Failed", "The shop did not open"), ("Passed", "")]
        self.assert_refused("BasketTests/testRemoveProduct()", runs)

    def test_the_discount_test_must_fail_for_its_own_reason(self):
        opened = ("Failed", "The shop did not open")
        self.assert_refused(DISCOUNT_TEST, [opened, opened])
        self.assert_refused(DISCOUNT_TEST, [EXPECTED[DISCOUNT_TEST][0], opened])

    def test_the_discount_test_must_fail(self):
        self.assert_refused(DISCOUNT_TEST, [("Passed", "")])

    def test_the_order_must_fail_first_and_then_pass(self):
        slow = EXPECTED[ORDER_TEST][0]
        self.assert_refused(ORDER_TEST, [slow, slow])
        self.assert_refused(ORDER_TEST, [("Passed", "")])

    def test_skipped_and_expected_failure_are_needed(self):
        self.assert_refused("SearchTests/testScanBarcode()", [("Passed", "")])
        self.assert_refused("SearchTests/testSearchIgnoresAccents()", [("Passed", "")])

    def test_a_lost_test_is_refused(self):
        found = check(tree(**{"PriceTests/emptyBasketCostsNothing()": None}))
        self.assertEqual(found, ["PriceTests/emptyBasketCostsNothing() did not run"])

    def test_a_bundle_without_tests_is_refused(self):
        self.assertIn(f"{DISCOUNT_TEST} did not run", check({"testNodes": []}))

    def test_a_new_test_has_to_be_added_to_the_table(self):
        found = check(tree(**{"BasketTests/testNew()": [("Passed", "")]}))
        self.assertEqual(found, ["BasketTests/testNew() is not in EXPECTED"])

    def test_arguments_are_needed(self):
        results = tree()
        for node in verify_demo.nodes(results["testNodes"], "Test Case"):
            if node["nodeIdentifier"] == ARGUMENTS_TEST:
                node["children"] = []
        self.assertEqual(check(results), [f"{ARGUMENTS_TEST} lists no arguments"])


class AttachmentTests(unittest.TestCase):
    def test_every_failed_run_needs_its_recording(self):
        for lost in FAILED_RUNS:
            with self.subTest(lost):
                left = {each: (9.5, 250) for each in FAILED_RUNS if each != lost}
                found = check(recordings=left)
                self.assertEqual(len(found), 1, found)
                self.assertIn(f"the recording of {lost[0]}, run {lost[1]}, is missing", found[0])

    def test_a_recording_has_to_show_something(self):
        for shown in ((0.07, 1), (0.5, 30), (6.8, 2)):
            with self.subTest(shown):
                recordings = {each: (9.5, 250) for each in FAILED_RUNS}
                recordings[FAILED_RUNS[0]] = shown
                self.assertEqual(len(check(recordings=recordings)), 1)

    def test_the_failed_test_needs_its_screenshots(self):
        self.assertEqual(
            check(screenshots=FAILED_RUNS[1:]), [f"{DISCOUNT_TEST}, run 1, has no screenshot"]
        )

    def test_attachments_are_read_from_the_manifest(self):
        with tempfile.TemporaryDirectory() as directory:
            items = [
                {"exportedFileName": "a.png", "repetitionNumber": 2},
                {"exportedFileName": "b.mp4", "repetitionNumber": 1},
                {"exportedFileName": "c.txt", "repetitionNumber": 1},
            ]
            with open(os.path.join(directory, "manifest.json"), "w", encoding="utf-8") as handle:
                json.dump([{"testIdentifier": ORDER_TEST, "attachments": items}], handle)
            with open(os.path.join(directory, "b.mp4"), "wb") as handle:
                handle.write(recording([(250, 24)]))
            screenshots, recordings = verify_demo.attachments(directory)
        self.assertEqual(screenshots, {(ORDER_TEST, 2)})
        self.assertEqual(recordings, {(ORDER_TEST, 1): (10, 250)})


def box(kind, *content):
    data = b"".join(content)
    return struct.pack(">I4s", 8 + len(data), kind) + data


def track(kind, times, version=0):
    """A track with 600 units to the second, and frames as (count, units)."""
    layout = ">IQQIQ" if version else ">IIIII"
    entries = b"".join(struct.pack(">II", *each) for each in times)
    return box(
        b"trak",
        box(
            b"mdia",
            box(b"mdhd", struct.pack(layout, version << 24, 1, 1, 600, 0)),
            box(b"hdlr", bytes(8), kind, bytes(12)),
            box(
                b"minf",
                box(b"stbl", box(b"stts", struct.pack(">II", 0, len(times)), entries)),
            ),
        ),
    )


def recording(times, version=0, declared=6.81):
    header = box(b"mvhd", struct.pack(">IIIII", 0, 1, 1, 600, int(declared * 600)))
    sound = track(b"soun", [(1000, 600)])
    return box(b"ftyp", b"qt  ") + box(b"moov", header, sound, track(b"vide", times, version))


class PictureTests(unittest.TestCase):
    def test_a_frozen_screen_counts_for_its_one_frame_only(self):
        seconds, frames = verify_demo.picture(recording([(1, 42)], declared=6.81))
        self.assertAlmostEqual(seconds, 0.07)
        self.assertEqual(frames, 1)

    def test_frames_of_different_length_are_added_up(self):
        for version in (0, 1):
            with self.subTest(version):
                data = recording([(100, 30), (50, 60)], version)
                self.assertEqual(verify_demo.picture(data), (10, 150))

    def test_a_file_without_a_usable_video_track_shows_nothing(self):
        whole = recording([(100, 30)])
        for data in (b"", b"not a recording", whole[:-10], box(b"moov", track(b"soun", [(1, 1)]))):
            with self.subTest(data[:20]):
                self.assertEqual(verify_demo.picture(data), (0, 0))


class CommandTests(unittest.TestCase):
    def test_a_missing_bundle_is_an_error_annotation(self):
        script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "verify_demo.py")
        run = subprocess.run(
            [sys.executable, script, "/nonexistent.xcresult"], capture_output=True, text=True
        )
        self.assertEqual(run.returncode, 1)
        self.assertIn("::error::missing or incomplete demo bundle", run.stderr)


if __name__ == "__main__":
    unittest.main()
