#!/usr/bin/env python3
"""Tests for scripts/release/cut_release.sh, against a stand-in `gh`.

The script is the Cut release workflow's API calls, and the paths worth
pinning are the ones a real run reaches only when GitHub misbehaves: a read
that fails after a merge, a branch that will not delete. Each case puts a fake
`gh` first on PATH that answers from a table of glob patterns over its
arguments, records every call, and asserts on the script's exit status,
`::error::` line, $GITHUB_OUTPUT and the calls it made.

Standard library only, like the other script tests here. Needs bash, jq and
base64, which the runner and a Mac both have.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import json
import os
import shutil
import stat
import subprocess
import tempfile
import textwrap
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "release", "cut_release.sh")

# The fake gh: the first rule whose pattern matches the joined arguments
# decides the exit status and what is printed. Unmatched calls print {}.
FAKE_GH = textwrap.dedent(
    """\
    #!/usr/bin/env python3
    import fnmatch, json, os, sys
    args = " ".join(sys.argv[1:])
    with open(os.environ["FAKE_GH_LOG"], "a") as log:
        log.write(args + "\\n")
    with open(os.environ["FAKE_GH_RULES"]) as handle:
        rules = json.load(handle)
    for pattern, status, out in rules:
        if fnmatch.fnmatchcase(args, pattern):
            if out:
                (sys.stdout if status == 0 else sys.stderr).write(out + "\\n")
            sys.exit(status)
    print("{}")
    """
)

OLD_FILE = '{"content": "bGV0IHZlcnNpb24gPSAiNC4wLjEtcHJlIgo=", "sha": "blob"}'  # 4.0.1-pre


class CutReleaseShTests(unittest.TestCase):
    def setUp(self):
        if not (shutil.which("bash") and shutil.which("jq") and shutil.which("base64")):
            self.skipTest("needs bash, jq and base64")
        self.root = tempfile.mkdtemp(prefix="cut-release-sh-")
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        bin_dir = os.path.join(self.root, "bin")
        os.mkdir(bin_dir)
        gh = os.path.join(bin_dir, "gh")
        with open(gh, "w", encoding="utf-8") as handle:
            handle.write(FAKE_GH)
        os.chmod(gh, os.stat(gh).st_mode | stat.S_IEXEC)
        self.log = os.path.join(self.root, "gh.log")
        self.rules = os.path.join(self.root, "rules.json")
        self.output = os.path.join(self.root, "github_output")
        open(self.output, "w").close()
        self.env = dict(
            os.environ,
            PATH=bin_dir + os.pathsep + os.environ["PATH"],
            FAKE_GH_LOG=self.log,
            FAKE_GH_RULES=self.rules,
            GH_REPO="o/r",
            VERSION="4.0.1",
            TAG="v4.0.1",
            BRANCH="release/v4.0.1",
            FILE="Sources/XCTestHTMLReport/Version.swift",
            GITHUB_OUTPUT=self.output,
            RUNNER_TEMP=self.root,
        )

    def run_script(self, rules, *args):
        with open(self.rules, "w", encoding="utf-8") as handle:
            json.dump(rules, handle)
        return subprocess.run(
            ["bash", SCRIPT, *args], env=self.env, capture_output=True, text=True, check=False
        )

    def calls(self):
        with open(self.log, encoding="utf-8") as handle:
            return handle.read().splitlines()

    def written(self):
        with open(self.output, encoding="utf-8") as handle:
            return handle.read()

    def assertFails(self, result, fragment):
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("::error::", result.stdout)
        self.assertIn(fragment, result.stdout)

    # --- merge, main has not moved ------------------------------------------

    CHANGES_VERSION_ONLY = [
        ["api repos/o/r/compare/main...head --jq .behind_by", 0, "0"],
        ["api repos/o/r/compare/main...head --jq *files*", 0, "Sources/XCTestHTMLReport/Version.swift"],
        ["api repos/o/r/contents/Sources/XCTestHTMLReport/Version.swift?ref=head --jq .content", 0, "bGV0IHZlcnNpb24gPSAiNC4wLjEiCg=="],
    ]
    UP_TO_DATE = CHANGES_VERSION_ONLY + [["api -X PUT repos/o/r/pulls/7/merge*", 0, "merged"]]

    def test_a_clean_merge_writes_its_sha(self):
        rules = self.UP_TO_DATE + [["api repos/o/r/git/commits/* --jq .tree.sha", 0, "tree"]]
        result = self.run_script(rules, "merge", "7", "head")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.written(), "sha=merged\n")

    def test_a_merge_whose_tree_differs_is_not_tagged(self):
        rules = self.UP_TO_DATE + [
            ["api repos/o/r/git/commits/merged --jq .tree.sha", 0, "tree-with-more"],
            ["api repos/o/r/git/commits/head --jq .tree.sha", 0, "tree"],
        ]
        self.assertFails(self.run_script(rules, "merge", "7", "head"), "main moved during the merge")
        self.assertEqual(self.written(), "")

    def test_failed_tree_reads_fail_rather_than_compare_equal(self):
        # Both reads failing used to leave two empty strings, which compared
        # equal, and the unchecked merge commit went on to be tagged.
        rules = self.UP_TO_DATE + [["api repos/o/r/git/commits/*", 1, "HTTP 502"]]
        self.assertFails(self.run_script(rules, "merge", "7", "head"), "could not read its tree")
        self.assertEqual(self.written(), "")

    def test_a_failed_read_of_the_head_tree_fails_too(self):
        rules = self.UP_TO_DATE + [
            ["api repos/o/r/git/commits/merged --jq .tree.sha", 0, "tree"],
            ["api repos/o/r/git/commits/head --jq .tree.sha", 1, "HTTP 502"],
        ]
        self.assertFails(self.run_script(rules, "merge", "7", "head"), "checked head's tree")
        self.assertEqual(self.written(), "")

    def test_a_head_changing_more_than_the_version_is_not_merged(self):
        # A pull request from a branch of the same name that is not the one
        # this workflow opened, or one somebody pushed to since.
        rules = [
            ["api repos/o/r/compare/main...head --jq .behind_by", 0, "0"],
            ["api repos/o/r/compare/main...head --jq *files*", 0, ".github/workflows/release.yml,Sources/XCTestHTMLReport/Version.swift"],
            ["api -X PUT repos/o/r/pulls/7/merge*", 0, "merged"],
        ]
        self.assertFails(self.run_script(rules, "merge", "7", "head"), "not the version pull request")
        self.assertFalse([c for c in self.calls() if "pulls/7/merge" in c])

    def test_a_head_setting_another_version_is_not_merged(self):
        rules = [
            ["api repos/o/r/compare/main...head --jq .behind_by", 0, "0"],
            ["api repos/o/r/compare/main...head --jq *files*", 0, "Sources/XCTestHTMLReport/Version.swift"],
            ["api repos/o/r/contents/*", 0, "bGV0IHZlcnNpb24gPSAiOS45LjkiCg=="],  # 9.9.9
            ["api -X PUT repos/o/r/pulls/7/merge*", 0, "merged"],
        ]
        self.assertFails(self.run_script(rules, "merge", "7", "head"), "does not set")
        self.assertFalse([c for c in self.calls() if "pulls/7/merge" in c])

    def test_a_refused_merge_says_so(self):
        rules = self.CHANGES_VERSION_ONLY + [["api -X PUT repos/o/r/pulls/7/merge*", 1, "HTTP 405"]]
        self.assertFails(self.run_script(rules, "merge", "7", "head"), "GitHub refused to merge #7")

    # --- merge, main moved --------------------------------------------------

    MOVED = [
        ["api repos/o/r/compare/main...head*", 0, "2"],
        ["api repos/o/r/git/ref/heads/main*", 0, "mainsha"],
        ["pr close 7*", 0, ""],
        ["pr list*", 0, ""],
    ]

    def test_a_move_replaces_the_pull_request_from_mains_tip(self):
        rules = self.MOVED + [
            ["api -X DELETE repos/o/r/git/refs/heads/release/v4.0.1", 0, ""],
            ["api -X POST repos/o/r/git/refs*", 0, "{}"],
            ["api repos/o/r/contents/*", 0, OLD_FILE],
            ["api -X PUT repos/o/r/contents/*", 0, "{}"],
            ["pr create*", 0, "https://github.com/o/r/pull/8"],
        ]
        result = self.run_script(rules, "merge", "7", "head")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.written(), "number=8\nretry=true\n")
        self.assertIn("api -X POST repos/o/r/git/refs -f ref=refs/heads/release/v4.0.1 -f sha=mainsha", self.calls())

    def test_a_failed_delete_never_reopens_on_the_old_branch(self):
        # The old branch is still there and still behind. Reusing it opened a
        # replacement whose checks were already done, and merge --last then
        # blamed main for moving again.
        rules = self.MOVED + [
            ["api -X DELETE repos/o/r/git/refs/heads/release/v4.0.1", 1, "HTTP 500"],
            ["api repos/o/r/git/ref/heads/release/v4.0.1", 0, "{}"],
            ["api -X POST repos/o/r/git/refs*", 1, "HTTP 422: Reference already exists"],
            ["pr create*", 0, "https://github.com/o/r/pull/8"],
        ]
        result = self.run_script(rules, "merge", "7", "head")
        self.assertFails(result, "could not create release/v4.0.1 at mainsha")
        self.assertIn("delete it", result.stdout)
        self.assertFalse([c for c in self.calls() if c.startswith("pr create")])
        self.assertNotIn("retry=true", self.written())

    def test_a_second_move_stops_with_instructions(self):
        rules = [["api repos/o/r/compare/main...head*", 0, "1"]]
        self.assertFails(self.run_script(rules, "merge", "8", "head", "--last"), "main moved again")
        self.assertFalse([c for c in self.calls() if c.startswith("pr close")])

    # --- open ---------------------------------------------------------------

    def test_open_picks_up_a_pull_request_already_open(self):
        # The fake answers as the --jq filter would; that the filter keeps
        # forks out is pinned by the next test, on the arguments.
        result = self.run_script([["pr list*", 0, "5"]], "open", "base")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.written(), "number=5\n")
        self.assertEqual(len(self.calls()), 1)

    def test_open_ignores_pull_requests_from_forks(self):
        self.run_script([["pr list*", 0, "5"]], "open", "base")
        listing = self.calls()[0]
        self.assertIn("isCrossRepository", listing)
        self.assertIn("select(.isCrossRepository | not)", listing)

    def test_open_creates_the_branch_commit_and_pull_request(self):
        rules = [
            ["pr list*", 0, ""],
            ["api repos/o/r/git/ref/heads/release/v4.0.1", 1, "HTTP 404"],
            ["api -X POST repos/o/r/git/refs*", 0, "{}"],
            ["api repos/o/r/contents/*", 0, OLD_FILE],
            ["api -X PUT repos/o/r/contents/*", 0, "{}"],
            ["pr create*", 0, "https://github.com/o/r/pull/9"],
        ]
        result = self.run_script(rules, "open", "base")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.written(), "number=9\n")
        put = [c for c in self.calls() if c.startswith("api -X PUT repos/o/r/contents/")]
        self.assertEqual(len(put), 1)
        self.assertIn("message=Set the version to 4.0.1", put[0])


if __name__ == "__main__":
    unittest.main()
