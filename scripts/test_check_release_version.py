#!/usr/bin/env python3
"""Tests for check_release_version.py, the release workflow's tag/Version.swift guard.

Each case writes a Version.swift into a temporary directory, runs the real
script on it as a subprocess, and asserts on what the workflow sees: the exit
status and the `::error::` line.

Standard library only, like the other script tests here.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "check_release_version.py")


class CheckReleaseVersionTests(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp(prefix="release-version-")
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        self.path = os.path.join(self.root, "Version.swift")

    def write(self, text):
        with open(self.path, "w", encoding="utf-8") as handle:
            handle.write(text)

    def run_check(self, tag, path=None):
        return subprocess.run(
            [sys.executable, SCRIPT, tag, path or self.path],
            capture_output=True,
            text=True,
            check=False,
        )

    def assertFails(self, result, fragment):
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("::error::", result.stdout)
        self.assertIn(fragment, result.stdout)

    # --- stable tags ------------------------------------------------------

    def test_stable_tag_matching_the_file_passes(self):
        self.write('let version = "4.0.1"\n')
        result = self.run_check("v4.0.1")
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_stable_tag_over_a_pre_release_file_fails(self):
        # The v4.0.0 case: the tag's source said 4.0.0-pre.
        self.write('let version = "4.0.0-pre"\n')
        self.assertFails(self.run_check("v4.0.0"), 'setting it to "4.0.0"')

    def test_stable_tag_over_a_bump_pr_version_fails(self):
        self.write('let version = "4.0.1-pre.9c9c964"\n')
        self.assertFails(self.run_check("v4.0.1"), "4.0.1-pre.9c9c964")

    def test_stable_tag_over_a_different_version_fails(self):
        self.write('let version = "4.0.1"\n')
        self.assertFails(self.run_check("v4.0.2"), 'setting it to "4.0.2"')

    # --- candidates -------------------------------------------------------

    def test_candidate_tag_is_not_held_to_the_file(self):
        self.write('let version = "4.0.1-pre.9c9c964"\n')
        result = self.run_check("v4.1.0-rc.1")
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_candidate_tag_still_needs_the_line_homebrew_rewrites(self):
        self.write("let version: String = \"4.1.0-rc.1\"\n")
        self.assertFails(self.run_check("v4.1.0-rc.1"), "holds 0")

    # --- the file's shape -------------------------------------------------

    def test_file_without_the_line_fails(self):
        self.write('public let appVersion = "4.0.1"\n')
        self.assertFails(self.run_check("v4.0.1"), "holds 0")

    def test_file_with_two_lines_fails(self):
        self.write('let version = "4.0.1"\nlet version = "4.0.2"\n')
        self.assertFails(self.run_check("v4.0.1"), "holds 2")

    def test_missing_file_fails(self):
        result = self.run_check("v4.0.1", os.path.join(self.root, "nope.swift"))
        self.assertFails(result, "cannot read")

    # --- tags -------------------------------------------------------------

    def test_unprefixed_and_old_style_tags_are_refused(self):
        self.write('let version = "4.0.1"\n')
        # The last three are refused by the workflow's semver check too.
        for tag in ("4.0.1", "4.0.0rc1", "v4.0", "main", "v4.0.1-01", "v04.0.1", "v4.0.1-rc..1"):
            with self.subTest(tag=tag):
                self.assertFails(self.run_check(tag), "is not a release tag")

    def test_repository_file_has_the_shape(self):
        # The committed Version.swift on any branch must stay checkable; a
        # candidate tag exercises the shape without pinning the version.
        result = subprocess.run(
            [sys.executable, SCRIPT, "v0.0.0-shape"], capture_output=True, text=True, check=False
        )
        self.assertEqual(result.returncode, 0, result.stdout)


if __name__ == "__main__":
    unittest.main()
