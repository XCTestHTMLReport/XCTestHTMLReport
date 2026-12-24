# Migrating off `xcresulttool --legacy`

Design spec for [#391](https://github.com/XCTestHTMLReport/XCTestHTMLReport/issues/391). Milestone 4.0.

> **Status (2026-08-12): phases 1–5 have landed** — the port and legacy
> reader (#443), the modern reader and payload store (#447), backend
> selection (#448), the differential and forced-modern CI leg (#450), and
> `--json` on the documented schema with the 4.0 release notes drafted
> (this phase's PR). Phase 6 — removing XCResultKit and the legacy reader —
> is **deliberately deferred until Apple removes the legacy commands**: the
> differential only proves the modern reader right while both paths exist.

> Originally written against milestone 3.0, inherited from #391's label. 3.0.0
> shipped on 2026-08-07, so the breaking changes here — the `--json` schema and
> the declared output diff — land in 4.0. The migration shares that major with a
> report redesign, which is a **sibling workstream, not a follow-up release**:
> the visual contract breaks in 4.0 either way once `activityType` loses its
> data source, so breaking it once is cheaper than twice. Sequencing between the
> two is strict — migrate with templates frozen, prove the differential, then
> redesign. Changing reader and markup together makes the differential in
> "Verification" unable to attribute any diff.

## Problem

`XCResultKit` drives `xcrun xcresulttool get --format json --legacy`. Apple has
deprecated the legacy commands and will remove them. When that lands,
`xchtmlreport` stops working entirely.

Two hops of the chain are outside our control: upstream
`davidahouse/XCResultKit` last shipped v1.2.2 on 2025-02-23, and its own
tracking issue (davidahouse/XCResultKit#58, "Stop using --legacy") is open and
unaddressed.

## Decision

**Read the new `xcresulttool` format directly and drop the XCResultKit
dependency**, behind a reader abstraction that keeps the legacy path alive until
Apple removes it.

Rejected alternatives:

- **Contribute upstream.** XCResultKit's public API *is* the legacy object
  graph — `ActionsInvocationRecord`, `ActionTestSummaryGroup`, and friends are
  one-to-one with legacy JSON types. Migrating it means proposing a breaking
  API redesign to a maintainer who has not responded to the tracking issue in
  over a year, and blocking an existential risk on a third party's response.
- **Vendor/fork XCResultKit.** Solves "upstream is unresponsive" but not "the
  format is being removed" — the vendored code still shells out to `--legacy`.
  Inherits 3,549 lines across 78 files, of which we use roughly 15 types, and
  we would still have to write the new-format reader.

Under all three options we must write a new-format reader. Once it exists the
dependency is dead weight, so the direct read is strictly less work for the
same outcome.

## What the new format actually provides

Everything below was measured against freshly generated fixtures on
**Xcode 26.2 (17C52), xcresulttool 24514, schema 0.1.0, legacy format 3.56**.
Numbers and shapes are observations, not estimates.

### The central finding: the new format is not a superset

Rows marked **dropped** were losses until the model decisions below voided them:
the field leaves the port entirely, so the legacy backend stops rendering it too
and the two backends agree by construction. Rows marked **lost** are genuine
asymmetries the differential still has to mask.

| Legacy | New format | Verdict |
| --- | --- | --- |
| activity `activityType` (5 constants driving CSS classes) | absent; only `isAssociatedWithFailure: Bool` | **dropped** (answer 2) — out of the port |
| activity `start` **and** `finish` | `startTime` only | **dropped** (answer 1) — `finish` out of the port; `start` becomes the ordering key |
| group / suite `duration` | `durationInSeconds` is `null` on every suite, plan and bundle node | **lost** — unrelated to `finish`; masked by the `durations` allow-list entry |
| activity `uuid` | absent | synthesized locally (already how the HTML uses it) |
| attachment `name` (user-supplied, e.g. `"HTML"`) | `name` holds the legacy *filename* | **lost** — present only in a sibling child-activity title |
| attachment `filename` | `name` | ~~maps, renamed~~ **superseded (2026-08-12)** — true for user attachments, false for auto screen recordings, so both backends now derive export names from the shared payload id; see "Content-addressed attachment exports" |
| attachment `uniformTypeIdentifier` | absent | **dropped** (answer 4) — both backends type from the file extension |
| attachment `payloadRef.id` | `payloadId` | present, but payload-by-id export is itself a legacy command |
| `ActionTestFailureSummary.fileName` / `.lineNumber` / `.issueType` | one string on the `Failure Message` node: `"RetryTests.swift:31: XCTAssertTrue failed"` | **lost as structure**, text preserved |
| log section `emittedOutput` | absent; structured `messages` instead | **lost** |
| `exportRecursiveJson()` (drives `--json`) | no equivalent | **no replacement** |
| repetitions (duplicate siblings + `repetitionPolicySummary`) | first-class `nodeType: "Repetition"` | **improved** |
| Swift Testing `Arguments` / `Expression` / `Test Value` | first-class node types | **modern-only** (answer 6) — slot added now, unexercised by fixtures |
| tree shape | two fewer wrapper levels | differs, see below |

Consequence: byte-identical output across the two backends is not achievable.
The bar is a *declared and reviewed* diff, asserted in CI, not an empty one —
though the model decisions shrink what has to be declared from five entries to
four, which makes the remaining diff a stronger proof than a larger masked one.

### Tree shape

```text
LEGACY   SampleAppUnitTests → "All tests" → "SampleAppUnitTests.xctest" → SampleAppUnitTests → tests
                            → "SwiftTestingSuite" → tests          (sibling of "All tests")

MODERN   SampleAppUnitTests → SampleAppUnitTests → tests
                            → SwiftTestingSuite  → tests           (consistent siblings)
```

The modern reader renders the natural flat tree. Synthesizing the wrappers was
rejected: `"Selected tests"` versus `"All tests"` depends on run filtering,
which the new format does not expose, so one of the two labels would always be
fabricated. The modern tree is also the more consistent one — legacy places
Swift Testing suites at a different depth than XCTest suites.

Swift Testing display names are a **model rule, not a rendering
observation** *(amended during Task 12)*: the legacy format carries only the
function-form name (`taggedMultiplication()`), the modern format's `name`
holds the `@Test` display name (`Tagged multiplication check`), and a name
only one backend can fill does not belong in the port — the same rule that
removed `activityType`. Both readers therefore carry the function-form name
from the test identifier's last component, and the display name is
deliberately unused until the redesign models it.

### Attachments

`xcresulttool export attachments --path B --output-path D` exports **every**
attachment in the bundle in a single call (measured: 0.05s on `TestResults`),
writing `<attachment-uuid>.<ext>` files plus a `manifest.json`. The manifest
carries `exportedFileName`, `suggestedHumanReadableName`,
`isAssociatedWithFailure`, `timestamp`, `deviceId`, `configurationName`, and
`testIdentifier` — but **not** the attachment `uuid` as a field, and **not** the
UTI.

The join is: `activities[].attachments[].uuid` ↔ basename of
`manifest[].attachments[].exportedFileName`. Verified on `TestResults`:
activity uuid `4DB9AD3F-E485-4F77-9771-8FAC7270E261` ↔ exported file
`4DB9AD3F-E485-4F77-9771-8FAC7270E261.mp4`. Attachment type comes from the file
extension.

This replaces the legacy one-subprocess-per-payload export, and with it the
per-payload lock table in `ResultFile` that exists solely because XCResultKit
exports every caller of an id to one shared temp path.

### Performance

Same-runner interleaved A/B on `TestResults.xcresult`, 5 reps each, alternating
legacy/modern per rep to cancel drift:

| Backend | Subprocess spawns | Median | Min |
| --- | --- | --- | --- |
| legacy | 27 | 0.74s | 0.71s |
| modern | 20 | 0.76s | 0.75s |

**No performance claim is being made in either direction.** These are equal
within noise on one machine and one bundle size. The point of measuring was to
rule out the modern path being dramatically worse because `activities` is
per-test-id; it is not. Do not cite these numbers as a speedup, and do not
compare them against numbers from a different runner.

## Architecture

One port, two adapters. New directory:

```text
Sources/XCTestHTMLReportCore/Classes/ResultReading/
  ParsedResult.swift                backend-neutral model (the port)
  ResultReader.swift                protocol: read() -> ParsedResult?
  ResultBackend.swift               detection + override
  Legacy/LegacyResultReader.swift   XCResultKit  → ParsedResult
  Modern/ModernResultReader.swift   xcresulttool → ParsedResult
  Modern/XCResultToolClient.swift   subprocess + JSON decode, schema-version pinned
  Modern/TestResultsSchema.swift    Codable structs for the new format
```

`Classes/Models/*` stop importing XCResultKit and build from `ParsedResult`.
This is the only shape in which dual-path does not duplicate the renderer.

`read()` returns an optional rather than throwing, mirroring the existing
`getInvocationRecord()` contract that `Summary.init` already guards with a
`.missingInvocationRecord` fault. A nil read is therefore reported, not
swallowed.

**A structurally empty but successfully decoded read is a failure, in every
reader.** Decoding succeeding is not evidence that the bundle had content: a
`ParsedResult` with no runs satisfies `Summary.init`'s `guard let`, records no
fault, and lets `--lenient` write an empty report and exit 0. Both readers must
return nil instead — the modern one when `devices` is empty, the legacy one
when no `ActionRecord` parses — so both reach `.missingInvocationRecord` and
exit 3. Stated as a rule rather than fixed case by case, because it is the
shape of the bug rather than one instance of it. Failures *below* the top level are the ones that need care: a failed
activities query returns an empty list, which without a fault would render a
visibly gutted report and still exit 0. That path records
`.missingActivities`.

**HTML templates do not change.** Nothing in this work touches
`HTMLTemplates.swift`.

Correcting the premise, because it is wrong and it matters later: that file is
*not* generated. Its header says `DO NOT EDIT! This file is autogenerated by
createTemplates.sh`, and both `.swiftformat` and `.swiftlint.yml` exempt it on
that basis — but `createTemplates.sh` was deleted in #295 ("remove ruby & thor
tasks") and nothing has regenerated it since. `HTMLTemplates.swift` is the real,
hand-maintained source; `Sources/XCTestHTMLReportCore/HTML/*.html` is a stale
copy excluded from the build, now 28 diff hunks behind (875 vs 764 non-blank
lines in `index.html`). #349 hand-edited the "generated" file on 2024-01-23, one
day after #350 last touched the supposed source.

No consequence for this work, which does not touch either. It is a live trap for
the redesign workstream, which must pick one source of truth first.

### Files that currently import XCResultKit

All eleven must be decoupled: `Models/TargetDevice`, `Models/Test`,
`Models/TestSummary`, `Models/Attachment`, `Models/Run`, `Models/Activity`,
`Models/Iteration`, `Models/ResultFile`, `Models/Summary`,
`Models/RunDestination`, and `Protocols/EmittableOutput`.

### The renderer is already defensive

`Activity.type`, `Activity.startTime`, `Activity.finishTime`, and
`Attachment.name` are *already* `Optional` in the existing code. Modern-backend
nils therefore degrade through code paths that already exist, rather than
needing new ones. `ParsedResult` models the lossy fields as optional and lets
that hold.

### The trap: faults must not fire on format limitations

`FaultCollector` plus `--lenient` turns degradation into exit code 3, and the
test harness asserts on the string `"Report is degraded"`. If modern-backend
nils are recorded as faults — missing attachment name, absent activity type,
absent `emittedOutput` — **every modern run exits 3 and every test fails.**

Rule: `FaultCollector` records genuine failures to read something that should
be there. It never records a field the active backend structurally cannot
provide. `Summary.validate()`'s unresolved-attachment check must distinguish
"payload export failed" from "this backend has no UTI for this attachment".

This is the single easiest way to get the migration wrong, and it fails loudly
rather than silently, so it will surface on the first modern-backend test run.

## Backend selection

`xcrun xcresulttool version` prints:

```text
xcresulttool version 24514, schema version: 0.1.0 (legacy commands format version: 3.56)
```

The parenthetical is Apple's own signal that the legacy API is present; it is
expected to disappear on removal. Detection parses for it once per process and
caches. `xcresulttool help get object` also still advertises `--legacy`
("Required to enable legacy API") as a secondary signal.

An explicit override is **required**, not optional: the differential tests must
force each reader on the same bundle regardless of what the host toolchain
advertises. Exposed as a CLI option (`--result-reader legacy|modern|auto`,
default `auto`) so the harness can drive it through the existing
`xchtmlreportCmd` helper.

Demotion is scoped to **capability detection only**, and only `auto` ever
substitutes. `auto` falls back to `modern` when the toolchain does not
advertise the legacy commands or the version string does not parse, so a
version string that changes shape unexpectedly degrades to working rather
than broken. *(Amended during Task 11: this paragraph originally said an
explicit `legacy` also falls back.)* An explicit `legacy` is never silently
substituted — the CLI rejects it up front when the toolchain definitively
lacks the legacy commands, and `Summary` records a `legacyReaderUnavailable`
fault (reaching exit 3) for library consumers who never pass through the CLI.
When the probe is merely inconclusive, an explicit `legacy` attempts legacy
anyway and lets any command failure surface as a fault rather than as a
capability signal. Substituting silently would let the differential run
modern-vs-modern and report parity against itself.

It is deliberately **not** "any hard failure of a legacy command demotes".
A corrupt bundle, a permission error, a truncated `.xcresult`, or a subprocess
that dies for an unrelated reason are not evidence that legacy support is
gone — and silently retrying them on the modern reader would replace a clear
failure with a partial report that looks fine. Those failures propagate through
`FaultCollector` (`.missingInvocationRecord`, `.missingActivities`,
`.payloadExportFailed`) and reach the exit-3 path, exactly as they would if
only one backend existed.

## Deciding the model before the port

`ParsedResult` is the one artifact this migration could end up building twice.
Shaped so the current templates render unchanged, it is not backend-neutral —
it is legacy-shaped, and the modern reader spends its life supplying `nil` for
fields that exist only because the old UI reads them.

The redesign's *visual* work is a sibling workstream and does not gate this one.
Its **information model** does, because that is what the port encodes. So a
bounded set of questions gets answered before Task 3 writes the model:
per-activity durations, activity types, `ObjectClass`, attachment typing, status
representation, Swift Testing arguments, insights and metrics, and whether
test-case duration sums repetitions.

Direction of the win: each answer either removes a field from the port or an
entry from the differential allow-list. Deliberately holding the legacy backend
down to the modern backend's capability makes the two agree, and an unmasked
diff proves more than a masked one. The cost is one-way and honest — the legacy
backend stops rendering some things it could have — but it is a 4.0 behaviour
change made once and visible in the model, rather than a permanent asymmetry
hidden behind a mask.

**Task 2.5 of the implementation plan carries the questions and the reasoning
behind each answer. The answers themselves are recorded below**, and Task 3 and
Task 12 are read against this record rather than against the plan.

### The answers

| # | Question | Answer | Rationale |
| --- | --- | --- | --- |
| 1 | Per-activity durations? | **No** — drop `ParsedActivity.finish`, order by `start` | Modern publishes `startTime` only; no duration beats a fabricated `(0.00s)`. `start` replaces `finish` as the key ordering the merged activity/failure list, so failure rows keep rendering where they occurred. Does **not** void the `durations` allow-list entry — group durations diverge for an unrelated reason. **Consequence note (2026-08-12):** the re-key itself changes legacy render order wherever a failure's timestamp falls inside an activity's start/finish span — exercised by `RetryResults` / `testRetryOnFailure()`, whose assertion fires during the user-created `Retryable Activity` (finish-sort rendered the failure row before it, start-sort after). The change lands in phase 1b with its own enumerated diff shape, not in the byte-identical phase 1a; both readers then key on `start`, so the backends agree by construction and the differential allow-list gains no entry. |
| 2 | The five activity-type states? | **No** — drop `ParsedActivity.activityType`, keep `isFailure` | The one genuinely useful state (`userCreated`) has no modern source at any fidelity, and a field only one backend can populate is the anti-pattern this exercise exists to catch. Voids `activityTypeClasses`. |
| 3 | `ObjectClass` in the model? | **Replace, not delete** — a neutral `NodeKind` in the renderer | The raw values are Xcode internals and go. The *class names they emit* stay: `test-summary` and `test-summary-group` are selected on by the report's filter and collapse JavaScript, by the stylesheet, and by four test call sites. The port needs no field — `ParsedNode` already distinguishes group from case. |
| 4 | Attachment UTI as its own field? | **No** — `filenameExtension` only, both backends | `AttachmentType` needs only enough to pick a template and a MIME type. Legacy maps its UTI down to an extension, and attachment typing becomes identical rather than allow-listed. |
| 5 | Status as a legacy raw string? | **No** — neutral enum, both readers map into it | `statusRawValue: String` would make the modern reader emit legacy spellings it never saw. Fabricating legacy shape is the line this exercise draws. |
| 6 | Swift Testing `Arguments`? | **Yes, now** — `ParsedTestCase.arguments: [String]` | The only addition that is *inside* the tree; adding the slot later means reshaping the port. Empty on legacy and for non-parameterized tests. |
| 7 | Insights / metrics? | **No, not now** | Separate documents from separate subcommands, attaching beside `runs` at the top level. Additive later is cheap and local; no empty slots now. |
| 8 | Test-case duration sums repetitions? | **Yes** — keep today's behaviour | The modern Test Case node reports its own duration, which is not the sum (measured on `RetryResults`: `testJustFail()` reports 0.065s against repetitions of 0.063s and 0.068s). Summing in the renderer makes both backends agree by construction. |

Net effect on the port: three fields removed (`finish`, `activityType`,
`uniformTypeIdentifier`), one field added (`arguments`), one field retyped
(`statusRawValue` → enum), one existing type replaced (`ObjectClass` → a
renderer-side `NodeKind` that preserves the emitted CSS classes).

Net effect on the differential: the allow-list drops from five entries to
**four**. Naming them, since this record is what Task 12 is read against —
`activityTypeClasses` is **deleted**, because with no `activityType` in the port
there is no divergence to mask. `durations` is **retained**: an earlier revision
deleted it on the false premise that removing `finish` removed all duration
divergence, when the surviving divergence is in group durations and unrelated to
that field.

| Rule | What still differs | Exercised by |
| --- | --- | --- |
| `attachmentDisplayNames` | Modern exposes only the generated filename, so display names fall back to the type-derived label (`Screenshot`, `Video`, `File`). No modern source for the user-supplied name. | `TestResults` — `FirstSuite/testWithSpecialChars()` and `testAttachHtmlData()` both set `XCTAttachment.name`; `RetryResults` — screen recordings show the raw `kXCTAttachmentScreenRecording` constant on legacy, the `Video` fallback on modern *(added during Task 12, measured)* |
| `failureTitlePrefix` | Legacy renders `<issueType> at <file>:<line>:<message>`; modern's `Failure Message` node gives `<file>:<line>: <message>` pre-joined, with no `issueType`. | `TestResults` — every failing case; `RetryResults` — `testJustFail()` |
| `wrapperGroups` | Modern omits the legacy `Selected tests` / `All tests` and `<target>.xctest` levels. A deliberate render difference, not a format loss. | `TestResults` — both bundles; `SanityResults` |
| `durations` | **Group** durations, not activity ones. `durationInSeconds` is `null` on every `Test Suite`, `Test Plan` and `*test bundle` node in all three fixtures, so modern renders `(0.00s)` where legacy reports a real value — `FirstSuite` 0.699s, `SecondSuite` 0.126s, `ThirdSuite` 0.132s, `SampleAppUnitTests` 0.213s. Swift Testing test *cases* are `null` the same way. These are real suite names, so `wrapperGroups` does not mask them. | all three fixtures |

Everything outside these three must be byte-identical after masking. An
addition to this table is a design decision requiring a written justification,
not a way to quiet a failing differential — and the preferred move is always to
delete the field from the port instead, as answers 1, 2, and 4 did.

**Answer 6 is not exercised by any fixture.** The authoritative `TestNodeType`
enum — `xcresulttool get test-results tests --schema` — lists `Arguments`,
`Expression`, and `Test Value`, but `SwiftTestingSuite` has no
`@Test(arguments:)` case, and all three bundles contain zero `Arguments` nodes.
The field is therefore added on the strength of the published schema, not
observed data. The plan adds a parameterized `@Test` to the sample app so the
slot is populated by something real; until that lands, treat `arguments` as
unverified rather than working.

**Answer 4 has a platform constraint.** `UTType(filenameExtension:)` is macOS 11+
and the floor here is 10.15, so the extension→type mapping cannot rely on it
alone. `Attachment.swift` already guards `UTType` behind
`if #available(macOS 11.0, *)` with a hardcoded fallback; the extension mapping
follows the same shape.

Non-negotiable regardless of how the answers land: **no reader code whose only
purpose is to satisfy the render-level diff.** If `ModernResultReader` is ever
tempted to fabricate an `activityType`, the port is wrong, not the reader. The
current templates are a verification scaffold with a retirement date, not a
compatibility target.

## Parity rules

These are the places where a naive port silently changes output.

### Status mapping

Under answer 5 the port carries a neutral `ParsedStatus`, and this table is the
definition of **both** readers' mappings rather than a note about one. Neither
reader emits the other's spelling.

| Legacy `testStatus` | Modern `result` | `ParsedStatus` | Renders as `Status` |
| --- | --- | --- | --- |
| `Success` | `Passed` | `.passed` | `.success` |
| `Failure` | `Failed` | `.failed` | `.failure` |
| `Skipped` | `Skipped` | `.skipped` | `.skipped` |
| `Expected Failure` | `Expected Failure` | `.expectedFailure` | `.unknown` |
| *(anything else)* | `unknown` | `.unknown` | `.unknown` |

The modern `TestResult` enum is `Passed`, `Failed`, `Skipped`,
`Expected Failure`, `unknown` — taken from
`xcresulttool get test-results tests --schema`, not inferred from the fixtures,
which never produce `unknown`.

`.expectedFailure` renders as `Status.unknown` because `Status` has raw values
`""`, `Failure`, `Success`, `Skipped`, `Mixed` and no case for it, so
`Status(rawValue: "Expected Failure")` returns nil today. Both readers must
reproduce that, not "fix" it. Giving expected failures their own status is a
separate question, explicitly **out of scope** — but note the model now names
the state even though the renderer flattens it, so the redesign can act on it
without another port change.

### Iterations — the subtle one

Legacy represents repetitions as **duplicate sibling `ActionTestMetadata`
entries sharing one identifier**, distinguished by `repetitionPolicySummary
.iteration`, which lives in the *summary* and costs an extra fetch.
`TestGroup.init` dedupes them through a `Set<TestCase>` merge.

Modern represents them as explicit `Repetition` children of the Test Case node.
Cleaner — but the parent node also carries its own `result`, and **that result
is not the same thing as the legacy status**:

```text
RetryTests/testRetryOnFailure()
  legacy:  iteration 1 = Failure, iteration 2 = Success  → TestCase.status = .mixed
  modern:  Test Case result = "Passed",
             Repetition 1 = Failed, Repetition 2 = Passed
```

Taking the modern node's `result` directly yields `.success` where the report
has always shown `.mixed`. **The modern reader must derive multi-repetition
status from the repetition children and ignore the parent's `result`**, exactly
as `TestCase.iterationStatusCount()` does today.

`RetryResults.xcresult` covers this case, so it is caught by the fixture suite
rather than by users.

### Failure location

Legacy gives `fileName`, `lineNumber`, `issueType`, `message` as fields, which
`Activity.init(failureSummary:)` formats as
`"<issueType> at <file>:<line>:<message>"`. Modern gives one pre-joined string.

**Which document that string comes from matters.** The two sources are not
equivalent — measured on `TestResults`:

| Source | `FirstSuite/testTwo()` failure text |
| --- | --- |
| `get test-results tests`, `Failure Message` node | `FirstSuite.swift:66: XCTAssertTrue failed - Test failed` |
| `get test-results activities`, activity title | `XCTAssertTrue failed - Test failed` |

**Xcode 27.1 moved the location (added 2026-11-21).** The table above is the
Xcode 26 tool. From 27.1 the `Failure Message` node's `name` is the bare
message and the file and line sit beside it as
`"sourceLocation": {"filePath": "/abs/…/FirstSuite.swift", "lineNumber": 86}` —
under the pinned `--schema-version 0.1.0` too. The reader composes
`<last path component>:<line>: <name>` from those fields
(`ModernResultReader.failureText(of:)`), which is the Xcode 26 string exactly,
so the join below and the rendered title are the same on both. That is
composing stated fields, not the parse the next paragraphs rule out. Skip
reasons and expected failures have no `sourceLocation`, as they had no prefix.

The activities document drops the file and line, **not the failure itself**
(refined 2026-08-12, from Task 8's execution): it reports every assertion
failure as a failure-flagged activity row of its own, positioned and
timestamped, nested inside the user's activity when the assertion fired there
— only the `file:line` prefix is missing from its title. The modern reader
therefore *joins* the two documents rather than choosing one: each `Failure
Message` retitles the first unclaimed failure-flagged activity row whose
title is an exact suffix of the message (document order,
first-unmatched-first), keeping the row's position, nesting and timestamp;
messages with no matching row are appended to the activity list. Skipped
tests carry their reason on the same node (`Test skipped - Test skipped`) and
have no failure-flagged row, so they take the append path.

What remains lost is the *structure*: the reader populates the title with the
string as given and leaves `fileName`/`lineNumber`/`issueType` nil rather than
regexing them back out, since that would build visible UI on an inferred parse
of a format Apple can reformat without notice. The residual difference — legacy
renders `Assertion Failure at FirstSuite.swift:66:...`, modern renders
`FirstSuite.swift:66: ...` — is a declared entry in the diff allow-list.

### Task 12 execution rules (2026-08-12)

Running the differential for the first time surfaced divergences the tables
above did not anticipate. Each was resolved by a rule, recorded here with its
reasoning; **none added an allow-list entry** — the list stands at the four
above, and every rule below follows the settled doctrine: agree by
construction over mask, and never model what only one backend can fill.

**Content-addressed attachment exports (fixes #449).** Xcode 26.2 gives every
auto screen recording in a session one shared display name
(`Screen Recording <timestamp>.mp4` — in the activities document *and* the
manifest's `suggestedHumanReadableName`), and the legacy pretty filename
embeds a legacy-only uuid the modern format cannot see. Naming exports after
either backend's pretty name therefore broke both ways at once: distinct
payloads collapsed onto one path (every video row played the same recording),
concurrent copies raced on it and intermittently recorded a spurious
`.payloadExportFailed` — root-caused as #449 with a live `EEXIST` trace whose
`fileExists` recovery check lost to a third thread's `removeItem`. The one
attachment identifier both formats share is the content-addressed payload id
(legacy `payloadRef.id` == modern `payloadId`, the same CAS id), so both
backends name every exported payload
`ParsedAttachment.exportFileName(payloadId:filenameExtension:)`. Names agree
by construction, the export is idempotent (a file already at the destination
*is* the payload — never removed, never rewritten), and byte-identical
payloads deduplicate to one file. 4.0 release note: on-disk attachment names
change for every user; display names in the report do not.

**Symbol-annotation rows are dropped.** The 26.2 activities document nests
backtrace-frame rows under failures (`RetryTests.testJustFail()`,
`closure #1 in …`) — exactly the rows with no `startTime`. The timeline model
orders on `start` (answer 1); a row without one is an annotation, not an
event. A no-start row carrying attachments, a failure flag, or surviving
children is kept, not dropped — rendering it unordered beats silently gutting
real content if a future format variant stops stamping times.

**Attachment-shadow rows are dropped by a timestamp join.** For every
attachment the document also emits one childless, non-failure child row whose
`startTime` equals the attachment's `timestamp` (title: the attachment's
user-supplied name — which stays unmined, per "Reconstructing lost fields by
heuristic"). The row is the attachment's shadow and is claimed by the join,
mirroring the failure-message join. The leaf and non-failure guards are
load-bearing, not decorative: on `testWithSpecialChars()` a genuine failure
row shares the attachment's millisecond and must survive — pinned by
`testSameMillisecondFailureSurvivesTheShadowJoin`.

*Amended 2026-12-23 (#575):* a real empty step can share that millisecond too.
Xcode 27.1 states an `activityType` on every step and none on a shadow, so a
typed row is never dropped. Where the attachment's own step has no type either,
the rows are counted: more of them than attachments means one is a step, and
all stay.

**Parameterized executions merge on legacy.** A Swift Testing
`@Test(arguments:)` reaches the legacy format as duplicate sibling metadata
entries sharing one identifier — the retry encoding, minus the
`repetitionPolicySummary`. Rendering them as repetitions invents retry
semantics ("3 succeeded", three `Iteration 0` rows) for what are argument
variations, and the modern format renders one case. The legacy reader merges
same-identifier siblings that all lack repetition metadata into one iteration
(durations summed per answer 8; failed > skipped > passed precedence,
mirroring the modern parent node's own summary). True retries always carry
the policy summary and are untouched — `RetryResults` pins `[1, 2]` and
`.mixed`. 4.0 release note: legacy rendering of parameterized tests changes.

**Expected failures are non-events, enforced by an inverted join.** Legacy
has always rendered nothing for `XCTExpectFailure` (status flattens to
`.unknown`); the modern documents carry both the message and a matching
activity row. For a test whose result is `Expected Failure`, each `Failure
Message` claims and *removes* the first activity whose title equals the
message **exactly — never fuzzily**, subtree included, and unmatched messages
are suppressed rather than appended.

*Amended 2026-12-23 (#574):* the title alone is no proof, because a step may be
named like the reason. A row that states an `activityType`, or holds a row the
report draws, is a step and stays. The rest go when they hold the untimed frame
row of a failure, or, without one, when the rows of that title pair off one to
one with the messages and it has no attachment. Rows that cannot be told apart
all stay.

**Skip notices were a legacy reader gap, now read.** The modern reader has
always surfaced the skip reason (an unmatched `Failure Message`, appended);
the legacy format carries the identical string on
`ActionTestSummary.skipNoticeSummary`, which the reader simply never read.
It now appends the same row — title as given, no timestamp — so both
backends surface the reason identically. Today's report gains a row it never
had; that is a fix, not a regression: the reason was in the bundle all along.

**Failure-row placement goes through one shared function.** The modern
format nests an assertion row inside the activity it fired in and flags every
ancestor (`isAssociatedWithFailure`); the legacy format structurally cannot
nest (post-3.39 failure summaries are separate objects). Re-nesting legacy's
rows by `[start, finish]` window was tested and rejected on evidence: at the
format's millisecond granularity the windows collide (`SecondSuite`'s failure
timestamp sits inside `Set Up`'s window; `ThirdSuite`'s deliberately bare
top-level assertion sits inside a *sibling* activity's window), so the join
misplaces rows — exactly the heuristic reconstruction this spec bans. The
resolution inverts it: `ParsedActivity.isFailure` means "this row IS the
assertion row" (modern maps the tip of the flagged chain — flagged with no
flagged children; each such node is a tip independently), and the modern
reader hoists failure tips out of the tree, feeding
`ParsedActivity.interleavingFailureRows` — the same function the legacy
reader feeds its failure-summary list. One function is the strongest form of
agree-by-construction: the order is total — `(start, activities before
failure rows on tie, source index)`, `nil` starts last — and neither reader
may sort these rows independently. **The hoist is a scaffold constraint, not
a design preference**: it exists so the differential can hold both backends
to one placement while both exist. Once the legacy backend is removed, the
modern reader may stop hoisting and the redesign may restore the native
nesting.

**Run-log exports are named from the run's identifier path.** Legacy named
the exported log after its CAS id, modern after the literal `action` — both
backend-internal, so the names could never agree. Both now write
`<run-identifier-path-digest>.log` (the same #430 scheme every element id
uses): identical across backends by construction, and unique per run, so a
multi-action bundle gets one log per action instead of last-writer-wins. 4.0
release note: the log file's on-disk name changes.

### Task 14 execution rules (2026-08-12)

Deriving `--json` from the model made one asymmetry visible that the HTML
differential structurally cannot see, because nothing renders it. Same
doctrine as Task 12's rules: agree by construction, never model what only
one backend can fill, and no allow-list entry was added.

**A single execution carries no repetition information.** Under a
retry-enabled test plan the legacy format stamps *every* test summary with a
`repetitionPolicySummary` — a test that ran once reports "iteration 1" of a
policy that never fired — while the modern format emits `Repetition`
children only when there was more than one run. A lone iteration number
renders nowhere (the HTML differential is green across the asymmetry), but
`--json` emits the model, so it surfaced there: legacy `1` against modern
`null` on every single-run test in `RetryResults`. The legacy reader strips
the number from a lone iteration (`strippingLoneIterationNumber`); true
repetitions always come in twos or more and keep theirs. Pinned by
`LegacyResultReaderTests` on `testJustPass()`.

**Schema identity is per node type, not per document position.** The wire
tree is recursive, and the `wrapperGroups` loss means legacy alone places
group nodes at nested positions — so raw key-path sets differ between
backends on every fixture, for a permitted class-1 reason. The `--json`
schema-identity test therefore collapses the recursion edges
(`groups`/`children` unify, consecutive `subActivities` collapse) before
comparing: what is asserted is that a group carries the same keys on both
backends and a test case carries the same keys on both backends, at
whatever depth a node sits — which is what the contract promises.

## `--json` becomes our own schema

`--json` is currently `exportRecursiveJson()`: a raw dump of Apple's internal
legacy object graph. It has no new-format equivalent.

`--json` will emit the `ParsedResult` model as JSON with a documented, versioned
schema. This is a breaking change to `--json` output for every user, landing in
4.0 with release notes.

**"Identical across backends" means schema identity, not value identity.** Both
backends emit the same field names, nesting, enum encoding, and
`schemaVersion`; every key present on one is present on the other.

Permitted value differences fall into **two distinct classes**, and conflating
them would smuggle an extra entry into the allow-list.

*Class 1 — the four differential allow-list rules.* These are render-level
differences the masker already declares. Three of them surface in `--json` for
the same reason they surface in HTML; one does not:

| Rule | In `--json` |
| --- | --- |
| `attachmentDisplayNames` | `attachment.name` populated on legacy, `null` on modern |
| `failureTitlePrefix` | failure titles carry the legacy `<issueType>` prefix |
| `wrapperGroups` | legacy group nesting has the wrapper levels |
| `durations` | `group.duration` real on legacy, `0` on modern for every suite and bundle |

*Class 2 — a model-level capability difference, not an allow-list entry.*
`testCase.arguments` is populated on modern for parameterized Swift Testing
cases and always `[]` on legacy, which has no counterpart. It is **not** an
allow-list rule and needs no masking rule, because nothing renders it — the
templates have no slot for arguments, so it cannot appear in the HTML
differential at all. It is visible only in `--json`.

The differential therefore does not exclude parameterized cases; it simply
never sees this field. `--json` comparison must compare `arguments` separately,
asserting legacy is `[]` rather than asserting the two are equal.

Note the fixture limitation this inherits: until the parameterized `@Test` lands
(Task 8), no bundle produces a non-empty `arguments` on either backend, so a
naive equality assertion would pass vacuously — both sides being `[]` proves
nothing about the modern reader.

Any value difference outside these two classes is a bug in a reader, not a
permitted variance.

Rationale: the current output is Apple's internal shape and is disappearing
regardless. The break is coming either way; doing it deliberately means it
happens once, on our schedule, rather than twice and by surprise.

**`ParsedResult` is an internal Swift model, not a wire contract.** Deriving
`--json` from it with a synthesized `Encodable` would publish whatever the type
happens to look like on the day, and every later field rename would be a silent
breaking change to a public output. Task 14 must therefore write the contract
down before it ships, covering at minimum:

- field names and nesting, with a complete worked example from a real fixture
- enum encoding (`ParsedStatus` as lowercase strings, not ordinals)
- null versus omitted for every optional — one rule, applied uniformly
- duration units (seconds as a JSON number) and timestamp format
- array ordering guarantees, so consumers can diff two reports
- a top-level schema version, and what a consumer should do when it changes

Until that exists the `--json` change is specified only as "our schema", which
is not a contract anyone can build against. This is a Task 14 deliverable, not
a follow-up: the flag is public output, and #391 is where it changes.

## Verification

The fixture suite is what makes this migration checkable, and `xcresulttool`
supporting both formats *today* is the window in which the check is possible.
That window closes when Apple removes the legacy commands, so the differential
must land with the migration, not after it.

### Reports are not byte-reproducible — measured

Rendering `SanityResults.xcresult` twice with the current binary produces **18
differing lines**, all synthetic UUIDs: `Activity.uuid`, `TestCase.uuid`,
`TestGroup.uuid`, `TestSummary.uuid`, and
`TargetDevice.uniqueIdentifier = UUID().uuidString`. After normalizing UUIDs
with a single regex, the two renders are **byte-identical**.

Any diff harness must normalize first. Without that step it reports a
difference on every run and proves nothing — precisely the class of vacuous
verification this repo has been bitten by before.

#### This is #411, and #430 already fixes it

The above rediscovered [#411](https://github.com/XCTestHTMLReport/XCTestHTMLReport/issues/411)
independently. [PR #430](https://github.com/XCTestHTMLReport/XCTestHTMLReport/pull/430)
fixes it *in the product* rather than in the harness: identifiers become a
digest of each element's structural path via `IdentifierPath`, rendered as
lowercase `[0-9a-f]{32}`. It also fixes two further drift sources the UUID work
alone did not — per-status counts read out of a `Dictionary`, and `Set` iteration
plus non-total sort comparators. **This migration rebases onto #430 rather than
building its own normalization.**

**#430 does not retire the normalizer, and assuming it does breaks the
differential.** Post-#430 identifiers are deterministic *for a given structural
path*, and the two backends do not agree on structure — the modern tree drops
the `"All tests"` and `"<bundle>.xctest"` wrapper levels (see "Tree shape"), so
the same test case sits at a different path under each backend and digests to a
different value. Cross-backend identifier divergence therefore survives #430
intact.

What changes is what the normalizer matches:

| | Before #430 | After #430 |
| --- | --- | --- |
| Identifier form | uppercase RFC-4122 UUID | lowercase `[0-9a-f]{32}` |
| Same-backend, two renders | differs — normalizer required | **identical** — normalizer not required |
| Legacy vs modern render | differs | **still differs** — normalizer required |

Consequence for the harness: the same-backend reproducibility pin becomes an
assertion of exact equality with no normalization (which is a stronger pin than
the one this spec originally proposed), while the cross-backend differential
still normalizes — against the hex-digest pattern, not the UUID one. A regex
written for RFC-4122 silently matches nothing after #430 and the differential
degrades to comparing raw identifiers, which fails on every run.

### Repetition durations are measured independently — measured (2026-08-14)

Answer 8 converges *summing*: `TestCase.duration` sums its iterations under
both readers, so neither backend can disagree about how a repeated case's
total is assembled. It does not — and cannot — converge the inputs. The two
formats report the same repetition from their own measurement, at microsecond
scale, and those values are not always the same number.

`RetryTests/testRetryOnFailure()` (two repetitions), across three
`prepareTestResults.sh` generations of `RetryResults.xcresult`:

| generation | legacy | modern | Δ |
| --- | --- | --- | --- |
| #476's review | 0.14027798s | 0.14065396s | 376µs |
| 2026-08-14 01:21 | 0.60440397s | 0.60440397s | 0 |
| 2026-08-14 11:43 | 0.18024814s | 0.18039226s | 144µs |

The last generation localises it: the whole gap sits in repetition 0
(0.12885606s legacy against 0.12900018s modern) while repetition 1 is
bit-identical. Sibling leaves in the same bundle — `testJustPass()`,
`testJustFail()`, `testInUnknownState()` — agree exactly in every generation.

**This is a property of the formats, not a bug, and it is not #477.** #477 was
structural: legacy summed a parameterized case's argument executions and the
modern reader took the node's own duration, which is their average.

*Amended 2026-12-23 (#477):* the modern reader now sums the `Arguments` nodes'
durations, or those of the `Repetition` nodes inside them, so the two agree.

Here there is nothing to change — the arithmetic already agrees, and a
renderer cannot make two independent measurements of the same repetition
round to the same microsecond. Exact equality is not something either format
promises for a repetition duration, so the differential must not assert it.

Consequence for the harness: cross-backend duration comparison is exact for
leaves the run executed once, and holds repeated leaves to a per-repetition
tolerance instead — 1ms per repetition in
`DifferentialTests.testSummaryHeaderNumbersAgreeAcrossBackends`, about five
times the largest per-repetition divergence measured above, since a bound
that only clears one generation's number is not a bound. The repetition
*count* stays an exact assertion, so a dropped repetition cannot hide inside
the tolerance that count sizes.

### The differential test

`Tests/XCTestHTMLReportTests/DifferentialTests.swift`, for each of
`TestResults`, `SanityResults`, `RetryResults`:

1. Render via the legacy reader and via the modern reader, forced explicitly.
2. Assert structural equality that must hold exactly:
   - per-run counts: all / passed / skipped / failed / mixed
   - the map of test identifier → status, as a set
   - the set of exported attachment filenames, and their bytes
3. Normalize identifier digests and diff the HTML. Assert the diff is empty **except** for
   the declared allow-list.

The allow-list is a checked-in file, not a fuzzy matcher. Each entry names one
known loss from the table above. A diff outside it fails the build; a diff
inside it that *stops* appearing also fails, so entries cannot rot silently
once Apple fills a gap.

Skips itself with an explicit message when the host toolchain has no legacy
support, so it never silently passes as a no-op.

### Existing suite

All 23 existing tests must stay green on both backends. Baseline confirmed
green on this branch before any work starts: `swift test` → 23 tests, 1 skipped,
0 failures.

CI runs the default (`auto`) backend. Add one job leg that forces `modern` so
both paths are exercised on every PR while legacy still exists.

## Phasing

Each phase leaves `main` shippable and green.

0. **Prerequisite: #430 — merged 2026-08-11 (`a28b131`).** Deterministic
   identifiers are not a nice-to-have for this work: without them the
   differential in phase 3 cannot distinguish a reader regression from ordinary
   identifier churn, and the phase-1 "output byte-identical" gate is unusable.
   Satisfied; branch from a `main` at or after that commit.
0b. **Settle the information model** before `ParsedResult` is written. See
   "Deciding the model before the port" below.
1a. **Extract the port.** Introduce `ParsedResult` and `LegacyResultReader`;
   move the models onto `ParsedResult`. XCResultKit still present, still the
   only backend. Pure refactor — every test green, output byte-identical with
   **no** normalization applied, which #430 makes achievable and which is a
   stronger gate than the normalized comparison originally planned here: a
   refactor that perturbed the tree would move `IdentifierPath` digests, and
   normalizing would hide it. This is the largest phase and carries no
   behavioural risk, so it lands first and alone.
1b. **Apply the model decisions to the renderer.** Deleting `ActivityType`,
   emptying the activity duration, and moving `Activity.uuid` onto
   `IdentifierPath` all change rendered output, so they cannot sit inside a
   phase gated on byte-identity. An earlier revision put them in phase 1 and
   then demanded that gate anyway — an unsatisfiable pairing that in practice
   gets waived, leaving the migration's largest refactor with no behaviour
   check at all. This phase carries its own gate: an enumerated diff against
   phase 1a, every line of which must be one of the three mandated changes.
2. **Add the modern reader.** `XCResultToolClient`, schema structs,
   `ModernResultReader`. Reachable only through the explicit override.
3. **Differential harness.** The allow-list and `DifferentialTests`. This is
   where the migration is actually proven; it is a deliverable, not a follow-up.
4. **Backend detection and CI leg.** `auto` selection, forced-`modern` CI job.
5. **`--json` on `ParsedResult`**, release notes for the breaking change.
6. **Remove XCResultKit** from `Package.swift` and `Package.resolved`, and
   delete `LegacyResultReader` — **only once Apple removes the legacy commands.**
   Not part of this issue's work; tracked separately so the differential keeps
   running for as long as it can.

## Scope

Out of scope, deliberately:

- Any change to `HTMLTemplates.swift` or the report's visual design. The
  redesign is a **sibling 4.0 workstream** that runs after this one, not a later
  release — see the note at the top. Holding the markup still is what makes the
  differential able to attribute a diff to the reader change.
- Giving `Expected Failure` its own `Status` case.
- Reconstructing lost fields by heuristic (file:line reparsing, activity
  durations inferred from sibling `startTime`s, attachment names recovered from
  child-activity titles).
- Raising the macOS 10.15 floor or the Swift 5.5 tools version.
- Multi-destination result bundles. `prepareTestResults.sh` boots one
  simulator, so no fixture exercises more than one destination. The modern
  reader emits one run per reported device, matching legacy's
  one-run-per-`ActionRecord`, but that mapping is written from the format and
  **not verified against a two-destination bundle**. The differential asserts
  run-count parity so a divergence fails loudly; that is the most the current
  fixtures allow, and the path should not be described as tested.
- Subprocess timeouts. Neither backend bounds how long `xcresulttool` may run;
  XCResultKit does not either, so this is not a regression. A hang would hang
  the tool. Worth its own issue rather than being folded in here.
- Build-results, code-coverage, and insights subcommands of the new format —
  the report does not surface them. `ResultFile.getCodeCoverage()` is dead code
  today (defined, never called) and is deleted rather than ported.

## Risks

| Risk | Handling |
| --- | --- |
| Apple removes legacy before the differential lands | Phase 3 is a deliverable of this issue, not a follow-up. The window is open now. |
| New-format schema changes under us | `XCResultToolClient` pins `--schema-version` explicitly and fails loudly on an unknown version rather than mis-decoding. |
| Faults fire on format limitations → universal exit 3 | Called out above; fails loudly on the first modern test run, not silently in the field. |
| Multi-repetition status regresses `.mixed` → `.success` | Covered by `RetryResults` and by the identifier→status set assertion. |
| The diff allow-list becomes a rug to sweep regressions under | Entries are explicit and must each name a known loss; entries that stop appearing fail the build. |
| Normalizer written for UUIDs silently matches nothing after #430 | The cross-backend differential must target `[0-9a-f]{32}`. A no-op normalizer fails loudly (identifiers differ on every run), not silently, but the cause is easy to misdiagnose. |
| Redesign lands concurrently and the differential can no longer attribute a diff | Templates are frozen for the whole of this work; the redesign is sequenced after phase 3. |
