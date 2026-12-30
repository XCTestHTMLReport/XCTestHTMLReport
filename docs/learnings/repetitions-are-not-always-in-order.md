# A test's repetitions are not always in run order

"The last iteration is the last attempt" holds for a test repeated within one
run. Two real bundles break it (Xcode 27.1, #571):

- **Merged bundles, modern format.** `xcresulttool merge` folds separate runs
  into `Repetition` nodes of one test. An unrepeated run's node has the
  `nodeIdentifier` 0, so two such runs give 0 and 0, and merging one with a
  repeated run gives 0, 1, 2 or 1, 0, 2. Two repeated runs give 1, 1, 2, 2. The
  order is not run order. The legacy format keeps the runs apart.
- **Repeated parameterized tests, legacy format.** Every argument's attempts
  are entries of one test, mixed together. The `args=` hash in
  `identifierURL` says which argument an entry belongs to. The modern format
  nests the repetitions under each `Arguments` node.

**Do not fall back on the `Test Case` node's `result`.** In merged bundles it
was wrong for 63 of 546 tests, checked against how each run had ended. It can
say passed when one run failed outright (attempt 1 passed, attempt 0 failed) and
failed when every run ended in a pass (1 failed, 0 passed, 2 passed). It also
changes with the merge order. The results of a test with arguments, and of its
`Arguments` nodes, are no better, also without a merge (#685): Xcode 27.1 calls
them failed although a retry rescued the argument, and 27.3 passed although it
failed for good in one of the merged runs, or an equal argument passed. Only the
result of a run is reliable.

**Read the URL of a run by the names of its parts, never up to its end.** Xcode
27.3 added the number of the attempt, so `?args=<hash>&disc=1` became
`?args=<hash>&disc=1&i=2`, and `?i=2` for a test without arguments. Taken whole,
each attempt looked like another argument: a rescued test failed, and failures
got wrong lines (#684). With several test plan configurations it also puts the
name of the configuration first: `?config=A&args=<hash>&i=1`. `TestArgumentURL`
reads the URL for both readers.

**The attempts say which kind of run they are from** (#592), and that decides
what a failure means:

| Run | Modern: name of the `Repetition` node | Legacy: `repetitionMode` |
| --- | --- | --- |
| `-retry-tests-on-failure` | `First Run`, `Retry 1`, `Retry 2` | `RunRetryOnFailure` |
| `-test-iterations` | `Repetition 1`, `Repetition 2` | `FixedIterations` |
| `-run-tests-until-failure` | `Repetition 1`, `Repetition 2` | `RunUntilFailure` |
| unrepeated, in a merged bundle | `Repetition 1` or a later number, with the `nodeIdentifier` 0 | runs kept apart |
| ran once in a retry run that repeated others, in a merged bundle | `First Run` | runs kept apart |

A test that ran once in its bundle has no `Repetition` node, whatever the
option, and needs none: its one result decides. The names survive a merge.
Nothing else in the modern format tells the runs apart, so if Xcode renames
them a rescued test counts as failed, but no failure is hidden.

- **A failure outside a retry run always stands**, whatever came after it.
- **A retry run stops at its first pass, with two exceptions**, and a third in
  Xcode 26 (see below). Xcode 27.1 also retries a Swift Testing test that passed
  but recorded a warning (`Issue.record(_:severity:)`), and only that test; 27.3
  runs it once, and an XCTest warning is not retried. And
  `-test-repetition-relaunch-enabled YES` runs every test again until none fails,
  those that passed too, with and without arguments, in XCTest and Swift Testing.
  So a pass is not one run that ended well: `P P P` of one run hid the `F F` of
  another in a merged bundle, and the test was called mixed.
- **With a repeated pass in a merged bundle, a failure counts unless the numbers
  leave no run that can have ended there.** Nothing says which attempts are of
  one run. If more attempts have a number than did not pass with the one before, a
  pass was repeated. A pass with a Swift Testing warning tells nothing about
  others: `P P P` of a test that only warns made the rescued tests of its target
  fail. Look at the other tests too: `F P P` with `F F` has the same attempts as
  `F P` with `F F P`, but in the first case others show `P P P`. Some rescued
  tests so count as failed, because nothing tells them apart.
- **Not every `Runtime Warning` node is a warning that Xcode retries.** The tests
  document has one under an attempt with a Swift Testing warning, named
  `Issue recorded` and its text. An XCTest warning and a fault that a system
  framework logs to `com.apple.runtime-issues` have one too, named by their text
  alone, and no Xcode retries those. So a repeated pass with one is a relaunch.
  Ignoring it hid the failed run if all tests of an app log the same issue.
  Several of any kind in one attempt are the single node
  `Multiple Runtime Warnings`, without their texts. That is taken for Swift
  Testing warnings, so several runtime issues in each repeated pass still hide a
  relaunch.
- **Xcode 26 repeats Swift Testing tests that passed also without a relaunch**
  (#701), and nothing in the tests document tells the two apart. So they made an
  XCTest count as failed that was rescued in both of two merged runs. Ignoring
  them hid real failures: `F P P` with `F F`, where the second run failed, has the
  attempts of `F P` with `F F P`, where both were rescued.
- **The action log can say that there was no relaunch, but only test by test**
  (#701). It has one section `Test target <name>` for each launch, and in it one
  `Run test case <name>` for each attempt of an XCTest. An interrupted run
  (`SIGINT`) often has no log, and `xcresulttool merge` drops it without a trace.
  The bundle need not have a system failure either. Counting launches is not
  enough: a third run that launched the target without the test fills the gap, and
  a real failure was shown as rescued, with exit code 0. So the log has to have
  each attempt of the test, with its number and result, and only from actions that
  launched the target once. Then repeated Swift Testing tests do not count against
  that XCTest. The `result` of a section is no help, it always says succeeded: the
  `summary` tells, and after a crash there is none.
- **Do not judge a Swift Testing test by the log.** It has a `Run test case` section
  for each of its attempts too, but the `summary` is a piece of the console output,
  often of another test. Read like that of an XCTest, each attempt is a failure.
- **The log can also have attempts that the tests document lacks**, and they fill
  the gap just as well. In a merge of runs of several test plans the document has
  only one plan (#609), but the log has all: the `subtitle` of a section
  `Testing <configuration>` is `Test plan <name>`. So the log is not used at all
  if tests are missing from the document or a section names another plan. Runs of
  another scheme or project with the same names of plan and target are no such
  case, as a merge lists their attempts under the same tests.
- **Without a test plan, the title of the action names the plan** (#709). The log then
  has `Test target <name>` directly under the action, without a section
  `Testing <configuration>`. The tests document has a plan all the same, named like the
  scheme, and the action is `Test <scheme>`. A scheme with a plan always has the
  section, so its title is no help: scheme `App` can run the plan `Other`. A merge
  goes by these names: it leaves out the runs of another scheme like those of another
  plan, but lists those of a scheme with the same name in another project, or of a plan
  with the name of the scheme. If it leaves some out, the attempts have a configuration
  in the document, `Test Scheme Action`, which such a log does not name.
- **Known limit: with Xcode 26, a Swift Testing test that was rescued in both of two
  merged runs can count as failed.** They still count for each other, as such a test
  can really be repeated after a pass without a relaunch: `F P P` with `F F` occurs.
  An XCTest still can too, if the log is missing or does not fit, or
  - if runs of several test plans were merged, or of a scheme without a test plan and
    another with one;
  - if the runs used an `.xctestrun` file without the metadata of a scheme: the document
    then calls the plan `Test Plan`, but the action is `Test Transient Testing`;
  - if one Mac was tested as arm64 and x86_64, which the log does not tell apart.
- **A relaunch repeats the tests of one target in one configuration on one
  device**, not those of the bundle. Another target says nothing, and must not
  change: `ParsedTestCase.relaunchedConfigurations(in:)` is asked for each.
- **Two configurations with the same name in one plan can look like a relaunch.**
  `xcresulttool` puts them into one node and leaves out an attempt, so a pass
  seems repeated: a test that passed in one, and failed and was rescued in the
  other, reads `P P`. In a merge of two plain retry runs, without relaunch,
  another test that was rescued in each run can then count as failed on the modern
  reader. The ID of the configuration does not help, as the node has only one. It
  is left as it is.
- **Without a visibly repeated pass, read the merge as if there was no relaunch.**
  Being strict whenever one was possible made rescued tests fail in small
  ordinary merges, such as a full run and a rerun of two flaky tests. The price is
  a failure that stays hidden if no test shows the relaunch: `F F P` with `P` and
  `F P P` with `F F` are all tests of the target. The legacy reader, which lists
  the merged runs apart, shows it.
- **A retried warning counts against its own test only**, or its own argument. If
  more attempts follow than failed before, and one of those before passed with a
  Swift Testing warning, that pass was repeated: `P P P` with a warning and `F F`
  of another run is a failure. A test that warned and was rescued can then count
  as failed too. If the numbers do not show it, the failure stays hidden: `F P P` and `F F`, with
  a warning in the first pass, are also `F P` and `F F P`, which 27.3 writes for
  two rescued runs. It takes runs with different limits, or a crash.
- **A first failure is always retried, a first crash is not** (without
  relaunch). In 1375 bundles 439 of 31441 first failures had no second attempt,
  and all were crashes or early exits. Their messages name no source line. A
  crash of Swift Testing can also take earlier attempts from the bundle, which
  then has a single `First Run` with the crash.
- **One merged case stays open.** Before Xcode 27.3, Swift Testing retried a
  known issue too (27.3 runs such a test once). A retry run whose first attempt
  met one, and in which no later attempt passed, did not fail. Merged with a
  rescued run, it lists the same attempts as a pair in which one run failed, so
  the test counts as failed. The later attempts can be known issues again or a
  skip.
- **Only a pass makes up for a failure.** Xcode calls a test failed that
  failed and was then skipped, or then failed as expected.

**In a retry run, `xcodebuild` and the bundle can disagree.** `xcodebuild`
exits 0 for that failed-then-skipped test, and for a parameterized test whose
failing argument passed on retry, while the bundle calls both failed. For the
parameterized test both readers go by the attempts, and call it mixed (#589).

**An attempt whose summary cannot be read** (legacy, #594) has lost both its
number and the kind of run: its entry in the test list states neither. The
reader takes them from the test's other attempts when their numbers leave
exactly the gaps it needs. Otherwise the failure counts.

`ParsedTestCase.standingFailures` holds the rule, and `ParsedTestCase.status`
is what every report takes a test's outcome from. A test for this must build
its input the way the format writes it: iterations put in order by hand pass
either way.

**The two modern documents do not list the runs of an argument alike** (#599,
Xcode 27.1). `activities` has them as they ended. `tests` sorts them by the
number in `nodeIdentifier`, and runs with the same number stay as they were:

| Repetitions of one `Arguments` node | Same order in both |
| --- | --- |
| one argument, numbers 1, 2, 3 | yes |
| all numbers 0: not repeated, also in a merged bundle | yes |
| arguments with the same description, repeated | only if they ran in parallel, and then roughly |
| the same in a `.serialized` suite, equal values | after sorting by the `&disc=` of the URL |
| the same in a `.serialized` suite, different values | no, and the reader does not sort them |
| repeated runs in a merged bundle | no, see below |

**In a merged bundle the names tell most of the order** (#630, #649). `tests` sorts the
runs of `activities` by name, and by number within `Repetition`. Checked with 28
merged bundles, some of two devices, for tests without arguments:

- Runs with the same name and number stay in the order of the activities. So of
  two repeated test runs, the first `Retry 1` is the earlier one in there.
- An unrepeated run has its position in the activities as its name:
  `Repetition 4` with the `nodeIdentifier` 0 is the fourth run. With several
  devices, only the runs of the same device count.
- The runs of one test run are in the order of their numbers, but those of
  another can stand between them, often in serialized suites.
- The manifest of `export attachments` has the `repetitionNumber` of each
  attachment. It is absent for an unrepeated run.

All of this holds for each `Arguments` node too, checked with 1536 of them in 24
merged bundles:

- The position of an unrepeated run counts only the runs of that node, and only
  those of the same configuration of the test plan.
- Runs with the same name stay in order even if they are of different arguments
  with one description. So only the runs of one argument in one test run are in
  the order of their numbers, and the URL (`?args=` and `&disc=`) tells whose a
  repetition is. The activities do not say it.
- The same rules, with the numbers of the attachments, also order arguments with
  one description that were repeated in parallel in a single test run.

What stays open is how two repeated test runs are mixed. The texts tell it, or
the attachments. Even if they do not tell all of it, they can rule out some
attempts for a run. Exchange only the runs that are in an attempt they cannot be
(#650): those are wrong already, so no test gets more wrong lines. Using a whole
order that fits is no better. It also moves runs that were right by chance, and
gave 10 tests of real merged bundles one more wrong line each.

**Do not go by the time:** the rows of a run can span more than its
`durationInSeconds`, and merged test runs can have run at the same time.

**Arguments with different values can share a description** (`Codable` ones with
the same `testDescription`). They have no `&disc=`, only another `?args=` hash.
Grouping by those two, in order of first appearance, gives the right order in a
serialized suite, but nothing says that a suite was serialized. A parallel
test with two arguments often lists them in the same order in every round by
chance, and sorting it then swaps lines that were right.

**Where the order is open, only what happened in a run tells it apart.** Exactly
one warning is a `Runtime Warning` node with its text, beside the messages. Two
or more are a single node named `Multiple Runtime Warnings`, without any of
their texts. The row of a warning in the activities looks like a known issue's.
Two things follow for matching a run to its result:

- The node for several warnings fits every run with two spare rows. Results that
  name their one warning, or have none, must be tried first.
- The row of a known issue without a reason is `Expected failure`, not its text.
  A row that does have the text is a warning's. From Xcode 27.1 on, the message
  of such a known issue opens with a location and one with a reason does not.

**When asking whether results and runs belong together, look for a complete
assignment, not for the first that fits.** A result can fit several runs, so an
early run can take the one a later run needs. Two devices with the same ID were
swapped without a fault that way: each one's own results were refused, and the
other's then looked certain.

**The row of a warning can go unseen** (#702). That of an XCTest warning without a
location and call stack looks like a step. A seen row with its text, in another
attempt, does not prove that it had one. Taken as proof, it refused a device its own
result, only the other's was left, and that looked certain: a silent swap, with
real bundles. So devices count as told apart only if
no other assignment is possible when any warning may lack its row. A row that is
there still has to be of something in the result, which is what tells them apart.

**The rows of one device prove nothing about another's** (#697). If only one of two
devices with the same ID had several warnings, its result fits both. It is tempting
to say that the other one's runs would have rows for them. But the reader does not
see every row: that of an XCTest warning without a location and call stack looks
like a step. Then the device's own result is ruled out, only the wrong one is
left, and it looks certain. This gave two devices of a real bundle each other's
failure without a fault. To expect a row for every warning instead mends that case,
but not every one: `testRowsOfAnotherDeviceProveNothing` has a document it gets wrong.

**A location need not look like `File.swift:12: `** (#699). An XCTest issue that
no source line recorded has `<compiler-generated>:0: `, and a file can have no
extension. Take off what `sourceLocation` says where there is one. Xcode 26 has
only the text, so there a file without an extension is still not recognized.

To make two devices with one ID, run the tests with `arch=arm64` and
`arch=x86_64` and merge. **`#if arch(arm64)` does not tell the two runs apart**:
with a macOS package both ran the arm64 code. Pass a `TEST_RUNNER_` variable.
