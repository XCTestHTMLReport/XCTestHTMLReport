#!/usr/bin/env python3
"""Tests for run_swiftlint.py, the wrapper that fails on skipped rules.

Each case runs the real script around a stand-in for SwiftLint that prints what
the case needs and exits as told. The messages are the ones SwiftLint 0.65.1
prints.

Standard library only, like the other script tests here.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import os
import subprocess
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "run_swiftlint.py")

SKIPPED = (
    "warning: Skipping enabled rule 'indentation_width' because it requires "
    "SourceKit and SourceKit access is prohibited."
)
SOURCEKIT_FAILED = (
    "warning: SourceKit-based rules will be skipped because sourcekitd has failed."
)
PROGRESS = "Linting 'Skipping enabled rule.swift' (1/1)"
FINDING = "::warning file=A.swift,line=1,col=1::Skipping enabled rule (made_up)"

FAKE = (
    "import sys; print(sys.argv[1]); print(sys.argv[2], file=sys.stderr); "
    "sys.exit(int(sys.argv[3]))"
)


class RunSwiftLintTests(unittest.TestCase):
    def run_wrapper(self, *command):
        return subprocess.run(
            [sys.executable, SCRIPT, *command],
            capture_output=True,
            text=True,
            check=False,
        )

    def run_fake(self, stdout="", stderr="", code=0):
        return self.run_wrapper(sys.executable, "-c", FAKE, stdout, stderr, str(code))

    def test_a_run_that_skips_nothing_passes_and_shows_its_output(self):
        result = self.run_fake(stdout=FINDING, stderr=PROGRESS)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout.strip(), FINDING)
        self.assertEqual(result.stderr.strip(), PROGRESS)

    def test_a_skipped_rule_fails_and_is_named(self):
        result = self.run_fake(stderr=f"{PROGRESS}\n{SKIPPED}")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("::error", result.stdout)
        self.assertIn("'indentation_width'", result.stdout)
        self.assertIn(SKIPPED, result.stderr)

    def test_every_skipped_rule_is_named(self):
        other = SKIPPED.replace("indentation_width", "statement_position")
        result = self.run_fake(stderr=f"{SKIPPED}\n{other}")
        self.assertEqual(result.stdout.count("::error"), 2)
        self.assertIn("'statement_position'", result.stdout)

    def test_a_failed_sourcekit_fails(self):
        result = self.run_fake(stderr=SOURCEKIT_FAILED)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("sourcekitd has failed", result.stdout)

    def test_another_warning_from_swiftlint_passes(self):
        result = self.run_fake(stderr="warning: 'todo' is listed 2 times in the configuration.")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_swiftlints_own_failure_is_kept(self):
        for stderr in (PROGRESS, SKIPPED):
            with self.subTest(stderr=stderr):
                self.assertEqual(self.run_fake(stderr=stderr, code=2).returncode, 2)

    def test_a_killed_swiftlint_fails(self):
        result = self.run_wrapper(
            sys.executable, "-c", "import os, signal; os.kill(os.getpid(), signal.SIGKILL)"
        )
        self.assertNotEqual(result.returncode, 0)

    def test_a_missing_command_fails(self):
        self.assertNotEqual(self.run_wrapper().returncode, 0)
        self.assertNotEqual(self.run_wrapper("no-such-swiftlint-578").returncode, 0)


if __name__ == "__main__":
    unittest.main()
