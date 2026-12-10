#!/usr/bin/env python3
"""Check that a Pages deployment actually replaced the live site.

`actions/deploy-pages` names a Pages deployment after `GITHUB_SHA`. Deploying a
second artifact under a commit that was already deployed reports success but
leaves the earlier artifact live. That happened to v4.0.0. The tag pointed at
the commit main had deployed three days before, so the release run went green
while /v/4.0.0/ stayed a 404. This check turns that into a failure.

It compares the live versions.json with the one this run assembled. Each run
writes a different query string, so a CDN entry cached under an earlier one
cannot answer it. GitHub's edge can still be slow to pick up a new deployment,
so the check retries before it fails.

Usage: verify_live_site.py <site-url> <expected-versions-json>
"""

import http.client
import json
import sys
import time
import urllib.error
import urllib.request
import uuid

ATTEMPTS = 10
DELAY_SECONDS = 30

SAME_SHA_HINT = (
    "If this run deployed a commit that had already been deployed (a release "
    "tag on main's head, or a re-dispatch with no new commit), Pages kept the "
    "earlier artifact. The next commit to main republishes the whole store. "
    "See docs/learnings/pages-deploys-are-keyed-by-commit.md."
)


def fail(message):
    print(f"::error::{message}", file=sys.stderr)
    sys.exit(1)


def fetch(url):
    request = urllib.request.Request(url, headers={"Cache-Control": "no-cache"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return response.read().decode("utf-8")


def live_versions(site_url, fetcher):
    """What the live site declares, or None when it cannot be read yet."""
    url = f"{site_url.rstrip('/')}/versions.json?verify={uuid.uuid4().hex}"
    try:
        return json.loads(fetcher(url))
    # HTTPException covers a truncated body (IncompleteRead), which is neither
    # an OSError nor a URLError.
    except (urllib.error.URLError, http.client.HTTPException, OSError,
            ValueError) as error:
        print(f"could not read {url}: {error}")
        return None


def verify(site_url, expected, fetcher=fetch, sleep=time.sleep,
           attempts=ATTEMPTS, delay=DELAY_SECONDS):
    live = None
    for attempt in range(1, attempts + 1):
        live = live_versions(site_url, fetcher)
        if live == expected:
            print(f"live site declares {len(expected)} version(s), as deployed")
            return
        print(f"attempt {attempt}/{attempts}: live site declares {live!r}, "
              f"expected {expected!r}")
        if attempt < attempts:
            sleep(delay)
    fail(
        f"the live site still declares {live!r} after {attempts} attempts; "
        f"this run deployed {expected!r}. {SAME_SHA_HINT}"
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
