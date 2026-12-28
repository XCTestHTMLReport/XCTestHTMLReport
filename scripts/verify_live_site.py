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

Timing: the last fetch starts before WINDOW_SECONDS have passed. Each fetch,
including DNS, connect, TLS and headers, runs on a daemon thread that is given
FETCH_DEADLINE_SECONDS and then abandoned. A socket timeout alone would not
do: it restarts on every byte, and HTTPResponse.read(n) blocks until it has n
bytes or EOF, so a trickling body could hold one read for many minutes. A run
therefore ends within WINDOW_SECONDS plus FETCH_DEADLINE_SECONDS for
versions.json and for each file. pages.yml's verify job timeout allows for that,
so the explanation below is always printed.

Files named after the versions must be on the live site too. This only asks
whether they are there. If recording fails and a re-run succeeds, Pages keeps
the first attempt with its earlier clip, and that passes: the next merge
records again.

Usage: verify_live_site.py <site-url> <expected-versions-json> [<file>...]
"""

import http.client
import json
import sys
import threading
import time
import urllib.error
import urllib.request

CDN_MAX_AGE_SECONDS = 600
WINDOW_SECONDS = 720
SOCKET_TIMEOUT_SECONDS = 10
FETCH_DEADLINE_SECONDS = 20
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


def fetch(url, opener=urllib.request.urlopen, deadline=FETCH_DEADLINE_SECONDS):
    """Read url in at most `deadline` seconds of wall-clock time, whatever the
    network does. A fetch still running at the deadline is left on its daemon
    thread, which dies with the process, and reported as a timeout."""
    outcome = {}

    def work():
        try:
            with opener(url, timeout=SOCKET_TIMEOUT_SECONDS) as response:
                outcome["body"] = response.read(MAX_BYTES + 1)
        except BaseException as error:  # handed to the caller below
            outcome["error"] = error

    worker = threading.Thread(target=work, daemon=True)
    worker.start()
    worker.join(deadline)
    if worker.is_alive():
        raise TimeoutError(f"no complete response in {deadline} s")
    if "error" in outcome:
        raise outcome["error"]
    body = outcome["body"]
    if len(body) > MAX_BYTES:
        raise ValueError(f"response is over {MAX_BYTES} bytes")
    return body.decode("utf-8")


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


def is_live(url):
    """Whether url is there. HEAD, because a clip is large."""
    try:
        fetch(urllib.request.Request(url, method="HEAD"))
        return True
    except (http.client.HTTPException, OSError) as error:
        print(f"could not find {url}: {error}")
        return False


def verify(site_url, expected, files=(), fetcher=fetch, finder=is_live, sleep=time.sleep,
           clock=time.monotonic, window=WINDOW_SECONDS, delay=DELAY_SECONDS):
    deadline = clock() + window
    attempt = 0
    while True:
        attempt += 1
        live = live_versions(site_url, fetcher)
        lost = []
        if live == expected:
            lost = [name for name in files
                    if not finder(f"{site_url.rstrip('/')}/{name}")]
            if not lost:
                print(f"live site declares {len(expected)} version(s), as deployed")
                return
            print(f"attempt {attempt}: live site has no {', '.join(lost)}")
        else:
            print(f"attempt {attempt}: live site declares {live!r}, "
                  f"expected {expected!r}")
        # Never sleep past the deadline, so the last fetch still starts inside
        # the window.
        remaining = deadline - clock()
        if remaining <= 0:
            break
        sleep(min(delay, remaining))
    if lost:
        fail(f"the live site still has no {', '.join(lost)} after {window} s. "
             f"{FIX} {WHY}")
    fail(
        f"the live site still declares {live!r} after {window} s; this run "
        f"deployed {expected!r}. {FIX} {WHY}"
    )


def main():
    if len(sys.argv) < 3:
        fail("usage: verify_live_site.py <site-url> <expected-versions-json> "
             "[<file>...]")
    try:
        expected = json.loads(sys.argv[2])
    except ValueError as error:
        fail(f"expected versions are not valid JSON: {error}")
    if not isinstance(expected, list):
        fail("expected versions must be a JSON array")
    verify(sys.argv[1], expected, sys.argv[3:])


if __name__ == "__main__":
    main()
