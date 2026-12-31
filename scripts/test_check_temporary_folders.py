#!/usr/bin/env python3
"""Tests for check_temporary_folders.py, which fails a test run that leaves
temporary folders behind.

Standard library only, like the other script tests here. The tests that run a
command need macOS, which the `shell` lint job does not have; `test.yml` runs the
script itself there.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import check_temporary_folders as guard  # noqa: E402

SCRIPT = os.path.abspath(guard.__file__)


class LeftoversTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.parent = folder.name
        self.make("run")

    def make(self, *names):
        for name in names:
            os.makedirs(os.path.join(self.parent, name))

    def touch(self, *names):
        for name in names:
            with open(os.path.join(self.parent, name), "w", encoding="utf-8"):
                pass

    def left(self):
        return guard.leftovers(self.parent, "run")

    def test_an_empty_folder_has_no_leftovers(self):
        self.assertEqual(self.left(), [])

    def test_a_folder_and_a_file_are_leftovers(self):
        self.make("run/0C0C059C-9F9E-4A6D-97E4-ACBDA09A0E5C")
        self.touch("run/a.txt")
        self.assertEqual(self.left(), ["0C0C059C-9F9E-4A6D-97E4-ACBDA09A0E5C", "a.txt"])

    def test_a_folder_made_for_a_child_is_a_leftover(self):
        self.make("run.xchtmlreport-1-xcresulttool-1")
        self.assertEqual(self.left(), ["run.xchtmlreport-1-xcresulttool-1"])

    def test_what_others_leave_is_not_ours(self):
        self.make("other", "running", "xchtmlreport-1-export-1")
        self.assertEqual(self.left(), [])

    def test_only_what_swift_test_leaves_itself_is_allowed(self):
        self.make("run/TemporaryItems/NSIRD_swift-test_a1")
        self.assertEqual(self.left(), [])
        self.make("run/TemporaryItems/NSIRD_xchtmlreport_a1")
        self.assertEqual(self.left(), ["TemporaryItems/NSIRD_xchtmlreport_a1"])

    def test_what_swift_test_leaves_is_only_allowed_empty(self):
        self.make("run/TemporaryItems/NSIRD_swift-test_a1/inside")
        self.assertEqual(self.left(), ["TemporaryItems/NSIRD_swift-test_a1"])

    def test_the_files_of_xcrun_and_swiftpm_are_allowed(self):
        self.touch("run/xcrun_db", "run/_Users_me_.build.lock")
        self.assertEqual(self.left(), [])
        self.make("run/xcrun_db-1", "run/_a.lock")
        self.assertEqual(self.left(), ["_a.lock", "xcrun_db-1"])

    def test_the_folder_of_swift_build_is_only_allowed_with_nothing_else_in_it(self):
        self.make("run/TemporaryDirectory.Bnb8V2")
        self.assertEqual(self.left(), ["TemporaryDirectory.Bnb8V2"])
        self.touch("run/TemporaryDirectory.Bnb8V2/.keep-directory")
        self.assertEqual(self.left(), [])
        self.touch("run/TemporaryDirectory.Bnb8V2/a.txt")
        self.assertEqual(self.left(), ["TemporaryDirectory.Bnb8V2"])

    def test_a_leftover_is_described_with_its_content(self):
        self.make("run/empty", "run/full/inside")
        self.assertEqual(guard.describe(self.parent, "run", "empty"), "empty/ holds nothing")
        self.assertEqual(guard.describe(self.parent, "run", "full"), "full/ holds inside")

    def test_waiting_ends(self):
        with mock.patch.object(guard, "PATIENCE", 0):
            self.assertFalse(guard.wait_until(lambda: False))
            self.assertTrue(guard.wait_until(lambda: True))
        self.assertFalse(guard.wait_until(lambda: False, stopped=[signal.SIGTERM]))


class FamilyTests(unittest.TestCase):
    def test_a_failed_look_does_not_say_that_the_command_has_ended(self):
        with subprocess.Popen(["/bin/sleep", "60"], start_new_session=True) as process:
            family = guard.Family(process.pid)
            for code, output in ((-signal.SIGINT, ""), (1, ""), (0, "")):
                failed = subprocess.CompletedProcess([], code, output, "")
                with mock.patch.object(guard.subprocess, "run", return_value=failed):
                    self.assertEqual(family.look(), {process.pid})
                    with mock.patch.object(guard.os, "kill") as kill:
                        family.signal(signal.SIGTERM)
                    kill.assert_not_called()
            self.assertEqual(family.look(), {process.pid})
            self.assertTrue(family.end())
            self.assertEqual(process.wait(timeout=5), -signal.SIGTERM)


@unittest.skipUnless(sys.platform == "darwin", "macOS has the temporary directory this checks")
class CommandTests(unittest.TestCase):
    # Python's own `tempfile` follows TMPDIR, so the commands ask the system.
    HERE = f"import os, sys; here = os.confstr({guard.TEMPORARY}); "

    # What these leave stays there, so there is no point in waiting for it.
    IMPATIENT = (
        "import sys; import check_temporary_folders as guard; "
        "guard.PATIENCE = 0; sys.exit(guard.main(sys.argv[1:]))"
    )

    def arguments(self, code, patience=0):
        script = self.IMPATIENT.replace("PATIENCE = 0", f"PATIENCE = {patience}")
        return [sys.executable, "-c", script, sys.executable, "-c", self.HERE + code]

    def run_script(self, code, patience=0):
        return subprocess.run(
            self.arguments(code, patience),
            cwd=os.path.dirname(SCRIPT),
            capture_output=True,
            text=True,
            check=False,
        )

    def test_a_clean_command_passes_and_its_folder_is_gone(self):
        result = self.run_script("print(here)")
        self.assertEqual(result.returncode, 0, result.stderr)
        here = result.stdout.splitlines()[0]
        self.assertIn("check-temporary-folders-", here)
        self.assertFalse(os.path.exists(here))

    def test_a_command_that_leaves_a_folder_fails(self):
        result = self.run_script("print(here); os.mkdir(here + 'left')")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("::error::Left in the temporary directory: left/ holds nothing", result.stderr)
        self.assertFalse(os.path.exists(result.stdout.splitlines()[0]))

    def test_the_commands_own_failure_is_kept(self):
        result = self.run_script("os.mkdir(here + 'left'); sys.exit(7)")
        self.assertEqual(result.returncode, 7)
        self.assertIn("left/", result.stderr)

    def test_a_folder_nobody_may_read_is_named_and_deleted(self):
        result = self.run_script("print(here); os.makedirs(here + 'a/b'); os.chmod(here + 'a', 0)")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("a/ cannot be read: Permission denied", result.stderr)
        self.assertNotIn("Traceback", result.stderr)
        self.assertFalse(os.path.exists(result.stdout.splitlines()[0]))

    def test_a_command_that_deletes_its_temporary_directory(self):
        for status, expected in ((5, 5), (0, 2)):
            with self.subTest(status=status):
                result = self.run_script(f"os.rmdir(here); sys.exit({status})")
                self.assertEqual(result.returncode, expected, result.stderr)
                self.assertIn("Nothing was checked", result.stderr)
                self.assertNotIn("Traceback", result.stderr)

    def test_a_command_that_does_not_exist(self):
        result = subprocess.run(
            [sys.executable, SCRIPT, "/nonexistent"], capture_output=True, text=True, check=False
        )
        self.assertEqual(result.returncode, 127)
        self.assertIn("::error::Cannot run /nonexistent", result.stderr)
        self.assertNotIn("Traceback", result.stderr)

    # Starts a process that outlives the command, whose parent is gone at once.
    ORPHAN = (
        "import subprocess; "
        "child = subprocess.Popen([sys.executable, '-c', {code!r}, here], "
        "stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); print(here, child.pid, flush=True)"
    )

    def test_what_a_process_leaves_after_the_command_has_ended_counts(self):
        late = "import os, sys, time; time.sleep(1); os.mkdir(sys.argv[1] + 'late')"
        result = self.run_script(self.ORPHAN.format(code=late), patience=3)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("late/ holds nothing", result.stderr)
        self.assertFalse(os.path.exists(result.stdout.split()[0]))

    def test_the_folder_stays_while_a_process_may_use_it(self):
        result = self.run_script(self.ORPHAN.format(code="import time; time.sleep(60)"))
        here, child = result.stdout.split()
        os.kill(int(child), signal.SIGKILL)
        self.assertTrue(os.path.isdir(here))
        os.rmdir(here)
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("left a process that still runs", result.stderr)

    def test_a_check_stopped_while_it_waits_for_a_process(self):
        code = self.ORPHAN.format(code="import time; time.sleep(60)")
        with subprocess.Popen(
            self.arguments(code, patience=30), cwd=os.path.dirname(SCRIPT),
            stdout=subprocess.PIPE, text=True,
        ) as process:
            here, child = process.stdout.readline().split()
            time.sleep(1.5)
            process.send_signal(signal.SIGTERM)
            self.assertEqual(process.wait(timeout=20), 128 + signal.SIGTERM)
        self.assertFalse(os.path.exists(here))
        with self.assertRaises(ProcessLookupError):
            os.kill(int(child), 0)

    def test_a_stopped_check_ends_the_command_and_deletes_its_folder(self):
        # The command has a child in a process group of its own, as `swift test`
        # does, and neither heeds the signal.
        code = (
            "import signal, subprocess, time; signal.signal(signal.SIGTERM, signal.SIG_IGN); "
            "child = subprocess.Popen(['/bin/sleep', '60'], start_new_session=True); "
            "os.mkdir(here + 'left'); print(here, child.pid, flush=True); time.sleep(60)"
        )
        for number in (signal.SIGTERM, signal.SIGINT):
            with self.subTest(signal=number), subprocess.Popen(
                self.arguments(code), cwd=os.path.dirname(SCRIPT), stdout=subprocess.PIPE,
                stderr=subprocess.PIPE, text=True,
            ) as process:
                here, child = process.stdout.readline().split()
                process.send_signal(number)
                _, errors = process.communicate(timeout=30)
                self.assertEqual(process.returncode, 128 + number, errors)
                self.assertEqual(errors, "")
                self.assertFalse(os.path.exists(here))
                with self.assertRaises(ProcessLookupError):
                    os.kill(int(child), 0)


class UsageTests(unittest.TestCase):
    def test_no_command_is_a_usage_error(self):
        result = subprocess.run([sys.executable, SCRIPT], capture_output=True, check=False)
        self.assertEqual(result.returncode, 2)


if __name__ == "__main__":
    unittest.main()
