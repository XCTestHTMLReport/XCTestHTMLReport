# A test's repetitions are not always in run order

"The last iteration is the last attempt" holds for a test repeated within one
run. Two real bundles break it (Xcode 27.1, #571):

- **Merged bundles, modern format.** `xcresulttool merge` folds separate runs
  into `Repetition` nodes of one test. An unrepeated run's node has the
  `nodeIdentifier` 0, so two such runs give 0 and 0, and merging one with a
  repeated run gives 0, 1, 2 or 1, 0, 2. Two repeated runs give 1, 1, 2, 2. The
  order is not run order. The legacy format keeps the runs apart.
- **Repeated parameterized tests, legacy format.** Every argument's attempts
  are entries of one test, mixed together. The `?args=` hash in
  `identifierURL` says which argument an entry belongs to. The modern format
  nests the repetitions under each `Arguments` node.

**Do not fall back on the `Test Case` node's `result`.** In merged bundles it
was wrong for 63 of 546 tests, checked against how each run had ended. It can
say passed when one run failed outright (attempt 1 passed, attempt 0 failed) and
failed when every run ended in a pass (1 failed, 0 passed, 2 passed). It also
changes with the merge order.

What the numbers do say: a failure at attempt k was followed by another when at
least as many attempts have the number k + 1 as k. That holds from k = 1; an
attempt numbered 0 is a whole run, with nothing after it.
`-retry-tests-on-failure` also names its later attempts "Retry 1", "Retry 2",
which only ever follow a failure, so as many retries at k + 1 as failures at k settles it too. That relies on the
word "Retry" in the node's name, which the format says nowhere else. If Xcode
renames it, the numbers still decide, and a failure that may stand is counted,
not hidden.

`TestCase.decidingFailures` handles all of this for JUnit. A test for this must build
its input the way the format writes it: iterations put in order by hand pass
either way.
