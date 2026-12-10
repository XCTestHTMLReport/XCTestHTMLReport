#!/usr/bin/env python3
"""Tests for verify_live_site.py, the check that runs after a Pages deployment.

A deployment can report success and still leave the old site live. That
happened to v4.0.0, which was missing from /v/ although its run went green.
The scenario test reproduces that run's live and expected manifests.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import contextlib
import http.client
import io
import os
import subprocess
import sys
import unittest
import urllib.error

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import verify_live_site  # noqa: E402

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "verify_live_site.py")
SITE = "https://example.invalid/XCTestHTMLReport/"


class Live:
    """A fake site that serves each body in turn, repeating the last."""

    def __init__(self, *bodies):
        self.bodies = list(bodies)
        self.urls = []

    def __call__(self, url):
        self.urls.append(url)
        body = self.bodies[0] if len(self.bodies) == 1 else self.bodies.pop(0)
        if isinstance(body, Exception):
            raise body
        return body


class VerifyLiveSiteTests(unittest.TestCase):
    def run_verify(self, live, expected, attempts=3):
        sleeps = []
        out, err = io.StringIO(), io.StringIO()
        code = 0
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                verify_live_site.verify(SITE, expected, fetcher=live,
                                        sleep=sleeps.append, attempts=attempts, delay=7)
            except SystemExit as exit_:
                code = exit_.code
        return code, out.getvalue(), err.getvalue(), sleeps

    def test_matching_site_passes_first_time(self):
        live = Live('["4.0.0"]\n')
        code, out, _, sleeps = self.run_verify(live, ["4.0.0"])
        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [])
        self.assertIn("1 version(s)", out)

    def test_the_v4_release_run_fails(self):
        """Run 48620255581 deployed ["4.0.0"] under the commit main had already
        deployed with []. Pages kept serving []. This check would have failed
        that run."""
        live = Live("[]\n")
        code, _, err, sleeps = self.run_verify(live, ["4.0.0"], attempts=3)
        self.assertEqual(code, 1)
        self.assertIn("::error::", err)
        self.assertIn("pages-deploys-are-keyed-by-commit", err)
        self.assertEqual(sleeps, [7, 7])

    def test_a_late_edge_is_retried_until_it_matches(self):
        live = Live("[]", urllib.error.URLError("timed out"), '["4.0.0"]')
        code, _, _, sleeps = self.run_verify(live, ["4.0.0"], attempts=5)
        self.assertEqual(code, 0)
        self.assertEqual(len(sleeps), 2)

    def test_a_truncated_response_is_retried(self):
        live = Live(http.client.IncompleteRead(b'["4.0'), '["4.0.0"]')
        code, _, err, sleeps = self.run_verify(live, ["4.0.0"], attempts=3)
        self.assertEqual(code, 0, err)
        self.assertEqual(len(sleeps), 1)

    def test_each_attempt_bypasses_the_cdn_with_a_fresh_query(self):
        live = Live("[]")
        self.run_verify(live, ["4.0.0"], attempts=3)
        self.assertEqual(len(set(live.urls)), 3)
        for url in live.urls:
            self.assertTrue(url.startswith(
                "https://example.invalid/XCTestHTMLReport/versions.json?verify="))

    def test_garbage_is_retried_not_a_traceback(self):
        live = Live("<html>404</html>")
        code, _, err, _ = self.run_verify(live, [], attempts=2)
        self.assertEqual(code, 1)
        self.assertNotIn("Traceback", err)

    def test_cli_rejects_bad_arguments_cleanly(self):
        for args in ([], [SITE, "not json"], [SITE, '{"a": 1}']):
            result = subprocess.run([sys.executable, SCRIPT, *args],
                                    capture_output=True, text=True, check=False)
            self.assertEqual(result.returncode, 1, args)
            self.assertIn("::error::", result.stderr)
            self.assertNotIn("Traceback", result.stderr)


if __name__ == "__main__":
    unittest.main()
