#!/usr/bin/env python3
"""Tests for mac_jobs_needed.py, which lets a pull request skip the Mac jobs.

A wrong "false" would let a change to the code merge with its required tests
skipped, so most of these are about when it must say "true".
"""

import os
import subprocess
import sys
import tempfile
import unittest

from mac_jobs_needed import is_documentation

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "mac_jobs_needed.py")


class MacJobsNeededTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = folder.name
        # Not the GIT_DIR of a hook, nor the settings of whoever runs this.
        self.environment = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        self.environment.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_SYSTEM=os.devnull)
        self.environment["GITHUB_BASE_REF"] = "main"
        self.git("init", "-q", "-b", "main")
        self.commit({"Sources/a.swift": "let a = 1\nlet b = 2\nlet c = 3\n", "README.md": "one\n"})
        self.git("switch", "-q", "-c", "change")

    def git(self, *arguments):
        subprocess.run(
            ["git", "-C", self.root, "-c", "user.name=t", "-c", "user.email=t@example.com",
             "-c", "commit.gpgsign=false", *arguments],
            check=True, capture_output=True, env=self.environment,
        )

    def write(self, files):
        for path, text in files.items():
            full = os.path.join(self.root, path)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            with open(full, "w", encoding="utf-8") as handle:
                handle.write(text)

    def commit(self, files):
        self.write(files)
        self.git("add", "-A")
        self.git("commit", "-q", "--allow-empty", "-m", "change")

    def merge(self):
        """The commit GitHub makes for a pull request: base first, then head."""
        self.git("switch", "-q", "main")
        self.git("merge", "-q", "--no-ff", "-m", "merge", "change")

    def answer(self):
        result = subprocess.run(
            [sys.executable, SCRIPT, self.root],
            capture_output=True, text=True, env=self.environment,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def assertNeeded(self, needed, *paths):
        self.commit({path: "new\n" for path in paths})
        self.merge()
        self.assertEqual(self.answer(), f"needed={'true' if needed else 'false'}\n")

    def test_documentation_needs_no_mac(self):
        self.assertNeeded(
            False, "README.md", "docs/learnings/a trap é.md", "docs/images/logo.png",
            "site/index.html", ".github/PULL_REQUEST_TEMPLATE.md", "scripts/version-compare/README.md",
        )

    def test_one_other_file_is_enough(self):
        self.assertNeeded(True, "README.md", "docs/a.md", "Sources/a.swift")

    def test_files_the_jobs_use(self):
        paths = (
            "Package.resolved", "prepareTestResults.sh", "scripts/verify_fixtures.sh",
            ".github/workflows/test.yml", ".github/actions/mac-jobs-needed/action.yml",
            "visual/tests/a11y.spec.ts", "mise.toml", "a-new-file",
        )
        for path in paths:
            with self.subTest(path=path):
                self.assertFalse(is_documentation(path))

    def test_markdown_inside_an_input_folder(self):
        for folder in ("Sources", "Tests", "XCTestHTMLReportSampleApp", "DemoApp", "visual"):
            with self.subTest(folder=folder):
                self.assertFalse(is_documentation(f"{folder}/README.md"))

    def test_folder_names_match_whole(self):
        self.assertNeeded(True, "docs-tool/run.py")

    def test_source_moved_into_docs(self):
        os.makedirs(os.path.join(self.root, "docs"))
        self.git("mv", "Sources/a.swift", "docs/a.swift")
        self.commit({})
        self.merge()
        self.assertEqual(self.answer(), "needed=true\n")

    def test_code_in_an_earlier_commit(self):
        self.commit({"Sources/a.swift": "let a = 2\n"})
        self.assertNeeded(True, "README.md")

    def test_code_that_only_the_base_branch_changed(self):
        self.git("switch", "-q", "main")
        self.commit({"Sources/b.swift": "let b = 1\n"})
        self.git("switch", "-q", "change")
        self.assertNeeded(False, "README.md")

    def test_base_is_not_main(self):
        self.commit({"docs/a.md": "new\n"})
        self.merge()
        for base in ("feature", "refs/heads/main", "main-2", ""):
            with self.subTest(base=base):
                self.environment["GITHUB_BASE_REF"] = base
                self.assertEqual(self.answer(), "needed=true\n")
        del self.environment["GITHUB_BASE_REF"]
        self.assertEqual(self.answer(), "needed=true\n")

    def test_base_changed_to_main_later(self):
        """The same head, first compared with a feature branch that has code."""
        self.git("branch", "-m", "change", "parent")
        self.commit({"Sources/a.swift": "let a = 2\n"})
        self.git("switch", "-q", "-c", "change")
        self.commit({"docs/a.md": "new\n"})
        self.git("switch", "-q", "parent")
        self.git("merge", "-q", "--no-ff", "-m", "merge", "change")
        self.environment["GITHUB_BASE_REF"] = "parent"
        self.assertEqual(self.answer(), "needed=true\n")
        self.merge()
        self.environment["GITHUB_BASE_REF"] = "main"
        self.assertEqual(self.answer(), "needed=true\n")

    def test_not_a_merge_commit(self):
        self.commit({"README.md": "two\n"})
        self.assertEqual(self.answer(), "needed=true\n")

    def test_no_change(self):
        self.commit({})
        self.merge()
        self.assertEqual(self.answer(), "needed=true\n")

    def test_not_a_repository(self):
        with tempfile.TemporaryDirectory() as folder:
            self.root = folder
            self.assertEqual(self.answer(), "needed=true\n")


if __name__ == "__main__":
    unittest.main()
