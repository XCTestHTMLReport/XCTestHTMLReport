# GitHub keeps only one pending run per concurrency group

A workflow `concurrency:` group holds at most one running and one *pending*
run. When another run queues, the older pending one is cancelled, and that
happens even with `cancel-in-progress: false`: the setting protects the
running job, not the queue.

So a group shared by all pushes to `main` loses runs when merges land close
together, and a commit whose run was dropped never gets a verdict of its own.

- From #514 on, each push to `main` had a group of its own for that reason.
- Since #703, `ci.yml`, `test.yml`, `visual.yml` and `codecov.yml` share one on
  purpose. GitHub had too few Macs for a run per merge, and the newer merge
  contains the older one. If it fails, look at the merges before it too.
- `lint.yml` needs no Mac, so there each push still has its own group.

A run counts as started, not pending, as soon as one of its jobs is queued. So a
run that waits for a Mac is not replaced; only the one behind it is.

**On `main`, re-run only the newest commit.** A re-run is still a `push`, so in the
shared group the re-run of an old commit becomes the pending run and replaces the
one of the newest. The group therefore leaves out runs with a `github.run_attempt`
above 1. Nobody has seen that work yet: GitHub does not document whether a re-run
chooses its group again. If it does not, a re-run joins the shared group as before.

**A replaced run must not be the only one to test something.** That is why a
merge that changes only documentation still runs every job on `main`: it may
have replaced the run of a merge that changed code.
