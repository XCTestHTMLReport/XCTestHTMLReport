# Reports from GitHub Actions

[`example.yml`](../.github/workflows/example.yml) runs the tests, makes a report
and uploads it, also when tests fail. This repository runs that same file.

## Use it in your project

1. Copy the file to `.github/workflows/` in your repository.
2. Change the lines marked `CHANGE`: when it runs, your project, scheme and
   simulator, and the two time limits.

It downloads the 4.0.1 release binary and checks its signature. It does not use
Homebrew, which [may still install 3.0.0](../README.md#installation). For a newer
version, change `VERSION`.

## When the job fails

- Failed tests fail the job in the step that runs them. The report is still made
  and uploaded, because the steps after it have `if: ${{ !cancelled() }}`.
- Tests that take longer than `LIMIT_MINUTES` are stopped, which also fails the
  job. The report then shows the tests that ran until then. Keep the job's
  `timeout-minutes` higher: a job that reaches it is cancelled, without a report.
- `xchtmlreport` does not fail because of failed tests. It exits 3 when it
  notices that a part of the result could not be read, and 1 when it could not
  write the report. It does not notice everything, so 0 is no guarantee that the
  report is complete. [What each version notices](options.md#exit-codes)
- `--lenient` turns that 3 into 0, so an incomplete report no longer fails the job.

## Open the report

Open a run and click `index.html` under **Artifacts**. It opens in the browser,
with nothing to unzip, because the file is made with `-i` and uploaded with
`archive: false`.

**Who can open it:** in a public repository, anyone who is signed in to GitHub.
Without signing in, people see the run but not the report. In a private
repository, only people who can read the repository.

**For how long:** 90 days, unless your repository settings or `retention-days` say
otherwise. In a public repository 90 days is also the most you can set.

To share a report, send the link to the run. The address in the browser after you
open the report stops working after a short time. The report holds the screenshots,
recordings and logs of your tests, so check that they may be seen by everyone who
can open it.

## See it run

[Runs in this repository](https://github.com/XCTestHTMLReport/XCTestHTMLReport/actions/workflows/example.yml):
open the newest one that finished. It runs a few sample tests once a month, so there
is always a report that has not expired. Not signed in? The
[live report](https://xctesthtmlreport.github.io/XCTestHTMLReport/report/) is open to
everyone, but is made by the newest code on `main`, not by this workflow.
