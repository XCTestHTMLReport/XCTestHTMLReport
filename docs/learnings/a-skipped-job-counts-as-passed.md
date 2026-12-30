# A skipped job counts as passed, if it reports its name

A required check that is `skipped` lets a pull request merge. That is how one
that changes only documentation gets by without a Mac (#703), and it goes wrong
in three ways.

**Too little runs.** A job is also skipped when a job it `needs` failed, however
far back in the chain. If the job that decides what to run fails, the required
jobs behind it are skipped and the pull request looks tested. So a required job
names the one case in which it may be skipped:

```yaml
if: ${{ !cancelled() && needs.changes.outputs.needed != 'false' }}
```

**The result outlives the question.** Changing the base of a pull request starts
no run: the workflows start on `opened`, `synchronize` and `reopened`, and this is
`edited`. The checks belong to the head commit, so they still count. One that was
only documentation next to a feature branch would bring that branch's code into
`main` untested. So `scripts/mac_jobs_needed.py` answers "not needed" only if the
base is `main`.

**The check never reports.** A skipped matrix job reports once, under its name
before the matrix is filled in: `test (${{ matrix.result_reader }})`. Nothing
reports `test (auto)`, and the pull request waits for it forever. `test.yml` has
a second matrix job on Linux with the same names, which runs only when the real
one does not. Give that job no plain name: skipped, it would report the required
check as passed next to the real one.
