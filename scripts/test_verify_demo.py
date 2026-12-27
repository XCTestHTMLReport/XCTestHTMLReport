#!/usr/bin/env python3
"""Tests for verify_demo.py, which decides whether a demo bundle is published.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import copy
import os
import struct
import subprocess
import sys
import tempfile
import unittest

import verify_demo


def case(result, *children):
    return {"nodeType": "Test Case", "result": result, "children": list(children)}


def child(kind, result):
    return {"nodeType": kind, "result": result}


GOOD = [
    case("Failed", child("Repetition", "Failed"), child("Repetition", "Failed")),
    case("Passed", child("Repetition", "Failed"), child("Repetition", "Passed")),
    case("Passed", child("Arguments", "Passed"), child("Arguments", "Passed")),
    case("Skipped"),
    case("Expected Failure"),
    *[case("Passed") for _ in range(7)],
]


def check(cases, files=("a.png", "b.mp4"), seconds=(9.5,)):
    suite = {"nodeType": "Test Suite", "children": cases}
    tree = {"testNodes": [{"nodeType": "Test Plan", "children": [suite]}]}
    return verify_demo.problems(tree, files, list(seconds))


class ProblemsTests(unittest.TestCase):
    def test_a_complete_demo_is_accepted(self):
        self.assertEqual(check(GOOD), [])

    def test_a_bundle_without_tests_is_refused(self):
        self.assertIn("0 tests, expected at least 12", check([]))

    def test_a_lost_test_is_refused(self):
        self.assertEqual(check(GOOD[:-1]), ["11 tests, expected at least 12"])

    def test_each_kind_of_result_is_needed(self):
        for result, index in (("Failed", 0), ("Skipped", 3), ("Expected Failure", 4)):
            with self.subTest(result):
                cases = copy.deepcopy(GOOD)
                cases[index]["result"] = "Passed"
                self.assertEqual(check(cases), [f"no test with the result {result}"])

    def test_a_retry_that_never_passed_is_not_enough(self):
        cases = copy.deepcopy(GOOD)
        cases[1]["children"][1]["result"] = "Failed"
        self.assertEqual(
            check(cases), ["no test that failed first and passed when it was run again"]
        )

    def test_arguments_are_needed(self):
        cases = copy.deepcopy(GOOD)
        cases[2]["children"] = []
        self.assertEqual(check(cases), ["no test with several arguments"])

    def test_pictures_and_recordings_are_needed(self):
        self.assertEqual(check(GOOD, files=["b.mp4"]), ["no screenshot"])
        self.assertEqual(check(GOOD, seconds=[]), ["no screen recording"])

    def test_a_recording_too_short_to_show_anything_is_refused(self):
        self.assertEqual(
            check(GOOD, seconds=[0.07]),
            ["the longest screen recording lasts 0.07 s, expected at least 2 s"],
        )


class RecordingSecondsTests(unittest.TestCase):
    def seconds(self, data):
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, "a.mp4")
            with open(path, "wb") as handle:
                handle.write(data)
            return verify_demo.recording_seconds(path)

    def test_both_versions_of_the_header(self):
        short = b"\0\0\0\x6cmvhd" + struct.pack(">IIIII", 0, 1, 1, 600, 5700)
        long = b"\0\0\0\x78mvhd" + struct.pack(">IQQIQ", 1 << 24, 1, 1, 600, 5700)
        self.assertEqual(self.seconds(short), 9.5)
        self.assertEqual(self.seconds(long), 9.5)

    def test_a_file_without_a_usable_header_has_no_length(self):
        self.assertEqual(self.seconds(b""), 0)
        self.assertEqual(self.seconds(b"not a recording"), 0)
        self.assertEqual(self.seconds(b"mvhd\0\0"), 0)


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
