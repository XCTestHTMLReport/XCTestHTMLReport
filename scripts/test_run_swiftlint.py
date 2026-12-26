#!/usr/bin/env python3
"""Tests for run_swiftlint.py, the wrapper that fails on skipped rules.

Each case in RunSwiftLintTests runs the real script around a stand-in for SwiftLint that prints what
the case needs and exits as told. The messages are the ones SwiftLint 0.65.1
prints. RealSwiftLintTests runs the SwiftLint named by $REAL_SWIFTLINT, which
has to be one without SourceKit; the `swift` lint job sets it.

Standard library only, like the other script tests here.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import os
import subprocess
import sys
import tempfile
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

    def test_a_rule_dropped_as_invalid_fails_and_is_named(self):
        for warning in (
            "warning: 'made_up' is not a valid rule identifier",
            "warning: 'made_up' should be listed in the 'analyzer_rules' configuration "
            "section for more clarity as it is only run by 'swiftlint analyze'.",
            "warning: Invalid configuration for 'made_up' rule. Falling back to default.",
        ):
            with self.subTest(warning=warning):
                result = self.run_fake(stderr=f"{PROGRESS}\n{warning}")
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertIn("'made_up'", result.stdout)

    def test_a_rule_named_like_a_harmless_warning_fails(self):
        result = self.run_fake(
            stderr="warning: Invalid configuration for 'deprecated-api' rule. "
            "Falling back to default."
        )
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)

    def test_a_renamed_key_fails(self):
        # Next to `opt_in_rules`, SwiftLint ignores the rules under the old key.
        result = self.run_fake(
            stderr="warning: 'enabled_rules' has been renamed to 'opt_in_rules' and will be "
            "completely removed in a future release."
        )
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("'enabled_rules'", result.stdout)

    def test_an_unknown_warning_fails(self):
        result = self.run_fake(stderr="warning: Not running 'made_up' today.")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)

    def test_another_warning_from_swiftlint_passes(self):
        for warning in (
            "warning: 'todo' is listed 2 times in the configuration.",
            "warning: The `old` rule is now deprecated and will be completely removed in a "
            "future release.",
            "warning: Configuration option 'old' in 'todo' rule is deprecated.",
            "warning: Found a configuration for 'todo' rule, but it is disabled in "
            "'disabled_rules'.",
            "warning: Cannot create cache: no space left",
        ):
            with self.subTest(warning=warning):
                result = self.run_fake(stderr=warning)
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


# One rule for each way to lose one. If a SwiftLint update makes this fail, check
# whether it rewrote indentation_width to work without SourceKit or moved
# unused_import out of the analyzer rules; if so, name another rule here.
LOSES_RULES = """\
enabled_rules: [first_where]
opt_in_rules: [indentation_width, unused_import, no_such_rule]
custom_rules:
  broken_regex:
    regex: "("
"""


@unittest.skipUnless(os.environ.get("REAL_SWIFTLINT"), "REAL_SWIFTLINT is not set")
class RealSwiftLintTests(unittest.TestCase):
    def test_every_way_to_lose_a_rule_fails(self):
        with tempfile.TemporaryDirectory() as directory:
            config = os.path.join(directory, "config.yml")
            source = os.path.join(directory, "Clean.swift")
            with open(config, "w", encoding="utf-8") as file:
                file.write(LOSES_RULES)
            with open(source, "w", encoding="utf-8") as file:
                file.write("let value = 1\n")
            command = [os.environ["REAL_SWIFTLINT"], "lint", "--no-cache", "--config", config]
            result = subprocess.run(
                [sys.executable, SCRIPT, *command, source],
                capture_output=True,
                text=True,
                check=False,
            )
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 1, output)
        errors = [line for line in result.stdout.splitlines() if line.startswith("::error")]
        for name in (
            "indentation_width",
            "unused_import",
            "no_such_rule",
            "broken_regex",
            "enabled_rules",
        ):
            with self.subTest(name=name):
                self.assertTrue(any(f"'{name}'" in line for line in errors), output)


if __name__ == "__main__":
    unittest.main()
