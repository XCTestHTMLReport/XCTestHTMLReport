#!/usr/bin/env python3
"""Assemble the published Pages site and refuse to publish a damaged one.

The site is a start page at the root, main's render in report/, and one immutable
directory per released version. The caller renders to the root, as the pages.yml
of an older tag does; this script moves the report and puts the start page in
its place. `actions/deploy-pages` replaces the whole site on every deployment, so
a run that assembles an incomplete tree would silently delete published versions
and still finish green. Every check here exists to turn that into a failure.

The start page shows the clip and pictures that visual/record-demo.mjs makes. A
site that lacks any of them gets a start page without. With --with-clip it is
refused instead. That is a flag because pages.yml still publishes if recording
fails, and because a release runs the pages.yml of its tag with this script from
main: a call without it must keep working.

Usage: assemble_site.py <site-dir> [--with-clip]
"""

import html
import json
import os
import re
import shutil
import sys

# 1 GB is the documented Pages site limit. Failing at 800 MB turns the ceiling
# into a CI failure with headroom instead of a rejected deployment.
MAX_BYTES = 800 * 1024 * 1024

# pages-release.yml strips the v from its stable-only tag (v4.0.0 -> 4.0.0) and
# only ever writes MAJOR.MINOR.PATCH, so anything else means the manifest was
# written by something other than this design.
# Rejecting it here is what keeps a hostile or hand-edited versions.json from
# reaching the filesystem or the generated hrefs, and what makes the listing's
# integer sort total rather than a crash.
VERSION = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+")


# What visual/record-demo.mjs writes, in <site-dir>/media.
MEDIA = ("demo.mp4", "demo.gif", "report-light.png", "report-dark.png",
         "report-phone.png")

START_PAGE = os.path.join(os.path.dirname(os.path.abspath(__file__)), os.pardir,
                          "site", "index.html")
CLIP_PART = re.compile(r"<!-- clip -->\n.*?<!-- /clip -->\n", re.DOTALL)


def fail(message):
    print(f"::error::{message}", file=sys.stderr)
    sys.exit(1)


def directory_size(path):
    total = 0
    for root, _, files in os.walk(path):
        for name in files:
            total += os.path.getsize(os.path.join(root, name))
    return total


def render_start_page(has_clip):
    with open(START_PAGE, encoding="utf-8") as handle:
        page = handle.read()
    return page if has_clip else CLIP_PART.sub("", page)


def render_listing(versions):
    """A minimal static index. Deliberately depends on nothing in the report
    templates, so template changes never churn it."""
    # versions.json stays in publication order — the manifest records what
    # happened. The page sorts by version instead, because a maintenance release
    # on an older line is published last and would otherwise sit at the top,
    # where a reader reads it as "the latest version".
    ordered = sorted(
        versions, key=lambda v: tuple(int(p) for p in v.split(".")), reverse=True
    )
    items = "\n".join(
        f'      <li><a href="./{html.escape(v)}/">{html.escape(v)}</a></li>'
        for v in ordered
    )
    return f"""<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>XCTestHTMLReport — published versions</title>
  <style>
    body {{ font-family: system-ui, -apple-system, sans-serif; margin: 3rem auto;
           max-width: 40rem; padding: 0 1rem; line-height: 1.6; }}
    li {{ margin: 0.25rem 0; }}
  </style>
</head>
<body>
  <h1>Published versions</h1>
  <p>Each link is the demo report as rendered by that release.
     <a href="../report/">The newest one</a> is made from the current
     <code>main</code>.</p>
  <ul>
{items}
  </ul>
</body>
</html>
"""


def main():
    args = sys.argv[1:]
    with_clip = "--with-clip" in args
    if with_clip:
        args.remove("--with-clip")
    if len(args) != 1:
        fail("usage: assemble_site.py <site-dir> [--with-clip]")
    site = args[0]

    # actions/checkout leaves a full repository behind, and
    # upload-pages-artifact packages whatever it is handed — without this the
    # store's git history is published as browsable files.
    shutil.rmtree(os.path.join(site, ".git"), ignore_errors=True)

    manifest = os.path.join(site, "versions.json")
    if not os.path.isfile(manifest):
        fail(f"missing {manifest} — the pages-site store was not checked out")

    root = os.path.join(site, "index.html")
    if not os.path.isfile(root):
        fail(f"missing {root} — main's render did not land")

    media = os.path.join(site, "media")
    paths = [os.path.join(media, name) for name in MEDIA]
    lost = [p for p in paths if not os.path.isfile(p) or not os.path.getsize(p)]
    if lost and with_clip:
        fail(f"missing or empty: {', '.join(lost)} — the recording did not land")
    # The recording comes from a job that runs npm packages, so nothing else
    # from there may reach the site.
    if with_clip:
        extra = sorted(set(os.listdir(media)) - set(MEDIA))
        if extra:
            fail(f"unexpected in {media}: {', '.join(extra)}")

    with open(manifest, encoding="utf-8") as handle:
        try:
            versions = json.load(handle)
        except json.JSONDecodeError as error:
            fail(f"{manifest} is not valid JSON: {error}")

    if not isinstance(versions, list) or any(not isinstance(v, str) for v in versions):
        fail(f"{manifest} must be a flat array of version strings")

    malformed = [v for v in versions if not VERSION.fullmatch(v)]
    if malformed:
        fail(
            f"{manifest} declares {len(malformed)} entr(ies) that are not "
            f"MAJOR.MINOR.PATCH: {', '.join(malformed)}"
        )

    # publish-version dedupes before it writes, so a repeat means the manifest
    # did not come from it. The listing would render the version twice.
    duplicates = sorted({v for v in versions if versions.count(v) > 1})
    if duplicates:
        fail(f"{manifest} lists {', '.join(duplicates)} more than once")

    # Truncation guard. Every declared version must exist on disk. A version
    # that vanished between the store and the artifact would otherwise deploy
    # as a green run that quietly dropped it.
    missing = [v for v in versions if not os.path.isfile(
        os.path.join(site, "v", v, "index.html"))]
    if missing:
        fail(
            f"versions.json declares {len(missing)} version(s) with no render: "
            f"{', '.join(missing)}"
        )

    # The reverse direction matters too: a directory nobody declared means the
    # manifest and the tree disagree, and the listing would omit a live page.
    version_dir = os.path.join(site, "v")
    on_disk = sorted(
        name for name in os.listdir(version_dir)
        if os.path.isdir(os.path.join(version_dir, name))
    ) if os.path.isdir(version_dir) else []
    undeclared = [name for name in on_disk if name not in versions]
    if undeclared:
        fail(
            f"{len(undeclared)} version director(ies) not in versions.json: "
            f"{', '.join(undeclared)}"
        )

    # pages.yml assembles a second time once the clip is recorded. The report
    # has moved by then, and the root holds the start page.
    report = os.path.join(site, "report", "index.html")
    try:
        if not os.path.isfile(report):
            os.makedirs(os.path.dirname(report), exist_ok=True)
            shutil.move(root, report)
        with open(root, "w", encoding="utf-8") as handle:
            handle.write(render_start_page(has_clip=not lost))
    except OSError as error:
        fail(f"could not write the start page: {error}")

    # Routed through fail() like every other failure here: a raw traceback in
    # the log would be the one place an operator gets no ::error:: annotation.
    listing = os.path.join(version_dir, "index.html")
    try:
        os.makedirs(version_dir, exist_ok=True)
        with open(listing, "w", encoding="utf-8") as handle:
            handle.write(render_listing(versions))
    except OSError as error:
        fail(f"could not write {listing}: {error}")

    size = directory_size(site)
    if size > MAX_BYTES:
        fail(
            f"assembled site is {size / 1024 / 1024:.0f} MB, over the "
            f"{MAX_BYTES / 1024 / 1024:.0f} MB ceiling"
        )

    print(f"assembled {site}: {len(versions)} version(s), "
          f"{'no clip' if lost else 'with clip'}, {size / 1024 / 1024:.1f} MB")


if __name__ == "__main__":
    main()
