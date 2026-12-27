# macOS curl exits 0 on a 404 when --retry is set

The curl that comes with macOS (8.14.1, `/usr/bin/curl`) prints
`curl: (22) The requested URL returned error: 404` with `-f`, and exits 22. With
`--retry` added it prints the same line and exits **0**:

```bash
curl -fsS           -o x https://example.com/nope; echo $?   # 22
curl -fsS --retry 2 -o x https://example.com/nope; echo $?   # 0
```

So `curl -f --retry 2 … || fallback` never runs the fallback, and `set -e` does
not stop. The step that fetches the live clip in `pages.yml` was written that way
first; a trial against a missing file showed it.

Leave `--retry` out where the exit code matters on a Mac, or check that the file
is there. Try the failing case, not only the working one.
