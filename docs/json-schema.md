# The `--json` report schema

This document is the wire contract for the file `xchtmlreport --json` writes
(`report.json`). It is versioned by the top-level `schemaVersion` field and
changes only by the policy at the end of this document. The Swift types that
produce it (`JsonReport.swift`) implement this contract; the internal
`ParsedResult` model is **not** the contract, and renaming a Swift property
must never change this output — that is why the encoder names every key
explicitly instead of synthesizing them from the model.

Introduced in 4.0. Before 4.0, `--json` dumped the legacy `xcresulttool`
object graph verbatim (every scalar wrapped in `{"_value": ...}`, keys named
by Apple's internal types). That graph is Apple's internal shape and
disappears with the legacy commands, so the output is now our own schema,
emitted identically by both result readers. See the 4.0 release notes for the
migration rationale.

If you read version 1.0.0 already, see [Changes since 1.0.0](#changes-since-100).

## Document shape

One invocation writes one JSON document, whatever the number of `.xcresult`
bundles passed. The document is a single object:

| Key | Type | Meaning |
| --- | --- | --- |
| `schemaVersion` | string | The version of this contract, semver. `"2.0.0"` as of this document. |
| `runs` | array of Run | Every run from every bundle, in bundle-argument order, then in the bundle's own action/device order. |

The document is pretty-printed with lexicographically sorted keys, so two
reports over the same bundle with the same reader are byte-comparable.

### The null rule — one rule, uniform

**Every key named in this document is present in every emission.** A value
the reader cannot supply is `null`, never omitted. Arrays are never `null`:
a collection with no elements is `[]`. There are no optional keys, so
consumers never need existence checks — only null checks, and only on the
fields whose type below says "or null".

### Run

| Key | Type | Meaning |
| --- | --- | --- |
| `destination` | Destination | The device the run executed on. |
| `testables` | array of Testable | One entry per test target, in document order. A target in which no test ran can be listed with empty `groups` by the legacy reader; the modern reader leaves it out. |

### Destination

| Key | Type | Meaning |
| --- | --- | --- |
| `displayName` | string | E.g. `"iPhone 16 Pro"`. Followed by the architecture, as in `"My Mac (arm64)"`, only if the document has tests from devices with the same name and OS version but different architectures. `"Mac Catalyst"` is added in the same way, as in `"My Mac (Mac Catalyst)"`, only if the document also has tests that ran as macOS on the same Mac, and it is certain which they were of all runs on it, or of all with that architecture. In 4.1.0, only if those ran with the same architecture. With both additions it is `"My Mac (arm64e, Mac Catalyst)"`. Without it, the tests may have run as either. |
| `deviceIdentifier` | string | The device UDID. |
| `modelName` | string | E.g. `"iPhone 16 Pro"`. |
| `operatingSystemVersion` | string | E.g. `"26.2"`. |

### Testable

| Key | Type | Meaning |
| --- | --- | --- |
| `targetName` | string | The test target, e.g. `"SampleAppUnitTests"`. |
| `groups` | array of Node | The target's top-level nodes, in document order. |

### Node — group or test case

The test tree is recursive: a group's `children` holds further groups and
test cases, discriminated by `kind`. Consumers must switch on `kind`, not on
the presence of other keys.

`kind: "group"` — a suite, plan, or (legacy only) wrapper level:

| Key | Type | Meaning |
| --- | --- | --- |
| `kind` | string | `"group"`. |
| `name` | string | Display name, e.g. `"FirstSuite"`. |
| `identifier` | string | The backend's identifier for the group. |
| `duration` | number | Seconds. Modern: the sum of the durations of the tests in it. Legacy: the value Xcode stored for the group, which is usually that sum but not always. See class 3 below. |
| `children` | array of Node | Sub-groups and test cases, in document order. |

`kind: "testCase"` — a test method:

| Key | Type | Meaning |
| --- | --- | --- |
| `kind` | string | `"testCase"`. |
| `name` | string | The function-form name, e.g. `"testTwo()"`. |
| `identifier` | string | Suite-qualified, e.g. `"FirstSuite/testTwo()"`. Stable across backends; use this as the diff key. |
| `status` | string | The test's outcome, the same as in the HTML and JUnit reports. See "A test's status and its attempts". Since 2.0.0. |
| `arguments` | array of string | Swift Testing `@Test(arguments:)` values, one per argument set, in document order. With several test plan configurations, one that all of them have is listed once. `[]` for non-parameterized tests and always `[]` on the legacy reader (see class 2 below). |
| `iterations` | array of Iteration | One per repetition; a non-repeated test has exactly one. See "Ordering guarantees" for their order. |

### Iteration

| Key | Type | Meaning |
| --- | --- | --- |
| `iterationNumber` | integer or null | Repetition number, from 1. `null` when the backend reports no repetition information (every non-repeated test). In a merged bundle the modern reader can give `0`. Not unique: see "A test's status and its attempts". |
| `status` | string | See "Status encoding". |
| `duration` | number | Seconds. |
| `expectedFailureReasons` | array of string | Why the attempt was expected to fail: the reasons given to `XCTExpectFailure` or `withKnownIssue`, for the issues that occurred. See "Expected failures". Since 2.0.0. |
| `activities` | array of Activity | The iteration's timeline, top level only here; nesting is inside each activity. See "Ordering guarantees". |

### Activity

| Key | Type | Meaning |
| --- | --- | --- |
| `title` | string | The row's text, e.g. `"Start Activity"` or the failure message. |
| `isFailure` | boolean | `true` when this row *is* an assertion failure, appended failure message, or skip notice — not when it merely contains one. A skip notice has `false` on the modern reader if the iteration holds several test plan configurations and is not `"skipped"` itself. |
| `start` | string or null | ISO-8601 UTC with milliseconds, e.g. `"2026-08-12T21:22:33.123Z"`. `null` for unpositioned annotation rows (appended failure messages, skip notices). |
| `attachments` | array of Attachment | In document order. |
| `subActivities` | array of Activity | Nested rows, in document order. |

### Attachment

| Key | Type | Meaning |
| --- | --- | --- |
| `name` | string or null | The user-supplied `XCTAttachment` name. `null` on the modern reader, which has no source for it (class 1 below). |
| `filename` | string or null | The content-addressed exported file name, `<payloadId>.<ext>` — identical across backends, unique per payload. `null` for an attachment with no payload. |
| `filenameExtension` | string or null | Lowercased, no leading dot, e.g. `"png"`. `null` when neither the filename nor the type carries one. |

## Status encoding

An iteration's `status` is one of exactly five strings — our neutral vocabulary, in neither
backend's spelling, never ordinals:

| Value | Meaning |
| --- | --- |
| `"passed"` | Legacy `Success`, modern `Passed`. |
| `"failed"` | Legacy `Failure`, modern `Failed`. |
| `"skipped"` | Both spell it `Skipped`. |
| `"expectedFailure"` | An `XCTExpectFailure` that failed as expected. |
| `"unknown"` | Anything the reader did not recognise. |

A test case's `status` is one of the same five or `"mixed"`.

### A test's status and its attempts

Read `testCase.status` for the outcome of a test. Do not work it out from
`iterations[].status`: a failure followed by a pass is a passing test if the
run used `-retry-tests-on-failure` and a failing one if it used
`-test-iterations`, and the iterations do not say which it was.

| `testCase.status` | Meaning |
| --- | --- |
| `"failed"` | An attempt failed, and no retry made up for it. A retry does so only by passing, in a run with `-retry-tests-on-failure`. |
| `"mixed"` | The attempts differ, but no failure stands: a retry passed after a failure, or none failed and they are a mix of passed, skipped and failed as expected. JUnit does not count such a test as a failure. |
| any other value | Every attempt has this status. |

A test that ran once has the status of its one iteration.

**Merged bundles.** The modern reader lists the attempts of all merged runs
under one test case, and its `status` is `"failed"` if the test failed in any
of those runs. The exception, described below, is a merge with a run that went on
after a pass. A pass in one run does not make up for a failure in another. The
legacy reader keeps the runs apart, so each has a test case of its own with its
own `status`.

Each run numbers its attempts itself, so on the modern reader an `iterationNumber`
can occur more than once. For a test without arguments, an attempt from a run that
did not repeat it has the number `0` if the test has other attempts in the same test
plan configuration, and else `null`. So one that ran once in each of two runs has `0`
and `0`. For a test with arguments that number is `1`, or `null` as described under
"Tests with arguments" below.

In one rare case the modern reader says `"failed"` although a retry made up for
the only failure. It takes a Swift Testing test in two merged runs with
`-retry-tests-on-failure`: one run failed and then passed, and the other met a
known issue on its first attempt and did not pass on any retry. Only Xcode
versions before 27.3 retry a known issue. A pair in which one run really failed
can list the same attempts, so the failure is counted rather than hidden.

The same goes on modern for merged runs of which one used
`-test-repetition-relaunch-enabled YES`. It runs the tests that passed again as
well, until none fails. Passed, passed, passed in one run and failed, failed in
another then list the same attempts as two runs in which a retry made up for the
failure, so the test is `"failed"`. This applies if the attempts of some test show
that it was run again after a pass without a Swift Testing warning, and only to
the tests of the same target, configuration and device, which is what a relaunch
repeats.

If no test shows it, the runs are read as without relaunch, and a failed run can
stay hidden: failed, passed, passed and failed, failed then count as failed,
passed and failed, failed, passed, which is `"mixed"`. That takes a small merged
bundle, because a test that passed each time nearly always shows it.

A pass with a Swift Testing warning shows nothing about other tests, because Xcode
27.1 retries a test that recorded one without relaunch too. An XCTest warning or a
runtime issue of the system is never retried, so a repeated pass with one does show
a relaunch. But several in one attempt cannot be told from Swift Testing warnings,
and can still hide it.

If the attempts of a test, or of one argument, show that a pass of its own with a
Swift Testing warning was repeated, a failure of that test or argument counts in
the same way. So one that warned and was rescued can be `"failed"` in a merge, and
a failed run can stay hidden if the attempts do not show it.

**Several test plan configurations.** The modern reader has one test case for
all configurations, and the legacy reader one for each. On modern:

- A test that was repeated in any configuration has an iteration for each
  attempt in each of them, so an `iterationNumber` can occur more than once.
  Where the test ran once in a configuration, it is `null`.
  Which configuration an attempt ran in is not in this document, only in the
  HTML report.
- A retry in one configuration does not make up for a failure in another.
- A test that was not repeated has one iteration. It holds the activities of
  every run, one configuration after the other. Its `status` is `"failed"` if a
  run failed, and else the one Xcode gives the test: `"passed"` if it passed in
  one configuration and was skipped in the others.

**Tests with arguments.** If any argument was repeated, each attempt of each
argument is an iteration, so an `iterationNumber` can occur more than once. An
argument that ran once has the number 1 if another was repeated in the same
configuration, and else `null`. A retry of one argument does not make up for a
failure of another.

If none was repeated, the test has one iteration for all of them. Its `status`
is `"failed"` if one failed or Xcode calls the test failed, else `"skipped"` if
one was skipped or cancelled. A known issue of some arguments leaves it
`"passed"`. On the modern reader, if that differs between test plan
configurations and nothing failed, it is the one Xcode gives the test.

The two readers differ in one case: a run with `-retry-tests-on-failure` or
another repetition option in which every argument of the test ran only once. The
modern format does not say that such an option was used, so the test has one
iteration there. The legacy reader has one for each argument, and `status` is
`"mixed"` if they differ without a failure.

If the modern reader cannot tell which attempt some run of a repeated argument
is, the test has one iteration, which is `"failed"` if any attempt failed.

## Expected failures

`expectedFailureReasons` has each reason once, in the order in which the issues
occurred. It is never `null`. It is `[]` if nothing was expected to fail, and also
if no reason was given, so go by `status` to find expected failures.

It need not be empty where `status` is something else. An attempt that also really
failed is `"failed"`, and a test with arguments can be `"passed"` although one
of them met a known issue.

A known issue is no failure and no step, so `activities` has no row for it. On the
modern reader there are exceptions, because the format does not always say what a
row or a message is:

- **With Xcode 26.6, in an attempt that also really failed**, the message of a
  known issue with a reason is a row with `isFailure` `true`, as well as a reason.
  If a warning has the same text, it is only that row and no reason.
- **A row that holds an attachment** stays if the attachment was exported or is
  missing, because nothing would show it otherwise.
- **A warning or step with the same text** as the issue's row, which is the reason or
  `Expected failure`, can make it unclear which row is which. Then all of them stay.
- **An issue recorded without a call stack** can look like a step. Then its row stays,
  and with Xcode 26.6 its reason can be missing.
- **Devices that cannot be told apart** in a merged bundle, for which the tool exits
  with 3, can have each other's rows and reasons.

`expectedFailureReasons` leaves out a text that may not be a reason, such as the
issue's own text where no reason was given. A real reason can be missing too, if a
warning in the same attempt has the same text or is called `Expected failure`. Its
row is then in `activities`.

## Units and formats

- **Durations** are seconds, as a JSON number. `0` where the format carries
  no value (never `null`, because "no duration" and "took no time" render
  identically everywhere this value is consumed), as with a Swift Testing
  test in some bundles.
- **Timestamps** are ISO-8601 in UTC with exactly millisecond precision and
  a trailing `Z`: `2026-08-12T21:22:33.123Z`. Both underlying formats stamp
  at millisecond granularity, so no precision is invented or lost.

## Where a failure row appears

A failure row is at the top level of `activities`, beside the step it fired in
rather than inside it. The HTML report draws the same failure within its step;
this output keeps the flat timeline so that existing consumers read what they
always have.

The exception is a bundle written before Xcode 14, whose format nests the
assertion in its step. The legacy reader passes that nesting through, so look
in `subActivities` too if you read such bundles.

## Ordering guarantees

Consumers may diff two reports line by line; every array order is
deterministic:

- `runs`: bundle argument order, then the bundle's own action/device order.
- `testables`, `groups`, `children`, `attachments`, `subActivities`,
  `arguments`: the backend's document order, which is stable for a given
  bundle and reader.
- `iterations`: ascending `iterationNumber`, with `null` as `0`, source order on
  ties. The exception is a test without arguments in a merged bundle, on the modern
  reader and with one test plan configuration: its iterations are in the order in
  which the bundle lists them, such as `1`, `0`.
- `expectedFailureReasons`: by the time of the first issue with that reason, and
  run by run where an iteration holds several runs.
- `activities`: run by run, and by `start` only within a run. See below.
- Object keys are lexicographically sorted.

**The order of `activities`.** The rows of one run of a test are in a total
order: ascending `start` with `null` last, activities before failure rows on
equal `start`, source order last. Both readers place failure rows through one
shared function, so the order within a run is the same on both.

Most iterations hold one run. Some hold several, and then the rows of one run
follow those of another. So `start` can go back, and a `null` can be in the
middle, where the next run begins:

- **A test with arguments**, none of them repeated, that has one iteration for
  all of them, on both readers. The runs are in the order in which the bundle lists them for the
  reader, which need not be the same on both and need not be the order of
  `arguments`.
- **A test in several test plan configurations** that has one iteration for all
  of them, on the modern reader. The configurations are in the order in which
  the bundle lists them, which need not be the order they ran in. Within each,
  the runs are in the order above.

If the modern reader cannot tell which result some runs belong to, it puts
their rows after those of the other runs of the configuration, or of the test
if there is only one, and orders them as if they were one run. A failure
message that it can assign to no run comes last there, with a `null` `start`.

## Identical across backends — and the three permitted exceptions

Both readers emit the same keys, nesting, enum vocabulary, and
`schemaVersion`: a group carries the same keys on both backends, a test case
carries the same keys on both backends, at whatever depth a node sits. (The
wrapper levels below mean legacy alone places group nodes at nested
positions — deeper documents, never different keys.) Value differences fall
into exactly three classes; anything outside them is a reader bug, not a
permitted variance.

**Class 1 — three declared format losses** (the allow-list the HTML
differential holds both backends to, plus `wrapperGroups`: the HTML report does
not draw those levels, and this document keeps them):

| Rule | Where it shows in this schema |
| --- | --- |
| `attachmentDisplayNames` | `attachment.name` is a string on legacy, `null` on modern. |
| `failureTitlePrefix` | Failure-row `title` is `<issueType> at <file>:<line>:<message>` on legacy, the pre-joined `<file>:<line>: <message>` on modern. A failure recorded without a file, such as a crash, has no location on either: `<issueType>: <message>` and `<message>`. |
| `wrapperGroups` | Legacy nests two extra group levels (`"All tests"` / `"Selected tests"`, then `"<target>.xctest"`) that modern omits. Same keys, more depth. |

**Class 2 — a model-level capability difference:** `testCase.arguments` is
populated on the modern reader for parameterized Swift Testing cases and
always `[]` on legacy, which has no counterpart in its format. This is not
an allow-list rule — nothing in the HTML renders it — and consumers
comparing backends must compare it separately rather than expecting
equality.

**Class 3 — independent measurement:** a `duration` agrees to within about a
millisecond per run of the test but is **not** byte-identical, because the two
formats report it from different documents. On both, a parameterized Swift
Testing test lasts as long as all its argument runs together. With several test plan
configurations, the one test case of the modern reader lasts as long as those of
legacy together.
These limits do not hold for some runs, such as one that crashed, which legacy
times much shorter or as 0, nor for one Mac tested as both arm64 and x86_64, where modern reports the average of
the two if their results are the same.

A group's `duration` differs by whatever its tests differ by, and can differ by
more, because only modern adds the tests up. Legacy passes on the value Xcode
stored for the group. That is usually the same sum, but it can be less, even `0`,
for example if a test crashed, ran into its time limit or was retried in a
relaunched process. It can also be more, for example for a Swift Testing suite
with other suites in it. If you need the sum on legacy, add up the `duration` of
the iterations yourself.

Treat every `duration` as a per-backend measurement, not a comparison key.

## What is deliberately not in the schema

- **Backend-internal handles.** The readers carry opaque references (log
  CAS ids, attachment payload uuids) that are meaningless outside the
  process and could never agree across backends. They are not emitted.
- **The `@Test` display name.** Only the modern format carries it; a field
  one backend can never fill does not enter the port, so it cannot enter
  this schema. `name` is the function-form name on both.
- **Anything else the HTML report derives.** The status of a group, per-status
  counts, CSS classes: all foldable from the wire values above.

## Worked example

The complete, unedited document for `SanityResults.xcresult` (one passing
test with one attachment), modern reader:

```json
{
  "runs" : [
    {
      "destination" : {
        "deviceIdentifier" : "E9620177-E008-4401-BF1B-930A418C0E4C",
        "displayName" : "iPhone 17 Pro Max",
        "modelName" : "iPhone 17 Pro Max",
        "operatingSystemVersion" : "26.2"
      },
      "testables" : [
        {
          "groups" : [
            {
              "children" : [
                {
                  "arguments" : [

                  ],
                  "identifier" : "FirstSuite/testOne()",
                  "iterations" : [
                    {
                      "activities" : [
                        {
                          "attachments" : [

                          ],
                          "isFailure" : false,
                          "start" : "2026-08-13T04:32:50.670Z",
                          "subActivities" : [

                          ],
                          "title" : "Start Test at 2026-08-12 21:32:50.670"
                        },
                        {
                          "attachments" : [

                          ],
                          "isFailure" : false,
                          "start" : "2026-08-13T04:32:50.688Z",
                          "subActivities" : [

                          ],
                          "title" : "Set Up"
                        },
                        {
                          "attachments" : [
                            {
                              "filename" : "0~Y_cC85cDZmf7QR61P4GJIWMU5YMbJQjJCzkyt-5XQzFmHVAST7N8yUdK30t5orGbr_vNDCMf3uVTLaODuu7Gpw==.txt",
                              "filenameExtension" : "txt",
                              "name" : null
                            }
                          ],
                          "isFailure" : false,
                          "start" : "2026-08-13T04:32:50.688Z",
                          "subActivities" : [

                          ],
                          "title" : "Text Attachment"
                        },
                        {
                          "attachments" : [

                          ],
                          "isFailure" : false,
                          "start" : "2026-08-13T04:32:50.688Z",
                          "subActivities" : [

                          ],
                          "title" : "Tear Down"
                        }
                      ],
                      "duration" : 0.06264996528625488,
                      "expectedFailureReasons" : [

                      ],
                      "iterationNumber" : null,
                      "status" : "passed"
                    }
                  ],
                  "kind" : "testCase",
                  "name" : "testOne()",
                  "status" : "passed"
                }
              ],
              "duration" : 0.06264996528625488,
              "identifier" : "FirstSuite",
              "kind" : "group",
              "name" : "FirstSuite"
            }
          ],
          "targetName" : "SampleAppUITests"
        }
      ]
    }
  ],
  "schemaVersion" : "2.0.0"
}
```

## Changes since 1.0.0

4.0.0 and 4.0.1 write 1.0.0, and 4.1.0 writes 2.0.0. This is what a consumer of 1.0.0
has to look at. "Legacy" and "modern" are the two result readers.

New keys:

- **`testCase.status`** is the outcome of a test. Use it instead of working one out
  from `iterations[].status`. It can be `"mixed"`, which no iteration has.
- **`iteration.expectedFailureReasons`** has the reasons given to `XCTExpectFailure`
  and `withKnownIssue`.

Changed meaning:

- **`testable.groups`** can hold a test case, not only groups: a Swift Testing test
  outside any suite. Legacy left it out, and modern wrote it as an empty group. Go by
  `kind`.
- **`testables`**: with several devices, modern lists under each run only the targets
  and tests that ran on its device, with their results there. Every run had the same
  tests and results. If two devices share an ID and their results cannot be told
  apart, for which the tool exits with 3, the test still has one iteration, and a
  failure of one is shown on each. Legacy no longer writes most groups in which no
  test ran, so `groups` can be `[]` for a target.
- **`iterations`**: modern lists every attempt also if a repeated test has arguments, or
  ran on several devices or in several test plan configurations. It had one iteration
  for all of them. An `iterationNumber` can therefore occur more than once and be
  `null` beside numbers. It could already occur more than once on legacy for a test with
  arguments, and on modern in a merged bundle.
- **`iteration.status`** of a test with arguments, none of them repeated: legacy wrote
  `"unknown"` for passes and known issues together, which is `"passed"` now. Modern took
  the result Xcode gives the test. Now it is `"failed"` if an argument failed, and else
  `"skipped"` if one was skipped or cancelled. If that differs between test plan
  configurations and nothing failed, it is still the result Xcode gives the test.
- **`activities`** is in the order of `start` only within a run. Where one iteration holds
  several runs, modern wrote only the rows of the first and now writes those of all.
  Legacy already wrote all of them, although 1.0.0 promised one order.
- **Known issues** have no row in `activities` any more. Modern wrote rows for some of them,
  and one with `isFailure` `true` in an attempt that also really failed. The exceptions are
  under "Expected failures".
- **The `title` of a failure row**: for a failure without a file, legacy wrote
  `<issueType> at <directory>:1:<message>`, with the directory the tool was run in. Now it
  is `<issueType>: <message>`. Modern now has the location also for tests with arguments,
  several devices or several configurations.
- **Skip and cancel reasons** are new rows on modern for tests with arguments, several
  devices or several configurations. Like other skip notices they have `isFailure` `true`,
  so do not count failures by it. It is `false` if a test has one iteration
  for several configurations, and only some of its runs were skipped or cancelled, so
  that the iteration is not `"skipped"`.
- **`attachments`**: modern no longer lists the description Xcode adds to an issue with a
  long message or details, also to a warning. Its `filename` was `null` and its
  `filenameExtension` `"txt"`.
- **`duration`**: that of a group was `0` on modern and is now the sum of its tests. On
  legacy it is still the value Xcode stored, which can differ from that sum. The duration
  of a test with arguments, or with several configurations, was an average on modern and
  is now the sum of its runs.
- **`arguments`** was `[]` on modern with several devices or configurations, and is now
  filled.
- **`destination.displayName`** can end in the architecture or `Mac Catalyst`, as in
  `"My Mac (arm64)"`. The `deviceIdentifier` is the same for both architectures.

## Version policy

`schemaVersion` is semver, and this document is versioned with it:

- **Major** — anything that can break a consumer: a key removed or renamed,
  a type or the null rule changed, an enum value removed or renamed, an
  ordering guarantee weakened, meaning changed.
- **Minor** — additive only: a new key, a new enum value. Consumers must
  ignore keys they do not recognise, so minor bumps are safe to take
  blindly.
- **Patch** — clarifications to this document; the bytes consumers see do
  not change shape.

**Consumer guidance:** read `schemaVersion` first. Accept any `2.x.y`,
ignoring unknown keys; refuse anything with a different major and say which
version you expected. Do not sniff for individual keys as a version probe —
the field exists so you never have to.
