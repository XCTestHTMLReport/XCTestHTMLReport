#!/usr/bin/env python3
"""Tests for find_test_binary.py, which finds the binary codecov.yml exports.

Standard library only, like the other script tests here.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "find_test_binary.py")

OLD_NAME = "XCTestHTMLReportPackageTests"
NEW_NAME = "XCTestHTMLReportTests"


class FindTestBinaryTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.folder = Path(directory.name)

    def add_bundle(self, name):
        binary = self.folder / f"{name}.xctest" / "Contents" / "MacOS" / name
        binary.parent.mkdir(parents=True)
        binary.touch()
        return binary

    def run_script(self, *arguments):
        return subprocess.run(
            [sys.executable, SCRIPT, *map(str, arguments)],
            capture_output=True,
            text=True,
            check=False,
        )

    def assert_fails(self, result, *messages):
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertEqual(result.stdout, "")
        self.assertIn("::error::", result.stderr)
        for message in messages:
            self.assertIn(message, result.stderr)

    def test_the_binary_is_found_under_either_name(self):
        for name in (OLD_NAME, NEW_NAME):
            with self.subTest(name=name), tempfile.TemporaryDirectory() as directory:
                self.folder = Path(directory)
                (self.folder / "XCTestHTMLReport_XCTestHTMLReportTests.bundle").mkdir()
                binary = self.add_bundle(name)
                result = self.run_script(self.folder)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout, f"{binary}\n")

    def test_no_bundle_fails(self):
        self.assert_fails(self.run_script(self.folder), "No .xctest bundle", str(self.folder))

    def test_a_missing_folder_fails(self):
        self.assert_fails(self.run_script(self.folder / "debug"), "No .xctest bundle")

    def test_two_bundles_fail_and_are_named(self):
        self.add_bundle(OLD_NAME)
        self.add_bundle(NEW_NAME)
        self.assert_fails(self.run_script(self.folder), "found 2", OLD_NAME, NEW_NAME)

    def test_a_bundle_without_its_binary_fails(self):
        self.add_bundle(NEW_NAME).unlink()
        self.assert_fails(self.run_script(self.folder), "No test binary", NEW_NAME)

    def test_a_missing_argument_fails(self):
        self.assertEqual(self.run_script().returncode, 2)


if __name__ == "__main__":
    unittest.main()
