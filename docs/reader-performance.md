# Reader performance

What actually costs time when generating a report, measured rather than
reasoned about. Written because #237 asked two questions — "is tens of minutes
to an hour expected for ~400 MB of results?" and "what aspects of the process
are slowest?" — that nothing in the repository could answer.

**Re-measure before citing.** These numbers are one machine, one toolchain, and
synthetic bundles. They are recorded to establish *shape* — what scales with
what — not as a benchmark to defend.

Sweeps measured 2026-08-16, call-level breakdowns and bundle inspection
2026-08-17, on an Apple M1 Max (10 cores), macOS 15.6, Xcode 26.2, xcresulttool
24514, bundle format 3.56, against `xchtmlreport` at
[`bbea314`](https://github.com/XCTestHTMLReport/XCTestHTMLReport/commit/bbea314).

## Summary

A test case costs ~110–115 ms on *both* readers. An attachment costs ~2 ms on
modern and ~28 ms on legacy — and that difference changes which axis dominates,
so the two readers need separate statements:

- **Modern: test count dominates, attachment volume is nearly free.** 1,000
  tests against 2,500 attachments is 23× (115.2s vs 5.0s).
- **Legacy: both cost real time.** The same comparison is only 1.6× (110.0s vs
  69.5s). 2,500 attachments take 69.5 seconds, so "attachments barely matter"
  is a modern-reader claim, not a universal one.

Rendering and memory were not primary bottlenecks at any size tested.

**Those per-test costs are serial costs.** The sweeps were measured while the
readers issued one subprocess at a time. Since #162 they overlap, and a
1,500-test bundle went from ~165 s to 7–12 s — see "The per-test reads run
concurrently again" below. The sweep tables are kept as measured, because they
still show what scales with what, but their wall-clock numbers no longer
describe `main`.

## The per-test reads run concurrently again (#162)

3.0.0 read concurrently. Its per-test `getActionTestSummary` call lived in
`Iteration.init`, which was built inside the `cpuCount * 2` `OperationQueue`s
in `Test.swift` and `Run.swift`, so the reads overlapped. The 4.0 reader
rewrite (#443) moved every read into the readers, ahead of model building,
where a synchronous tree walk issued them one at a time. The queues survived
the move but now wrapped only the rendering of data that had already been read.
So lead 3 below was not headroom when it was written: it was a regression
against the last release. Every measurement in this document compared `main`
with `main`, which is why none of them showed it
([learning](learnings/benchmark-against-the-last-release.md)).

Both readers now walk the tree twice. The first walk records which tests it
visits. The reads then run through `Array.concurrentMap` at 3.0.0's
`cpuCount * 2` width, capped at 20, and the second walk places the results in
visit order. Both walks run the same code, so they cannot disagree about the
order. The modern reader records each read's faults in a collector of its own
and replays them in walk order, so the CLI lists faults in the same order on
every run.

**The cap, and a deadlock it is not the fix for.** Uncapped, a Mac with 32 or
more CPUs ran 64 reads at once and the modern reader hung for good.
`XCResultToolClient.execute` blocked each calling thread until a stderr drain
it had queued on `DispatchQueue.global()` finished. GCD's worker pool holds 64
threads, so once 64 callers were blocked no thread was left to run a drain.
A probe of the production path passed at width 63 and hung at 64 every time.
Legacy was unaffected, because XCResultKit never waits on GCD. The fix is in
`execute`: the stderr drain now runs on a dedicated `Thread`, so a call never
depends on a free pool thread, and `SubprocessPoolExhaustionTests` runs 256
calls at width 96 to pin it. The cap is separate, and is there because width
past ~20 buys nothing. In the reviewer's measurements, 400 reads took
3.06 / 1.95 / 1.61 / 1.67 / 1.46 / 1.50 s at widths 4 / 8 / 12 / 16 / 20 / 32
on this 10-core machine. After the fix, the same 400 reads on the 1,500-test
bundle took 1.86 s at width 20, 1.58 s at 64 and 1.57 s at 128. 20 is also
the width every measurement below was taken at.

The fix costs nothing measurable. On the 1,500-test bundle, alternated three
times with the previous head at load averages of 50–80, legacy took
11.9–14.3 s against 12.4–13.9 s and modern 7.3–9.0 s against 7.5–7.9 s. All
outputs were byte-identical to `main`.

Measured 2026-11-25 on an Apple M1 Max (10 cores), macOS 27.2, Xcode 26.2, on
one warmed bundle of 1,500 tests (150 classes of 10, each with an activity and
an attachment, run with parallel testing), the same bundle as the #162
reproduction. Each figure is one invocation, and the builds were alternated
back to back. Before is `main` at `5bba74c`; after is the same commit with this
change. The reports were byte-identical between the two builds in every pair
(HTML, JUnit and JSON):

| reader | before (`main`) | after | user+sys before → after |
| --- | ---: | ---: | ---: |
| legacy (`auto` resolves here) | 165.3 / 169.1 / 168.8 s | **11.7 / 11.7 / 11.7 s** | 83–86 s → 74–75 s |
| modern | 163.3 / 163.7 / 164.3 s | **7.3 / 7.4 / 7.4 s** | 52–53 s → 42 s |

Against 3.0.0 (`69b32fe`), on a copy of the same bundle, with the flags the
#162 reproduction used (`-j`, linking mode). 3.0.0 runs without `--json`.
Its JSON output costs it about 330 s of its own on this bundle (348 s per run
with `--json`, 20 s without), which would measure something other than
reading.

| run | 3.0.0 | after, legacy | after, modern |
| --- | ---: | ---: | ---: |
| alternated back to back, `-j` only, 1-min load 62–81 | 20.1 s | 12.1 s | 7.7 s |
| quiet machine, separate runs | 20 s, 25 s (timed to the second) | 11.4–11.7 s (×8) | 7.2–7.4 s (×6) |

The quiet-machine "after" runs also passed `--json`, so they include its cost,
which was not measured separately. Two more alternated rounds ran
at load averages of 170–400 and are left out of both tables. They kept the same
order (3.0.0 42.1 s and 73.4 s; after legacy 19.1 s and 15.1 s; after modern
10.0 s and 7.7 s), but they say nothing about magnitude.

Small bundles gain as well. On the 21-test `TestResults` fixture (five runs
each, `-j`, identical HTML), legacy went from a median of 3.44 s to 1.08 s and
modern from 3.01 s to 0.66 s.

So `main` is now faster than 3.0.0 on both readers, not just back to its speed.
Why it is faster was not investigated. Leads 1 and 2 cover only the modern
reader, and legacy is also faster than 3.0.0, so they cannot be the whole
answer.

## Method

Bundles were generated by a throwaway `XCTestCase` in the sample app's UI test
target that emits a controlled number of tests and attachments, then deleted.
It is not committed: it exists only to make bundles, and a 400 MB fixture must
never enter the repository or its history.

Two details matter if you reproduce this:

- **Payloads must be unique.** `.xcresult` is content-addressed, so
  byte-identical attachments collapse into a single stored object. Attaching
  the same 160 KB buffer 2,500 times produces a small bundle and one export —
  measuring nothing. Stamp each payload with its index.
- **Payloads must be incompressible.** Random bytes, or the bundle will not
  reach the size you asked for.

Timings come from `/usr/bin/time -l` for wall clock and peak RSS, and from
`xchtmlreport --progress` for the per-phase split.

## Sweep 1 — attachment count (1 test, 160 KB each)

| attachments | bundle | modern | legacy | legacy per attachment |
| ---: | ---: | ---: | ---: | ---: |
| 250 | 40 MB | 1.0s | 8.3s | 33 ms |
| 1,000 | 161 MB | 2.3s | 28.1s | 28 ms |
| 2,500 | **401 MB** | **5.0s** | **69.5s** | 28 ms |

Both readers are approximately linear in attachment count over the measured
range. Modern is ~14× faster because `ModernPayloadStore.ensureExported` runs
**one** bulk `export attachments` for the whole bundle, where the legacy path
exports one payload per attachment through XCResultKit, each its own `xcrun`
process.

At the scale #237 describes — 401 MB, 2,500 attachments — the modern reader
takes five seconds, so attachment volume alone does not produce a slow run
*there*. On legacy the same bundle costs 69.5 seconds, which is not nothing.

## Sweep 2 — test count (1 activity + 2 attachments each, 40 KB)

| tests | bundle | modern | legacy | per test |
| ---: | ---: | ---: | ---: | ---: |
| 100 | 9.6 MB | 11.6s | 11.1s | ~115 ms |
| 400 | 38 MB | 45.6s | 44.0s | ~114 ms |
| 1,000 | 95 MB | **115.2s** | **110.0s** | ~115 ms |

Approximately linear in test count over the measured range, and **the modern
reader is no faster than legacy** in these fixtures. On modern this is the axis
that matters — 1,000 tests cost ~23× what 2,500 attachments do — while on
legacy the two are within 1.6× of each other and both are expensive.

## Root cause

At least one `xcresulttool` subprocess per test case, on both readers — and
more than one where a test repeated, as the subsection below shows.
`ModernResultReader.swift` says so where it happens:

> One `activities` subprocess per exact test-case id — suite and bundle ids are
> rejected by the tool, so there is nothing to batch.

Legacy reaches the same shape through `getActionTestSummary(id:)` per test.

The cost is largely process overhead, not work. At 1,000 tests the modern
reader spent `real 115s / user 31s / sys 10s` — roughly **74 seconds waiting on
subprocesses**.

Against the 16-test `TestResults` fixture, one `activities` call breaks down
roughly as (n=20, warm):

| | |
| --- | ---: |
| `xcrun` wrapper process | ~7 ms |
| `xcresulttool` binary startup (`version`, no bundle) | ~9 ms |
| opening the bundle, querying, serialising JSON | ~12 ms |
| **total via `xcrun`** | **~35 ms** |

An earlier draft of this document quoted 64 ms from a single cold sample; the
figures here are twenty warm iterations and supersede it.

**Treat this as a lower bound, not the cost of a call in a real run.** Removing
two such calls from `RetryResults` saved 198 ms end to end — about 3× what this
table predicts (see lead 2, where the discrepancy is documented and two
explanations were tested and refuted). This is also a small bundle, and the
sweeps imply per-call cost grows with bundle size, which a 21-test fixture
cannot show. Do not extrapolate the ~35 ms to the 115 ms seen at scale in either
direction.

### The same document is fetched more than once

`parseTestCase` calls `activities(for:iteration:)` once per repetition with the
**same identifier**, and each call spawns a subprocess, fetches the whole
document, and keeps one `testRuns[index]`. Counted through a wrapping client:

| fixture | calls | unique ids |
| --- | ---: | ---: |
| `RetryResults` | 6 | 4 |
| `TestResults` | 16 | 16 |
| `SanityResults` | 1 | 1 |

So the spawn count is the *sum of repetitions*, not the *number of test cases*.
The sweeps above used no retries, which is why this never appeared in them —
and `-retry-tests-on-failure` is common in CI, so real runs land on the bad
side of it.

## Ruled out

- **Rendering.** 0.6s for 1,000 tests. `accumulateHTMLAsString` is superlinear
  in isolation (×1.91 → ×2.44 → ×2.81 across doublings, where ×4.0 would be
  quadratic) but never reaches a size where that matters.
- **Memory.** Peak RSS 203 MB at 1,000 tests, 160 MB at 2,500 attachments. The
  `-z` blow-up in #337 was a separate defect, fixed in 3.0 by
  [`183be4d`](https://github.com/XCTestHTMLReport/XCTestHTMLReport/commit/183be4d)
  and pinned by `DownsizeMemoryTests`.

## Leads

Four, ordered by what they cost to adopt. The first two remove work outright
and carry no architectural risk. The third overlaps work. The fourth replaces
the interface.

### 1. Stop routing every call through `xcrun`

`XCResultToolClient.execute` runs `/usr/bin/xcrun xcresulttool …`, so every
query pays for `xcrun` resolving the tool and exec'ing it — an entire extra
process, per test case:

| | |
| --- | ---: |
| `xcresulttool version`, invoked directly | 8.7 ms |
| `xcresulttool version`, via `xcrun` | 15.3 ms |
| one `activities` call, direct | 27.9 ms |
| one `activities` call, via `xcrun` | 34.9 ms |

About 7 ms per call — roughly 7 seconds at 1,000 tests — for nothing. Resolve
the path once with `xcrun --find xcresulttool` and invoke it directly, keeping
`xcrun` only as the fallback when the lookup fails. Resolution still goes
through `xcrun --find`, so `xcode-select` and `DEVELOPER_DIR` continue to
choose the toolchain.

Done. Measured against a build carrying lead 2 but *not* this change, so the
two are attributed separately (`--result-reader modern`, n=30, alternating
order, separate output directories, both builds verified to produce byte-
identical reports):

| fixture | via `xcrun` | direct | |
| --- | ---: | ---: | ---: |
| `TestResults` (21 tests) | 2,791 ms | 2,653 ms | **−138 ms (−4.9%)** |
| `RetryResults` (4 tests) | 1,167 ms | 1,166 ms | −1 ms, inside noise |

This one scales with the **total number of calls**, so it shows on the 21-test
fixture (138 ms ≈ 21 × 7 ms) and vanishes into noise on the 4-test one. Nothing
about it depends on repetitions.

### 2. Memoise the repeated activity fetches

See "The same document is fetched more than once" above. Fetching the document
once and indexing into it makes N repetitions cost one subprocess instead of N,
with no change to what is rendered.

Measured against a build carrying lead 1 but *not* this change, so the two are
attributed separately (n=30, alternating order, byte-identical reports):

| fixture | fetch per repetition | fetch once per test | |
| --- | ---: | ---: | ---: |
| `RetryResults` (2 of 4 tests repeated) | 1,163 ms | 964 ms | **−198 ms (−17.1%)** |
| `TestResults` (21 tests, none repeated) | 2,656 ms | 2,648 ms | −8 ms, inside noise |

The mirror of lead 1: this scales with the number of **repetitions**, not with
test count. `TestResults` gains nothing because nothing repeats there, and a run
without `-retry-tests-on-failure` gains nothing at all. The two leads cover
different axes, which is why both were worth taking.

**Unresolved, and worth knowing before projecting anything.** That 198 ms comes
from removing exactly two subprocess calls, which measure ~34 ms each when timed
standalone against the same bundle — so the in-process cost is roughly 3× what
an isolated measurement predicts. Two candidate explanations were tested and
both failed: the bundle is not read twice (one `read()` call site, one `Summary`
construction, and the query count was confirmed at 6→4 through a wrapping
client), and spawn cost does not scale with the parent's footprint (29.3 ms from
a ~30 MB parent against 30.3 ms from a ~330 MB one). No verified explanation.
Treat the per-call table under "Root cause" as a **lower bound** on what a call
costs inside a real run.

Done. Every query for a given test happens inside one `parseTestCase` call, so
the document is fetched once there and passed down to each repetition — a local,
not a cache. That matters for memory: a dictionary keyed by identifier would
have retained every test's document for the length of the whole read, which is
O(tests) where O(1) does the same job. At 1,000 tests that is ~1.5 MB of raw
JSON plus decoding overhead, against a 203 MB baseline — not alarming, but
unbounded growth bought nothing, and this is a tool with an out-of-memory bug in
its history (#337).

Measured at fixture scale the difference is **within noise** — peak RSS 24.8 MB
before, 24.9 MB with a cache, 25.2 MB with the local across 21 tests — so this
is a structural argument, not a demonstrated regression. Timing is unaffected:
the local keeps the whole saving (963 ms → 962 ms on `RetryResults`).

One decision it forced: a failed fetch used to record one fault per repetition
and now records one per test. The fault still reaches `summary.faults` and still
drives exit 3 — it is simply no longer counted once for every retry.

### Who leads 1 and 2 actually help, today

Both live on the modern path, and `--result-reader auto` — the default — still
**prefers the legacy reader** while the toolchain offers the `--legacy`
commands. Legacy does most of its work through the third-party XCResultKit
package, whose subprocesses neither lead touches; it reaches `XCResultToolClient`
only for the run log, so it gets a little of lead 1 and none of lead 2.

The wins are therefore real but largely banked against the future: they land in
full when Apple removes the legacy commands and `auto` resolves to modern, which
is the event #391 exists to prepare for. Anyone wanting them now can pass
`--result-reader modern`. This is also why the benchmark above specifies the
reader — measured on `auto`, it shows nothing.

### 3. Parallelise the per-test reads

Done in #162. See "The per-test reads run concurrently again" above for the
numbers, and for why this was a regression against 3.0.0 rather than headroom.

When this lead was written, the reads were independent subprocesses issued
serially inside `ModernResultReader.read()`, and likewise from
`LegacyResultReader.parseIteration`. `Run.swift` already ran the later
model-building phase concurrently at `cpuCount * 2`, but the reads came before
that phase and did not share it.

The shape followed from the code: the reads happen inside a synchronous
recursive tree walk, so they could not simply be wrapped. This lead proposed
fetching identifiers into a dictionary between two walks. The implementation
instead runs each test's whole parse concurrently and keeps the parsed rows in
visit order. A dictionary of fetched documents would have held every test's raw
`activities` document at once, which is the O(tests) retention lead 2 avoided.
The parsed rows are retained anyway, so keeping them costs nothing extra.

The warning this lead carried still holds for leads not yet taken: do not
estimate a saving from the per-call table under "Root cause". The concurrent
read saved ~157 s of ~165 s on 1,500 tests. No per-call arithmetic predicted
that; it had to be measured.

### 4. Read `database.sqlite3` directly

Every `.xcresult` that has been *read at least once* carries one (see "The
database is not shipped" below), holding a straightforward relational
schema — 40 tables including `TestCases`, `TestSuites`, `TestCaseRuns`,
`Activities`, `Attachments`, `TestIssues`, `ExpectedFailures`,
`RepetitionPolicies`, `RunDestinations`, `Devices` — with foreign keys and
indices. `Attachments` carries an `xcResultKitPayloadRefId` column. One query
returns every activity for every test, which is precisely what `xcresulttool`
refuses to batch (n=20, warm, 16-test fixture):

| | |
| --- | ---: |
| `xcresulttool … activities --test-id` for **one** test, direct | 27.6 ms |
| `sqlite3` CLI startup alone | 4.5 ms |
| one SQL query for **all 16** tests' activities + attachments | 5.0 ms |

The query itself is therefore about **0.5 ms for all 16 tests**; the rest is CLI
startup, which an in-process reader does not pay. This is the only lead that
*removes* the per-test term rather than dividing or overlapping it.

**It also recovers data the JSON interface drops.** Two fields the #391 design
recorded as unavoidable format losses are present and populated in the database:

| field | in modern JSON | in `database.sqlite3` |
| --- | --- | --- |
| `Activities.activityType` | absent | 88/88 populated, 5 distinct types |
| `Attachments.name` (user-supplied) | absent | 7/9 populated |

`activityType` matters beyond fidelity. One of its values is
`com.apple.dt.xctest.activity-type.attachmentContainer` — exactly the
"attachment shadow" rows that `parseActivity(pruning:)` currently identifies by
*heuristic* (childless, non-failure, `startTime` equal to an attachment's
timestamp). The database names them outright, so a heuristic the port had to
reverse-engineer becomes an explicit field.

**Column order is nondeterministic, so any reader must address columns by
name.** Every bundle Xcode 26.2 produces — including two from the same test run
— declares each table's columns in a *different* order, with identical column
sets. That is what a Swift dictionary's per-process iteration order does to
generated DDL. `SELECT *` plus positional indexing would work on the bundle it
was written against and silently mis-map fields on the next one.

Attachment payload bytes still live in the content-addressed `Data/` store, so
export would still go through `xcresulttool` — no loss, since the bulk export is
already a single invocation. That invocation is constant in *process count*, not
in work: sweep 1 shows the export phase growing with volume (0.4s → 1.0s → 2.2s
across 250 → 1,000 → 2,500 attachments).

This was never evaluated during the #391 migration. That design considered three
options — contribute upstream to XCResultKit, vendor it, or read the new
`xcresulttool` format directly — and all three assumed `xcresulttool` as the
interface.

## The integration surface

The obvious way to avoid per-test subprocesses without reimplementing anything
would be to link Apple's reader in-process. **There is nothing to link against.**

`xcresulttool` is a 19 MB self-contained Mach-O executable. `otool -L` lists
only system frameworks plus `libsqlite3.dylib`; there are no `.framework`
references and no `dlopen` strings, so nothing is loaded at runtime either.
Roughly 20,900 Swift symbols are statically bound into the binary, from modules
including:

```text
XCResultDataViews   XCResultTypesV3   XCResultStorage   XCSchemaSerialization
XCResultKit_CASDB   XCResultKit_NIOCore   XCResultKit_OpenAPIRuntime_XCRK
```

Three things follow:

- Apple's own framework family is called **XCResultKit** (unrelated to the
  third-party Swift package of the same name), it is not shipped as a library,
  and a Mach-O executable cannot be linked or `dlopen`ed. In-process use is not
  available at any risk level, only reimplementation.
- `libsqlite3` being its *only* non-system dependency shows `xcresulttool` uses
  sqlite. An earlier draft of this document read that as evidence the database
  *is* the storage engine rather than a cache. **That was wrong** — the linkage
  cannot distinguish the two, and the probe since established it is derived.
  See "The database is not shipped" below.
- `XCResultTypesV3` matches the bundle's `version.major = 3`, which suggests the
  stamped version tracks that types module.

The NIO/OpenAPI modules are suggestive of a server mode, but nothing supports
one: there are no route strings, no `--port`/`--host` options, and no hidden
subcommand. Most likely they are linked transitively and incompletely stripped.
Recorded so nobody re-derives it.

Batching is also not available at the CLI: `activities` accepts exactly one
`--test-id`, with no list, glob, or stdin form (`xcresulttool help get
test-results activities`).

## What a version gate could key on

The natural safety valve for lead 4 is a fast path that runs only on schema
versions we have validated, falling back to `xcresulttool` otherwise. The hard
part is that **the bundle does not identify what produced it**:

| candidate | finding |
| --- | --- |
| `PRAGMA user_version` | `0` — never set (all three fixtures) |
| `PRAGMA application_id` | `0` — never set |
| `PRAGMA schema_version` | `56` — SQLite's internal DDL-mutation counter, not a product version |
| `DeveloperTools` table | exists with `xcodeVersion`, `xcodeBuildVersion` — **0 rows**; `Actions.developerTools_fk` is NULL |
| `xcresulttool metadata get` | empty output |
| `Info.plist` `version` | `{major 3, minor 56}` — producer-written, but see below |

`Info.plist`'s 3.56 is the only producer-written stamp in the bundle, and it
travels with the bundle rather than describing the reading machine — which is
the property a gate needs, since the Xcode that produced a bundle and the one
reading it are frequently different. But `xcresulttool version` labels that same
number the *legacy commands format version*, and the legacy commands are being
removed.

Whether it bumps when the database schema changes is now **measured, and it
does** — see "What it found" below. What remains unconfirmed is what happens to
the stamp once Apple removes the legacy commands it is named after: it may keep
tracking the bundle format, freeze, or disappear. That is the open question a
gate built on it inherits, and the probe is the thing that would notice.

A schema fingerprint of the tables actually read is a possible second layer. It
must be computed from each table's *sorted* (column, type) pairs, never from the
DDL text or column order — see the nondeterminism note above, which makes the
naive version differ between two bundles from the same toolchain. Even done
correctly it is over-sensitive (an added index or an unread table trips it) and
under-sensitive (a change in what an existing column *means* leaves it
identical). Over-sensitivity is safe — it degrades to correct-but-slow — so it
composes as defence in depth, not as a gate on its own.

### The database is not shipped — it is built on first read

The first probe run ([32057054934](https://github.com/XCTestHTMLReport/XCTestHTMLReport/actions/runs/32057054934))
reported **no database on either leg**, against local bundles that plainly had
one. `Info.plist` read fine on both, so the paths were right.

The explanation is that `xcodebuild test` does not write `database.sqlite3` at
all. A bundle fresh off a test run contains only `Info.plist` and the
content-addressed `Data/` store. `xcresulttool` builds the database on its
**first read** of the bundle and leaves it behind. Demonstrated directly:

```text
after deleting database.sqlite3:            ABSENT
after `xcresulttool get test-results tests`: PRESENT
```

The rebuilt database carries an identical schema fingerprint
(`c4a11812ff3f…`), so it is deterministically derived from the CAS store. The
probe saw nothing because it inspected bundles nothing had read yet; local
bundles had been read dozens of times.

This changes lead 4 in three ways, none of them fatal but none of them small:

- **It is a cache, not the source of truth.** The `Data/` store is. A reader
  built on the database is reading Apple's derived index, which they are freer
  to change, relocate, or rebuild than a storage format — and there is no
  documented contract for either.
- **A reader cannot start from a fresh bundle.** It would have to invoke
  `xcresulttool` once to materialise the database, then query it. That is still
  a good trade — one subprocess for the whole run instead of one per test — but
  it means depending on an undocumented *side effect* of an unrelated command,
  which is a worse dependency than reading a file that is simply there.
- **The performance case survives.** One materialising call plus ~0.5 ms of SQL
  for every test still beats one ~35 ms subprocess per test at any realistic
  test count.

`--materialise` now reads each bundle once before inspecting it, and
`shippedWithBundle` records whether one was there beforehand, so the two facts
stay distinguishable.

### The probe

`scripts/capture_xcresult_schema.py` captures all of the above per bundle — the
version stamp, the storage backend, whether a database exists at all, the sorted
schema fingerprint, and whether `DeveloperTools` ever gets populated — and
`.github/workflows/xcresult-schema-probe.yml` runs it under two Xcode majors on
demand, writing the comparison to the job summary.

### What it found: a gate is available, conservatively

Three data points, each identical across all four fixtures of its toolchain
([run 32069604632](https://github.com/XCTestHTMLReport/XCTestHTMLReport/actions/runs/32069604632)
plus a local capture):

| toolchain | `Info.plist` version | schema | read tables |
| --- | --- | --- | --- |
| Xcode 16.4 | 3.53 | `3bb3535db5f7…` | `861814457df8…` |
| Xcode 26.2 | 3.56 | `c4a11812ff3f…` | `37e1edcd2861…` |
| Xcode 26.6 | **3.58** | `c4a11812ff3f…` | `37e1edcd2861…` |

**The schema really does drift, and it touches tables a reader would use.**
Between 16.4 and 26.6, four tables changed — two of them in the read set:

```text
Activities             +warningIDs
IssueTrackingMetadata  -comment  +matchIdentifier +title
TestIssues             -isTopLevelFailure  →  +isTopLevel
TestTags               -anchors -identifier
```

`TestIssues.isTopLevelFailure` being renamed to `isTopLevel` is the shape of
change that matters: a reader written against one major and run against the
other queries a column that no longer exists.

**The version stamp is a conservative proxy, which is the safe direction.** It
moved when the schema moved (3.53 → 3.56), and it also moved when the schema
did *not* (3.56 → 3.58, identical fingerprints). Over-sensitivity costs only
speed: a gate keyed on version rejects 3.58 as unfamiliar, falls back to
`xcresulttool`, and stays correct. Under-sensitivity would have been fatal, and
across these three points no version covers more than one schema.

Two caveats before anyone leans on it. Three data points across two majors is
not a guarantee that the stamp *always* moves first — it is evidence, and the
probe exists to keep testing it. And an allow-list gated this way needs
updating on close to every Xcode release, including the many where nothing
about the schema changed.

## Risk, for lead 4 only

The database is private and undocumented. Its failure mode is not a crash: it
is a report that looks fine and is wrong, which for a reporting tool is the
worst available outcome. Compare `XCResultToolClient`, which passes
`--schema-version 0.1.0` precisely so that "an Apple schema revision fails
loudly here rather than silently mis-decoding". The database offers no such
handshake.

Two things make this more tractable than it first appears, and an earlier draft
of this document under-weighted both:

- **A durable correctness oracle exists.** `DifferentialTests` currently compares
  the legacy and modern readers, which only works while both formats exist. A
  database reader would instead be differentially tested against the *modern*
  `xcresulttool` reader — a pairing that survives legacy removal indefinitely,
  provided the `xcresulttool` reader is kept as the reference implementation
  rather than replaced.
- **Drift is already detected automatically.** `toolchain-drift.yml` runs twice
  weekly against `macos-latest` *and* the Xcode preview image, regenerates
  every fixture from scratch, runs the full suite, and files an issue on
  failure. While the preview image holds a beta, that leg gives roughly two
  months of warning before a change reaches GA; once it holds the release, its
  failures are filed as regressions, and `test.yml` runs `main` on it as
  well, once a day if `main` changed.

What those do not cover: fixtures only exercise shapes the sample app produces,
so a schema change touching anything it never emits slips through; and between a
change shipping and CI catching it, users get wrong reports. The risk becomes
bounded and observable, not eliminated.

Any move here remains an architectural decision of the same weight as #391, not
an optimisation to slip in.
