#!/usr/bin/env python3
"""Tests for cut_release.py, the decisions behind the "Cut release" button.

Most cases call the functions directly; a few run the script as a subprocess
to pin what the workflow sees: the exit status, the `::error::` line, and the
key=value lines written to the --output file.

Standard library only, like the other script tests here.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import contextlib
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "cut_release.py")
sys.path.insert(0, HERE)

import cut_release  # noqa: E402

# This repository's tags as `git ls-remote --tags` printed them, trimmed.
LS_REMOTE = """\
f2cd7de82bf40a8c3e268c049f6fec2ac977aeaa\trefs/tags/4.0.0rc1
5f5fe70b5bc9800b09278d7e1955cef92ef9ffc6\trefs/tags/4.0.0rc1^{}
a40420c2ca442014f1e9c7a59885723185860da1\trefs/tags/3.0.0
9c9c9649afb84280f64c77496ed28f0a5a87925e\trefs/tags/v4.0.0
b96179ffbd7b1501be9e1ced48ef336d81393512\trefs/tags/v4.0.0-rc.2
""".splitlines()

ACTIONS = 15368


def rules(*contexts, app_id=ACTIONS):
    return [
        {"type": "deletion"},
        {"type": "pull_request", "parameters": {"required_approving_review_count": 0}},
        {
            "type": "required_status_checks",
            "parameters": {"required_status_checks": [{"context": c, "integration_id": app_id} for c in contexts]},
        },
    ]


class Quiet(unittest.TestCase):
    """Keeps the ::error:: lines of direct calls out of the test output."""

    def setUp(self):
        quiet = contextlib.redirect_stdout(io.StringIO())
        quiet.__enter__()
        self.addCleanup(quiet.__exit__, None, None, None)


def run(id_, name, status="completed", conclusion="success", app_id=ACTIONS):
    return {"id": id_, "name": name, "status": status, "conclusion": conclusion, "app_id": app_id}


class ValidateTests(Quiet):
    def ok(self, raw, tags=LS_REMOTE):
        status, values = cut_release.validate(raw, tags)
        self.assertEqual(status, 0, raw)
        return values

    def refused(self, raw, tags=LS_REMOTE):
        status, values = cut_release.validate(raw, tags)
        self.assertEqual(status, 1, raw)
        self.assertIsNone(values)

    def test_a_patch_release_passes(self):
        self.assertEqual(
            self.ok("4.0.1"),
            {"tag": "v4.0.1", "version": "4.0.1", "base_version": "4.0.1", "prerelease": "false"},
        )

    def test_a_candidate_is_a_prerelease_with_its_base(self):
        values = self.ok("4.1.0-rc.1")
        self.assertEqual(values["tag"], "v4.1.0-rc.1")
        self.assertEqual(values["base_version"], "4.1.0")
        self.assertEqual(values["prerelease"], "true")

    def test_a_leading_v_and_whitespace_are_forgiven(self):
        self.assertEqual(self.ok(" v4.0.1 ")["tag"], "v4.0.1")

    def test_shapes_that_are_not_semver_are_refused(self):
        for raw in ("4.0", "4.0.1rc1", "04.0.1", "4.0.1-", "4.0.1-rc..1", "4.0.1-01", "vv4.0.1", "", "4.0.1+build"):
            with self.subTest(raw=raw):
                self.refused(raw)

    def test_an_existing_tag_is_refused(self):
        self.refused("4.0.0")
        self.refused("4.0.0-rc.2")

    def test_a_version_below_the_newest_tag_is_refused(self):
        self.refused("3.9.9")
        self.refused("4.0.0-rc.3")  # below 4.0.0, which is out

    def test_a_candidate_of_the_next_version_passes(self):
        self.ok("4.0.1-rc.1")

    def test_unprefixed_old_tags_do_not_count(self):
        # 3.0.0 and 4.0.0rc1 are not release tags any more; only v-tags are.
        self.ok("3.5.0", tags=["refs/tags/3.0.0", "refs/tags/4.0.0rc1"])

    def test_no_tags_at_all_passes(self):
        self.ok("0.1.0", tags=[])


class PrecedenceTests(unittest.TestCase):
    def test_semver_spec_example_order(self):
        # Semver 2.0.0, section 11.4's example, in order.
        ordered = [
            "1.0.0-alpha",
            "1.0.0-alpha.1",
            "1.0.0-alpha.beta",
            "1.0.0-beta",
            "1.0.0-beta.2",
            "1.0.0-beta.11",
            "1.0.0-rc.1",
            "1.0.0",
            "1.0.1",
            "1.10.0",
        ]
        self.assertEqual(sorted(reversed(ordered), key=cut_release.precedence), ordered)


class NextPreTests(Quiet):
    def test_matches_what_the_old_bump_job_produced(self):
        # v4.0.0 was tagged at 9c9c964, and #549 bumped main to 4.0.1-pre.9c9c964.
        status, values = cut_release.next_pre("v4.0.0", "9c9c9649afb84280f64c77496ed28f0a5a87925e")
        self.assertEqual(status, 0)
        self.assertEqual(values, {"version": "4.0.1-pre.9c9c964"})

    def test_a_candidate_gets_no_bump(self):
        self.assertEqual(cut_release.next_pre("v4.1.0-rc.1", "9c9c964")[0], 1)

    def test_an_unprefixed_tag_is_refused(self):
        self.assertEqual(cut_release.next_pre("4.0.1", "9c9c964")[0], 1)

    def test_a_non_sha_is_refused(self):
        self.assertEqual(cut_release.next_pre("v4.0.1", "main")[0], 1)


class ChecksTests(Quiet):
    REQUIRED = cut_release.required_checks(rules("shell", "swift", "test (auto)"))

    def test_required_checks_are_read_from_every_matching_rule(self):
        both = rules("shell") + rules("shell", "dump")
        self.assertEqual(cut_release.required_checks(both), [("shell", ACTIONS), ("dump", ACTIONS)])

    def test_all_passing_is_green(self):
        runs = [run(1, "shell"), run(2, "swift", conclusion="skipped"), run(3, "test (auto)", conclusion="neutral")]
        status, _ = cut_release.evaluate(self.REQUIRED, runs)
        self.assertEqual(status, 0)

    def test_a_missing_check_is_pending(self):
        status, lines = cut_release.evaluate(self.REQUIRED, [run(1, "shell"), run(2, "swift")])
        self.assertEqual(status, cut_release.PENDING)
        self.assertIn("waiting test (auto): not reported yet", lines)

    def test_a_running_check_is_pending(self):
        runs = [run(1, "shell"), run(2, "swift"), run(3, "test (auto)", status="in_progress", conclusion=None)]
        self.assertEqual(cut_release.evaluate(self.REQUIRED, runs)[0], cut_release.PENDING)

    def test_a_failure_wins_over_pending(self):
        runs = [run(1, "shell", conclusion="failure"), run(2, "swift", status="queued", conclusion=None)]
        status, lines = cut_release.evaluate(self.REQUIRED, runs)
        self.assertEqual(status, 1)
        self.assertEqual(lines[0], "failed  shell: failure")

    def test_cancelled_and_timed_out_fail(self):
        for conclusion in ("cancelled", "timed_out", "action_required", "startup_failure", "stale"):
            with self.subTest(conclusion=conclusion):
                runs = [run(1, "shell", conclusion=conclusion), run(2, "swift"), run(3, "test (auto)")]
                self.assertEqual(cut_release.evaluate(self.REQUIRED, runs)[0], 1)

    def test_the_newest_run_of_a_name_counts(self):
        # A failed job that was re-run and passed.
        runs = [run(1, "shell", conclusion="failure"), run(9, "shell"), run(2, "swift"), run(3, "test (auto)")]
        self.assertEqual(cut_release.evaluate(self.REQUIRED, runs)[0], 0)
        # And the other way round: a pass followed by a failing re-run.
        runs = [run(9, "shell", conclusion="failure"), run(1, "shell"), run(2, "swift"), run(3, "test (auto)")]
        self.assertEqual(cut_release.evaluate(self.REQUIRED, runs)[0], 1)

    def test_a_same_named_run_from_another_app_does_not_count(self):
        runs = [run(1, "shell", app_id=999), run(2, "swift"), run(3, "test (auto)")]
        self.assertEqual(cut_release.evaluate(self.REQUIRED, runs)[0], cut_release.PENDING)

    def test_a_check_without_an_integration_matches_any_app(self):
        required = cut_release.required_checks(rules("shell", app_id=None))
        self.assertEqual(cut_release.evaluate(required, [run(1, "shell", app_id=999)])[0], 0)

    def test_a_similar_name_is_not_the_required_one(self):
        # "test (auto, xcode-27)" is a different job from "test (auto)".
        runs = [run(1, "shell"), run(2, "swift"), run(3, "test (auto, xcode-27)")]
        self.assertEqual(cut_release.evaluate(self.REQUIRED, runs)[0], cut_release.PENDING)

    def test_no_required_checks_is_refused(self):
        # Green against nothing proves nothing; a ruleset edit that dropped the
        # checks must not let the button through on an unchecked commit.
        self.assertEqual(cut_release.evaluate([], [run(1, "shell")])[0], 1)


class ScriptTests(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp(prefix="cut-release-")
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        self.output = os.path.join(self.root, "github_output")

    def path(self, name, text):
        full = os.path.join(self.root, name)
        with open(full, "w", encoding="utf-8") as handle:
            handle.write(text)
        return full

    def script(self, *args):
        return subprocess.run(
            [sys.executable, SCRIPT, "--output", self.output, *args],
            capture_output=True,
            text=True,
            check=False,
        )

    def written(self):
        if not os.path.exists(self.output):
            return ""
        with open(self.output, encoding="utf-8") as handle:
            return handle.read()

    def test_validate_writes_outputs(self):
        result = self.script("validate", "4.0.1", self.path("tags", "\n".join(LS_REMOTE)))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(
            self.written(), "tag=v4.0.1\nversion=4.0.1\nbase_version=4.0.1\nprerelease=false\n"
        )

    def test_a_refusal_writes_no_outputs_and_says_why(self):
        result = self.script("validate", "4.0.0", self.path("tags", "\n".join(LS_REMOTE)))
        self.assertEqual(result.returncode, 1)
        self.assertIn("::error::v4.0.0 already exists", result.stdout)
        self.assertEqual(self.written(), "")

    def test_checks_exit_statuses(self):
        required = self.path("rules.json", json.dumps(rules("shell", "swift")))
        cases = {
            0: [run(1, "shell"), run(2, "swift")],
            1: [run(1, "shell", conclusion="failure"), run(2, "swift")],
            cut_release.PENDING: [run(1, "shell")],
        }
        for expected, runs in cases.items():
            with self.subTest(expected=expected):
                lines = self.path("runs.jsonl", "".join(json.dumps(r) + "\n" for r in runs))
                self.assertEqual(self.script("checks", required, lines).returncode, expected)

    def test_current_reads_the_version_file(self):
        result = self.script("current", self.path("Version.swift", 'let version = "4.0.1-pre.9c9c964"\n'))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(self.written(), "current=4.0.1-pre.9c9c964\n")

    def test_current_refuses_a_reshaped_file(self):
        result = self.script("current", self.path("Version.swift", 'public let version = "4.0.1"\n'))
        self.assertEqual(result.returncode, 1)

    def test_next_pre_writes_the_version(self):
        result = self.script("next-pre", "v4.0.1", "ABCDEF0123456789")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(self.written(), "version=4.0.2-pre.abcdef0\n")

    def test_usage(self):
        self.assertEqual(self.script("validate", "4.0.1").returncode, 2)


if __name__ == "__main__":
    unittest.main()
