# A test's repetitions are not always in run order

"The last iteration is the last attempt" holds for a test repeated within one
run. Two real bundles break it (Xcode 27.1, #571):

- **Merged bundles, modern format.** `xcresulttool merge` folds separate runs
  into `Repetition` nodes of one test. An unrepeated run's node has the
  `nodeIdentifier` 0, so two such runs give 0 and 0, and merging one with a
  repeated run gives 0, 1, 2 or 1, 0, 2. The order is not run order, and
  nothing in the document reliably says what is. Xcode calls the test failed if
  any run failed. The legacy format keeps the runs apart.
- **Repeated parameterized tests, legacy format.** Every argument's attempts
  are entries of one test, mixed together. The `?args=` hash in
  `identifierURL` says which argument an entry belongs to. The modern format
  nests the repetitions under each `Arguments` node.

`TestCase.decidingFailures` handles both for JUnit. A test for this must build
its input the way the format writes it: iterations put in order by hand pass
either way.
