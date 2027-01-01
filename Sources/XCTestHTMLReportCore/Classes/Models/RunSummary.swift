//
//  RunSummary.swift
//  XCTestHTMLReport
//
//  The Xcode-native summary header (#439, redesign step A1): the outcome
//  ring, the per-device bars and the failure digest that sit above the tree.
//
//  Everything here is *derived* from the parsed runs, and the differential
//  allow-list is not grown. Three derivations, measured against all three
//  fixtures on both backends:
//
//  - **Counts.** `Status` partitions the leaf tests exactly (passed, failed,
//    skipped, mixed, expected failure, unknown sum to the total on every
//    fixture), and the differential already pins four of the six per run.
//    These are compared byte for byte across backends; nothing masks them.
//
//  - **Duration.** The run's wall-clock time (#541): the union of every
//    bundle's action spans, `ParsedResult.actionSpans`, which both readers
//    take from the same action-log sections. A union rather than a sum,
//    because destinations tested side by side overlap, and one bundle passed
//    twice should not add up to twice the time the run took; actions that
//    ran one after another — merged bundles, separate bundles — do add up.
//    Absent whenever any bundle lacks its spans, since a union over some of
//    them would understate the rest; the header then leaves Duration out
//    instead of guessing.
//
//    It is the whole action, not only the tests: installing and launching
//    the app, starting parallel-testing clones, collecting diagnostics after
//    a failure. So it is usually *more* than Test time, and it is the one
//    to compare with the `elapsed` xcodebuild prints.
//
//  - **Test time.** The sum of *leaf* test durations, never of groups: a
//    group's duration is itself the sum of its tests, so adding groups in
//    would count those tests again.
//
//    Summing leaves does not make the total backend-identical, and this file
//    does not pretend otherwise. A leaf the run repeated can differ by
//    microseconds, because the two formats measure and report the same
//    repetition independently — 144µs on `RetryTests/testRetryOnFailure()`
//    in one fixture generation, 0 in another, all of it in a single
//    repetition. The summing is already common to both readers, so there is
//    nothing to converge. The migration spec records it as a measured format
//    property under Verification. (A parameterized Swift Testing case used to
//    differ too, by far more: #477.)
//
//    Test time is what this header called Duration until #541. It is not
//    the time the run took: it leaves out everything around the tests, and
//    under parallel testing it adds up time the clones spent side by side,
//    so it can land on either side of the wall-clock figure. That is why it
//    is now labelled for what it measures and stated beside Duration, not in
//    place of it.
//
//    That difference is why the total is rendered `Test time (5.04s)` —
//    parenthesised, the shape in which the differential allows for rounding —
//    rather than in one that would be compared exactly and fail it
//    intermittently, whenever it happened to cross a rounding boundary. It
//    keeps that shape necessary for as long as a repeated test can land in a
//    report.
//
//  The header states how long the run took, not when it started. The start
//  is in `ParsedResult.actionSpans` now, but a date in the header would be the one
//  value that differs on every regeneration of a fixture, and nobody has
//  asked for it.
//
//  Duration is written in the same masked `(N.NNs)` shape as Test time. The
//  two backends read the same stored values, but each converts the start to
//  a `Date` its own way, and a value that lands on a rounding boundary must
//  not turn the differential red.
//

import Foundation

/// The header's whole view model: one ring, one row per run, one digest.
struct RunSummary {
    let tally: Tally
    /// One for each run, so a device that ran several times is here several
    /// times. `deviceCount` is how many devices these are.
    let devices: [DeviceRow]
    let deviceCount: Int
    let failures: [FailureRow]
    /// Wall-clock time: how long the run took. `nil` when a bundle did not
    /// supply its spans — see the note at the top of this file.
    let duration: TimeInterval?
    /// The sum of every test's own duration. Not how long the run took
    /// (#541): it leaves out everything around the tests, and under parallel
    /// testing it adds up time that overlapped.
    let testTime: TimeInterval
    /// The one glyph that speaks for the whole report, by the same rule
    /// `Summary` already applies to the title bar's icon: a failure anywhere
    /// wins, then a pass, then skipped. Recomputed here rather than threaded
    /// through a placeholder so this template renders standalone.
    let overallStatus: Status

    init(runs: [Run], actionSpans: [DateInterval]?) {
        tally = runs.map(\.tally).reduce(.empty, +)
        devices = runs.enumerated().map { DeviceRow(run: $1, ordinal: $0 + 1) }
        deviceCount = Self.deviceCount(of: runs)
        failures = runs.flatMap(\.failureRows)
        duration = actionSpans.flatMap(Self.wallClock(of:))
        testTime = runs.reduce(0) { $0 + $1.testTime }
        if runs.contains(where: { $0.status == .failure }) {
            overallStatus = .failure
        } else if runs.contains(where: { $0.status == .success }) {
            overallStatus = .success
        } else {
            overallStatus = .skipped
        }
    }
}

extension RunSummary {
    /// How many devices the runs were on, by the identifier in the bundle, which
    /// both readers read (#354). Not by name, which two simulators can share.
    ///
    /// Two Macs can share the identifier: GitHub gives every Intel macOS runner
    /// the same one. So the OS version has to be the same too.
    ///
    /// A bundle can lack the identifier. Nothing tells then whether two runs had
    /// the same device, so each counts as one.
    private static func deviceCount(of runs: [Run]) -> Int {
        let known = runs.map(\.runDestination.targetDevice).filter { !$0.identifier.isEmpty }
        return Set(known.map { [$0.identifier, $0.osVersion] }).count + runs.count - known.count
    }

    /// The length of the union of the spans, so overlapping time is counted
    /// once — destinations tested side by side, or the same bundle passed
    /// twice — while spans one after another add up. `nil` for no spans.
    static func wallClock(of spans: [DateInterval]) -> TimeInterval? {
        guard !spans.isEmpty else {
            return nil
        }
        let sorted = spans.sorted { $0.start < $1.start }
        var total: TimeInterval = 0
        var current = sorted[0]
        for span in sorted.dropFirst() {
            if span.start <= current.end {
                current = DateInterval(start: current.start, end: max(current.end, span.end))
            } else {
                total += current.duration
                current = span
            }
        }
        return total + current.duration
    }

    /// The report's spans so far, plus one more bundle's: all of them, or
    /// `nil` once any bundle could not supply its own. A Duration over some
    /// bundles would understate the run.
    static func combining(
        _ spans: [DateInterval]?, _ bundle: [DateInterval]?
    ) -> [DateInterval]? {
        guard let spans, let bundle else {
            return nil
        }
        return spans + bundle
    }

    /// How many tests landed in each terminal status.
    ///
    /// One field per `Status` case rather than a dictionary keyed by it: the
    /// ring, the legend and every device bar have to walk the buckets in the
    /// same order or the three readings of one run disagree, and a dictionary
    /// has no order to walk.
    struct Tally {
        var passed = 0
        var failed = 0
        var skipped = 0
        var mixed = 0
        var expectedFailure = 0
        var unknown = 0

        static let empty = Tally()

        var total: Int {
            passed + failed + skipped + mixed + expectedFailure + unknown
        }

        /// The buckets, in the fixed order every rendering of them uses, with
        /// the empty ones dropped.
        ///
        /// Dropped, not rendered as zeroes: Xcode's own summary names the
        /// outcomes a run produced, and a permanent "Mixed 0" row in a report
        /// that has never retried a test is noise. The ring is unaffected —
        /// a zero-count bucket draws a zero-length arc either way.
        var buckets: [Bucket] {
            [
                Bucket(status: .success, label: "Passed", count: passed),
                Bucket(status: .failure, label: "Failed", count: failed),
                Bucket(status: .skipped, label: "Skipped", count: skipped),
                Bucket(status: .mixed, label: "Mixed", count: mixed),
                Bucket(
                    status: .expectedFailure,
                    label: "Expected failures",
                    count: expectedFailure
                ),
                Bucket(status: .unknown, label: "Unknown", count: unknown),
            ].filter { $0.count > 0 }
        }

        init() {}

        init(tests: [Test]) {
            for test in tests {
                switch test.status {
                case .success: passed += 1
                case .failure: failed += 1
                case .skipped: skipped += 1
                case .mixed: mixed += 1
                case .expectedFailure: expectedFailure += 1
                case .unknown: unknown += 1
                }
            }
        }

        static func + (lhs: Tally, rhs: Tally) -> Tally {
            var sum = Tally()
            sum.passed = lhs.passed + rhs.passed
            sum.failed = lhs.failed + rhs.failed
            sum.skipped = lhs.skipped + rhs.skipped
            sum.mixed = lhs.mixed + rhs.mixed
            sum.expectedFailure = lhs.expectedFailure + rhs.expectedFailure
            sum.unknown = lhs.unknown + rhs.unknown
            return sum
        }
    }

    struct Bucket {
        let status: Status
        let label: String
        let count: Int

        /// How this bucket reads inside a sentence ("1 skipped, 2 expected
        /// failures"). Five of the six labels are participles and are already
        /// count-neutral; only the expected-failure one is a noun phrase and
        /// needs the number agreed with.
        var spoken: String {
            guard status == .expectedFailure else {
                return "\(count) \(label.lowercased())"
            }
            return count == 1 ? "1 expected failure" : "\(count) expected failures"
        }
    }

    /// One destination, as the device picker renders it (#439, A3a).
    ///
    /// A1 built this to draw a row in the summary band's "Devices &
    /// Configurations" card. A3a makes the same row the picker's option, which
    /// is the whole of the "one control, not two" decision: the thing that
    /// states a destination's pass/fail split and the thing that switches to
    /// it are now the same element, so they cannot disagree and neither has to
    /// be found twice.
    ///
    /// That costs three fields the card did not need — the element handle to
    /// switch to, the model to identify the destination by, and the run's own
    /// outcome for the glyph. All three come from the same `Run`; nothing new
    /// is read out of a bundle, so the differential is untouched.
    struct DeviceRow {
        let name: String
        let osVersion: String
        let model: String
        /// This run's 1-based position in the report.
        ///
        /// Rendered only when there is more than one run, and then only
        /// because a report can hold two runs whose destination fields are
        /// byte-for-byte equal: merging a bundle with itself, or two bundles
        /// recorded on one simulator, which is what `ReproducibilityTests`'
        /// duplicate-bundle case is built out of. Without it the picker offers
        /// two options a reader cannot tell apart whenever the tallies also
        /// match. The sidebar's answer was its `Identifier:` line, a path
        /// digest that differed per run and meant nothing; a position is the
        /// same fact in a form someone can act on.
        ///
        /// Derived from the run's index, not read from a bundle, so it agrees
        /// across backends by construction — the runs are built in argument
        /// order on both.
        let ordinal: Int
        /// The `IdentifierPath` digest that addresses this run's two per-view
        /// slices, `tests_<id>` and `logs_<id>`. Opaque by construction, which
        /// is what makes it safe to interpolate into the option's handler.
        let identifier: String
        let status: Status
        let tally: Tally

        init(run: Run, ordinal: Int) {
            name = run.runDestination.name
            osVersion = run.runDestination.targetDevice.osVersion
            model = run.runDestination.targetDevice.model
            identifier = run.runDestination.targetDevice.uniqueIdentifier
            status = run.status
            tally = run.tally
            self.ordinal = ordinal
        }
    }

    /// One line of the failure digest.
    struct FailureRow {
        /// The failing test's element id, which is what the digest's jump
        /// button hands back to the page. Path-derived like every other id
        /// (#430), so it is stable across renders and normalised away in the
        /// cross-backend differential.
        let uuid: String
        let testName: String
        /// The owning suite, taken from the *identifier* rather than from the
        /// parent group's title. The identifier is the one key the
        /// differential already pins as equal across backends
        /// (`testStatusesAndCountsMatchAcrossBackends`), whereas the legacy
        /// tree wraps every suite in "Selected tests" and "<target>.xctest"
        /// levels the modern tree does not have.
        let suiteName: String
        /// The title of the first failing activity in the first attempt that
        /// counts, which is the assertion message the tree shows on the red row.
        /// An attempt without a message is passed over. Empty when a test is failed
        /// but no attempt recorded one.
        let message: String
    }
}

extension Run {
    var tally: RunSummary.Tally {
        RunSummary.Tally(tests: allTests)
    }

    /// The sum of this run's test durations: time the tests account for, not
    /// time the run took (#541).
    ///
    /// Leaves only — see the note at the top of this file. `allTests` already
    /// flattens the tree to its leaves, so a group's own duration is never
    /// added on top of the cases it contains, and the modern format's null
    /// suite durations cannot reach the total.
    var testTime: TimeInterval {
        allTests.reduce(0) { $0 + $1.duration }
    }

    var failureRows: [RunSummary.FailureRow] {
        allTests
            .filter { $0.status == .failure }
            .map { test in
                RunSummary.FailureRow(
                    uuid: test.uuid,
                    testName: test.title,
                    suiteName: Self.suiteName(of: test.identifier),
                    message: Self.firstFailureMessage(of: test) ?? ""
                )
            }
    }

    /// `FirstSuite/testTwo()` → `FirstSuite`; a bare identifier → nothing.
    private static func suiteName(of identifier: String) -> String {
        let components = identifier.split(separator: "/")
        guard components.count > 1 else {
            return ""
        }
        return String(components[components.count - 2])
    }

    /// The assertion message the tree's red row carries, for the digest.
    ///
    /// Only `TestCase` holds iterations, and only iterations hold activities;
    /// `allTests` yields leaves, so anything that is not a `TestCase` — an
    /// empty group counted as a leaf — simply has no message.
    ///
    /// The attempts JUnit writes as a `<failure>` come first, so both reports
    /// name the same one (#718). If none of those has a message, that of another
    /// failed attempt says more than nothing, and so does the place of a failure
    /// that was recorded with an empty text. The reason of a skip is no failure.
    private static func firstFailureMessage(of test: Test) -> String? {
        guard let testCase = test as? TestCase else {
            return nil
        }
        let standing = testCase.standingFailures.sorted().map { testCase.iterations[$0] }
        let failed = testCase.iterations.filter { $0.status == .failure }
        let rows = (standing + failed).flatMap { failures(in: $0.activities) }
            .filter { !$0.title.isBlank && $0.failureContent != .skipReason }
        return (rows.first { $0.failureContent == .message } ?? rows.first)?.title
    }

    /// Pre-order, so the message is the first failure the tree shows rather
    /// than whichever one a breadth-first walk happened to reach first.
    ///
    /// Not `Activity.failingActivityRecursive`: that returns the outermost
    /// activity *containing* a failure, whose title is the step's name
    /// ("Set Up"), not the assertion text.
    private static func failures(in activities: [Activity]) -> [Activity] {
        activities.flatMap { ($0.isFailure ? [$0] : []) + failures(in: $0.subActivities) }
    }
}
