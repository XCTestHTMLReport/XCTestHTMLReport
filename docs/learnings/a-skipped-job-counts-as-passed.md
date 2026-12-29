# A skipped job counts as passed, if it reports its name

A required check that is `skipped` lets a pull request merge. That is how one
that changes only documentation gets by without a Mac (#703), and it goes wrong
in two directions.

**Too little runs.** A job is also skipped when a job it `needs` failed, however
far back in the chain. If the job that decides what to run fails, the required
jobs behind it are skipped and the pull request looks tested. So a required job
names the one case in which it may be skipped:

```yaml
if: ${{ !cancelled() && needs.changes.outputs.needed != 'false' }}
```

**The check never reports.** A skipped matrix job reports once, under its name
before the matrix is filled in: `test (${{ matrix.result_reader }})`. Nothing
reports `test (auto)`, and the pull request waits for it forever. `test.yml` has
a second matrix job on Linux with the same names, which runs only when the real
one does not. Give that job no plain name: skipped, it would report the required
check as passed next to the real one.
