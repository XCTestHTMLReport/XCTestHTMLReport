#!/usr/bin/env python3
"""Tests for verify_live_site.py, the check that runs after a Pages deployment.

A deployment can report success and still leave the old site live. That
happened to v4.0.0, which was missing from /v/ although its run went green.
The scenario test reproduces that run's live and expected manifests.

Time is faked: sleeps and slow fetches advance a counter, so the timing tests
run instantly and measure the same budget the job is given.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import contextlib
import http.client
import io
import os
import re
import subprocess
import sys
import unittest
import urllib.error

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import verify_live_site  # noqa: E402

SCRIPT = os.path.join(HERE, "verify_live_site.py")
WORKFLOW = os.path.join(HERE, os.pardir, ".github", "workflows", "pages.yml")
SITE = "https://example.invalid/XCTestHTMLReport/"

# What the verify job spends outside the script: runner start-up, checkout and
# Python start-up. Generous, because running out kills the job before the
# annotation is printed.
JOB_OVERHEAD_SECONDS = 120


class Clock:
    def __init__(self):
        self.now = 0.0
        self.sleeps = []

    def __call__(self):
        return self.now

    def sleep(self, seconds):
        self.sleeps.append(seconds)
        self.now += seconds


class Live:
    """A fake site that serves each body in turn, repeating the last. An
    exception is raised instead of served; each fetch costs `cost` seconds."""

    def __init__(self, clock, *bodies, cost=0.0):
        self.clock = clock
        self.bodies = list(bodies)
        self.cost = cost
        self.urls = []

    def __call__(self, url):
        self.urls.append(url)
        self.clock.now += self.cost
        body = self.bodies[0] if len(self.bodies) == 1 else self.bodies.pop(0)
        if isinstance(body, Exception):
            raise body
        return body


def verify_job_timeout_seconds():
    with open(WORKFLOW, encoding="utf-8") as handle:
        text = handle.read()
    job = text[text.index("\n  verify:\n"):]
    return int(re.search(r"timeout-minutes: (\d+)", job).group(1)) * 60


class VerifyLiveSiteTests(unittest.TestCase):
    def run_verify(self, clock, live, expected, **kwargs):
        out, err = io.StringIO(), io.StringIO()
        code = 0
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                verify_live_site.verify(SITE, expected, fetcher=live,
                                        sleep=clock.sleep, clock=clock, **kwargs)
            except SystemExit as exit_:
                code = exit_.code
        return code, out.getvalue(), err.getvalue()

    def test_matching_site_passes_first_time(self):
        clock = Clock()
        code, out, _ = self.run_verify(clock, Live(clock, '["4.0.0"]\n'), ["4.0.0"])
        self.assertEqual(code, 0)
        self.assertEqual(clock.sleeps, [])
        self.assertIn("1 version(s)", out)

    def test_the_v4_release_run_fails_and_names_the_fix(self):
        """Run 48620255581 deployed ["4.0.0"] under the commit main had already
        deployed with []. Pages kept serving []. This check fails that run, and
        says how to recover."""
        clock = Clock()
        code, _, err = self.run_verify(clock, Live(clock, "[]\n"), ["4.0.0"])
        self.assertEqual(code, 1)
        self.assertIn("::error::", err)
        self.assertIn("push any commit to main", err)
        self.assertIn("changes nothing", err)
        self.assertIn("pages-deploys-are-keyed-by-commit", err)
        self.assertNotIn("Traceback", err)

    def test_retries_for_longer_than_the_cdn_max_age(self):
        """A deployment that changes versions.json relies on Pages purging a
        CDN entry that otherwise lives for max-age. Giving up sooner could fail
        a deploy that was fine."""
        self.assertGreater(verify_live_site.WINDOW_SECONDS,
                           verify_live_site.CDN_MAX_AGE_SECONDS)
        clock = Clock()
        self.run_verify(clock, Live(clock, "[]"), ["4.0.0"])
        self.assertGreaterEqual(clock.now, verify_live_site.WINDOW_SECONDS)

    def test_a_cached_entry_that_expires_late_in_the_window_passes(self):
        clock = Clock()
        stale = ["[]"] * 21
        live = Live(clock, *stale, '["4.0.0"]')
        code, _, err = self.run_verify(clock, live, ["4.0.0"])
        self.assertEqual(code, 0, err)
        self.assertGreater(clock.now, verify_live_site.CDN_MAX_AGE_SECONDS)

    def test_worst_case_fits_the_job_timeout(self):
        """Every fetch hangs until it times out. The run must still reach its
        verdict, and print the explanation, before the job is killed."""
        clock = Clock()
        hang = urllib.error.URLError("timed out")
        live = Live(clock, hang, cost=verify_live_site.FETCH_WORST_CASE_SECONDS)
        code, _, err = self.run_verify(clock, live, ["4.0.0"])
        self.assertEqual(code, 1)
        self.assertIn("push any commit to main", err)
        self.assertLessEqual(
            clock.now,
            verify_live_site.WINDOW_SECONDS + verify_live_site.FETCH_WORST_CASE_SECONDS,
        )
        self.assertLessEqual(clock.now + JOB_OVERHEAD_SECONDS,
                             verify_job_timeout_seconds())

    def test_a_trickling_response_is_cut_off_at_the_fetch_deadline(self):
        """Each read returns within the socket timeout, but the body never
        ends. The fetch must still give up, or a run could outlast the job."""
        clock = Clock()

        class Trickle:
            def __enter__(self):
                return self

            def __exit__(self, *exc):
                return False

            def read(self, size):
                clock.now += verify_live_site.SOCKET_TIMEOUT_SECONDS - 1
                return b" "

        with self.assertRaises(TimeoutError):
            verify_live_site.fetch(SITE, opener=lambda url, timeout: Trickle(),
                                   clock=clock)
        self.assertLessEqual(clock.now, verify_live_site.FETCH_WORST_CASE_SECONDS)
        # TimeoutError is an OSError, so verify retries it like any other.
        self.assertTrue(issubclass(TimeoutError, OSError))

    def test_a_complete_response_is_read_whole(self):
        chunks = [b'["4.0', b'.0"]', b""]

        class Response:
            def __enter__(self):
                return self

            def __exit__(self, *exc):
                return False

            def read(self, size):
                return chunks.pop(0)

        body = verify_live_site.fetch(SITE, opener=lambda url, timeout: Response(),
                                      clock=Clock())
        self.assertEqual(body, '["4.0.0"]')

    def test_a_late_edge_is_retried_until_it_matches(self):
        clock = Clock()
        live = Live(clock, "[]", urllib.error.URLError("timed out"), '["4.0.0"]')
        code, _, _ = self.run_verify(clock, live, ["4.0.0"])
        self.assertEqual(code, 0)
        self.assertEqual(len(clock.sleeps), 2)

    def test_a_truncated_response_is_retried(self):
        clock = Clock()
        live = Live(clock, http.client.IncompleteRead(b'["4.0'), '["4.0.0"]')
        code, _, err = self.run_verify(clock, live, ["4.0.0"])
        self.assertEqual(code, 0, err)
        self.assertEqual(len(clock.sleeps), 1)

    def test_reads_the_manifest_at_the_site_root(self):
        clock = Clock()
        live = Live(clock, '["4.0.0"]')
        self.run_verify(clock, live, ["4.0.0"])
        self.assertEqual(live.urls,
                         ["https://example.invalid/XCTestHTMLReport/versions.json"])

    def test_garbage_is_retried_not_a_traceback(self):
        clock = Clock()
        code, _, err = self.run_verify(clock, Live(clock, "<html>404</html>"), [],
                                       window=60)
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
