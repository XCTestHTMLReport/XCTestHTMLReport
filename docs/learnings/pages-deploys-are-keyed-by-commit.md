# Pages deployments are keyed by commit

`actions/deploy-pages` names each Pages deployment after `GITHUB_SHA`. If an
artifact is deployed under a commit that was already deployed, Pages reports
success and keeps serving the earlier artifact. The job is green, the
`github-pages` environment shows the new deployment as active, and the live
site has not changed.

v4.0.0 hit this. The tag pointed at `9c9c964`, which was main's head, and main
had deployed that commit on 2026-12-07 with an empty store. The release run
(48620255581) wrote `v/4.0.0/` into `pages-site` and assembled an artifact
that contained it (`assembled _site: 1 version(s), 21.3 MB`). Its deploy
reported `Created deployment for 9c9c964…, ID: 9c9c964…`, the same ID as the
December 7 deploy. The live `versions.json` still returned `[]`, with
`Last-Modified` at the December 7 deploy time, so `/v/4.0.0/` was a 404.

**A tag cut from main's head will always hit this.** So will
`gh workflow run "Demo Site" --ref main` when main has not moved. The render
is safe in the store, and the next commit to main gets a new SHA and deploys
it. Since this was found, `pages.yml`'s `verify` job reads the live
`versions.json` back after every deploy and fails the run if it does not match.
