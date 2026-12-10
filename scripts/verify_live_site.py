#!/usr/bin/env python3
"""Check that a Pages deployment actually replaced the live site.

`actions/deploy-pages` names a Pages deployment after `GITHUB_SHA`. Deploying a
second artifact under a commit that was already deployed reports success but
leaves the earlier artifact live. That happened to v4.0.0. The tag pointed at
the commit main had deployed three days before, so the release run went green
while /v/4.0.0/ stayed a 404. This check turns that into a failure.

It compares the live versions.json with the one this run assembled. The Pages
CDN ignores query strings and request cache headers, and serves versions.json
with max-age=600. A deployment that changes the file therefore relies on Pages
purging the CDN, and the check keeps retrying for longer than one max-age
before it fails.

Timing: the last fetch starts before WINDOW_SECONDS have passed. A fetch gives
up once FETCH_DEADLINE_SECONDS have passed, checked between reads. Each read
blocks for at most SOCKET_TIMEOUT_SECONDS, so a fetch that keeps trickling
bytes still ends within FETCH_WORST_CASE_SECONDS. A run therefore ends within
WINDOW_SECONDS plus FETCH_WORST_CASE_SECONDS. pages.yml's verify job timeout
allows for that, so the explanation below is always printed.

Usage: verify_live_site.py <site-url> <expected-versions-json>
"""

import http.client
import json
import sys
import time
import urllib.error
import urllib.request

CDN_MAX_AGE_SECONDS = 600
WINDOW_SECONDS = 720
SOCKET_TIMEOUT_SECONDS = 10
FETCH_DEADLINE_SECONDS = 20
FETCH_WORST_CASE_SECONDS = FETCH_DEADLINE_SECONDS + SOCKET_TIMEOUT_SECONDS
# versions.json is a short list of version strings. Anything this size is not it.
MAX_BYTES = 64 * 1024
DELAY_SECONDS = 30

FIX = (
    "To publish it, push any commit to main: re-running this run deploys the "
    "same SHA again and changes nothing."
)
WHY = (
    "Pages keeps the earlier artifact when a run deploys a commit that was "
    "already deployed (a release tag on main's head, or a rerun with no new "
    "commit). See docs/learnings/pages-deploys-are-keyed-by-commit.md."
)


def fail(message):
    print(f"::error::{message}", file=sys.stderr)
    sys.exit(1)


def fetch(url, opener=urllib.request.urlopen, clock=time.monotonic):
    """Read url, giving up once FETCH_DEADLINE_SECONDS have passed. The socket
    timeout alone bounds each read, not a body that keeps trickling in."""
    deadline = clock() + FETCH_DEADLINE_SECONDS
    body = b""
    with opener(url, timeout=SOCKET_TIMEOUT_SECONDS) as response:
        while True:
            if clock() > deadline:
                raise TimeoutError(f"no complete response in {FETCH_DEADLINE_SECONDS} s")
            chunk = response.read(4096)
            if not chunk:
                return body.decode("utf-8")
            body += chunk
            if len(body) > MAX_BYTES:
                raise ValueError(f"response is over {MAX_BYTES} bytes")


def live_versions(site_url, fetcher):
    """What the live site declares, or None when it cannot be read."""
    url = f"{site_url.rstrip('/')}/versions.json"
    try:
        return json.loads(fetcher(url))
    # HTTPException covers a truncated body (IncompleteRead), which is neither
    # an OSError nor a URLError.
    except (urllib.error.URLError, http.client.HTTPException, OSError,
            ValueError) as error:
        print(f"could not read {url}: {error}")
        return None


def verify(site_url, expected, fetcher=fetch, sleep=time.sleep,
           clock=time.monotonic, window=WINDOW_SECONDS, delay=DELAY_SECONDS):
    deadline = clock() + window
    attempt = 0
    while True:
        attempt += 1
        live = live_versions(site_url, fetcher)
        if live == expected:
            print(f"live site declares {len(expected)} version(s), as deployed")
            return
        print(f"attempt {attempt}: live site declares {live!r}, "
              f"expected {expected!r}")
        # Never sleep past the deadline, so the last fetch still starts inside
        # the window.
        remaining = deadline - clock()
        if remaining <= 0:
            break
        sleep(min(delay, remaining))
    fail(
        f"the live site still declares {live!r} after {window} s; this run "
        f"deployed {expected!r}. {FIX} {WHY}"
    )


def main():
    if len(sys.argv) != 3:
        fail("usage: verify_live_site.py <site-url> <expected-versions-json>")
    try:
        expected = json.loads(sys.argv[2])
    except ValueError as error:
        fail(f"expected versions are not valid JSON: {error}")
    if not isinstance(expected, list):
        fail("expected versions must be a JSON array")
    verify(sys.argv[1], expected)


if __name__ == "__main__":
    main()
