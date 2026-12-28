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
import socket
import subprocess
import sys
import threading
import time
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
        live = Live(clock, hang, cost=verify_live_site.FETCH_DEADLINE_SECONDS)
        code, _, err = self.run_verify(clock, live, ["4.0.0"])
        self.assertEqual(code, 1)
        self.assertIn("push any commit to main", err)
        self.assertLessEqual(
            clock.now,
            verify_live_site.WINDOW_SECONDS + verify_live_site.FETCH_DEADLINE_SECONDS,
        )
        self.assertLessEqual(clock.now + JOB_OVERHEAD_SECONDS,
                             verify_job_timeout_seconds())

    def test_a_missing_file_fails_and_names_the_fix(self):
        """What a second deployment of a commit adds never goes live, though
        versions.json is the same as before."""
        clock = Clock()
        asked = []

        def finder(url):
            asked.append(url)
            clock.now += verify_live_site.FETCH_DEADLINE_SECONDS
            return False

        live = Live(clock, "[]", cost=verify_live_site.FETCH_DEADLINE_SECONDS)
        code, _, err = self.run_verify(clock, live, [], files=["report/", "media/demo.mp4"],
                                       finder=finder)
        self.assertEqual(code, 1)
        self.assertIn("media/demo.mp4", err)
        self.assertIn("push any commit to main", err)
        self.assertEqual(set(asked), {
            "https://example.invalid/XCTestHTMLReport/report/",
            "https://example.invalid/XCTestHTMLReport/media/demo.mp4"})
        self.assertLessEqual(clock.now + JOB_OVERHEAD_SECONDS,
                             verify_job_timeout_seconds())

    def test_a_file_that_appears_late_passes(self):
        clock = Clock()
        found = iter([False, True])
        code, _, err = self.run_verify(clock, Live(clock, "[]"), [],
                                       files=["media/demo.mp4"],
                                       finder=lambda _: next(found))
        self.assertEqual(code, 0, err)
        self.assertEqual(len(clock.sleeps), 1)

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


class Server:
    """A local HTTP server on a raw socket, so a test controls every byte and
    every pause. The fetch under test is real urllib, whose HTTPResponse.read(n)
    blocks until it has n bytes; a fake that returns one byte per read would
    hide exactly the overrun these tests exist for.

    Modes: "ok" answers at once; "length" and "chunked" send headers and then
    trickle the body a byte at a time; "silent" accepts and never answers."""

    BODY = b'["4.0.0", "3.0.0", "2.2.0"]'
    BYTE_INTERVAL = 0.2

    def __init__(self, mode):
        self.mode = mode
        self.stop = threading.Event()
        self.listener = socket.create_server(("127.0.0.1", 0))
        self.url = f"http://127.0.0.1:{self.listener.getsockname()[1]}/versions.json"
        threading.Thread(target=self.accept, daemon=True).start()

    def close(self):
        self.stop.set()
        self.listener.close()

    def accept(self):
        while not self.stop.is_set():
            try:
                conn, _ = self.listener.accept()
            except OSError:
                return
            threading.Thread(target=self.serve, args=(conn,), daemon=True).start()

    def trickle(self, conn, data):
        for byte in data:
            if self.stop.wait(self.BYTE_INTERVAL):
                return
            conn.sendall(bytes([byte]))

    def serve(self, conn):
        with conn:
            try:
                conn.recv(65536)
                if self.mode == "silent":
                    self.stop.wait()
                elif self.mode == "ok":
                    conn.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: %d\r\n"
                                 b"Connection: close\r\n\r\n%s" % (len(self.BODY), self.BODY))
                elif self.mode == "length":
                    conn.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: %d\r\n"
                                 b"Connection: close\r\n\r\n" % len(self.BODY))
                    self.trickle(conn, self.BODY)
                elif self.mode == "chunked":
                    conn.sendall(b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n"
                                 b"Connection: close\r\n\r\n")
                    self.trickle(conn, b"%x\r\n%s\r\n0\r\n\r\n" % (len(self.BODY), self.BODY))
            except OSError:
                pass


class FetchDeadlineTests(unittest.TestCase):
    """Real urllib against Server. Untouched, each trickling body takes over
    five seconds; the fetch is given one."""

    DEADLINE = 1.0
    # Thread start-up and scheduling on a loaded CI runner.
    SLACK = 1.0

    def serve(self, mode):
        server = Server(mode)
        self.addCleanup(server.close)
        return server.url

    def timed_fetch(self, url):
        started = time.monotonic()
        try:
            return verify_live_site.fetch(url, deadline=self.DEADLINE), None, \
                time.monotonic() - started
        except Exception as error:  # the test asserts on its type
            return None, error, time.monotonic() - started

    def assertCutOff(self, mode):
        self.assertGreater(len(Server.BODY) * Server.BYTE_INTERVAL, 5 * self.DEADLINE)
        body, error, elapsed = self.timed_fetch(self.serve(mode))
        self.assertIsNone(body)
        self.assertIsInstance(error, TimeoutError)
        self.assertLess(elapsed, self.DEADLINE + self.SLACK)

    def test_a_trickling_content_length_body_is_cut_off(self):
        self.assertCutOff("length")

    def test_a_trickling_chunked_body_is_cut_off(self):
        self.assertCutOff("chunked")

    def test_a_server_that_never_answers_is_cut_off(self):
        """The deadline covers connect and headers too, not just the body."""
        self.assertCutOff("silent")

    def test_a_prompt_response_is_read_whole(self):
        body, error, _ = self.timed_fetch(self.serve("ok"))
        self.assertIsNone(error)
        self.assertEqual(body, Server.BODY.decode())

    def test_a_timeout_is_retried_by_verify(self):
        """TimeoutError is an OSError, which live_versions treats as "not yet"."""
        self.assertTrue(issubclass(TimeoutError, OSError))


if __name__ == "__main__":
    unittest.main()
