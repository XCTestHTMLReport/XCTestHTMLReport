# The modern tests document has one node per test, whatever the configurations

With several test plan configurations, `get test-results tests` still has one
`Test Case` node per test, with a `Test Plan Configuration` node for each
configuration below it. Messages, repetitions and arguments are one level deeper
than usual, so code that looks right under the test finds none, without an error.
The legacy format lists the test once per configuration (Xcode 27.1, #611, #619,
#620).

Checked with 28 bundles, also merged ones and ones with several devices:

- **The test's `durationInSeconds` is an average**, and one without the runs that
  crashed. Add up the runs. A configuration with repetitions or arguments states
  none itself.
- **The test's `result` is a summary.** `Passed` can mean passed in one
  configuration and skipped, or failed as expected, in the others. In a merged
  bundle with retries it can hide a failure, as it does with one configuration.
- **A test has `Repetition` nodes only where it was repeated.** With
  `-retry-tests-on-failure` that is only in the configurations it failed in, and
  attempt numbers start at 1 in each.
- **The activities have exactly one `testRun` per run node**, also for skipped,
  disabled and crashed tests. Its `configurationId` is the node's
  `nodeIdentifier`. So fewer runs than nodes means steps are missing: say so.
- Two configurations can have the same name. Key by the id.

To compare the two readers, compare the sum over the configurations: runs,
durations, steps and attachments agree, but the number of tests does not.
