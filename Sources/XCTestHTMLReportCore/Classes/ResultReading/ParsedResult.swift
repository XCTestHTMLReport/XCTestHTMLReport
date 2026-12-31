//
//  ParsedResult.swift
//  XCTestHTMLReportCore
//
//  Backend-neutral representation of one .xcresult bundle. Both the legacy
//  (XCResultKit) and modern (xcresulttool) readers produce this, and the
//  renderer consumes only this.
//
//  "Backend-neutral" is a constraint, not a description: a field only one
//  backend can populate does not belong here. Per-activity finish times,
//  activity types, and attachment UTIs were all removed for that reason (see
//  "Deciding the model before the port" in the design spec) — the legacy
//  backend stops rendering them too, so the two agree by construction rather
//  than by mask.
//
//  What remains optional is genuinely optional on both sides: a repetition
//  number a non-repeated test has no value for, a filename an anonymous
//  attachment never had. Their absence is never a Fault.
//

import Foundation

public struct ParsedResult {
    public let runs: [ParsedRun]
    /// When each test action in the bundle started and ended: the run's
    /// wall-clock time, as opposed to the sum of its tests' durations (#541).
    ///
    /// One per action, read from the action log on both backends: the
    /// section's `startTime`, and that plus its `duration`. That log is the
    /// one source the two formats were measured to store identically — same
    /// millisecond, same `Double` duration — on single-action, merged and
    /// multi-destination bundles. The two other candidates do not agree with
    /// each other: the `ActionRecord`'s `startedTime` is some milliseconds
    /// earlier than its log section's, and `get test-results summary`
    /// states the *first* action's span only, which on an
    /// `xcresulttool merge`d bundle halves the figure.
    ///
    /// Held per bundle, not per run, because the two backends cut a bundle
    /// into runs differently: legacy makes one run per action, modern one
    /// per destination, so two merged actions on the same simulator are two
    /// legacy runs and one modern run. The spans are the same set either way.
    ///
    /// `nil` when the backend could not supply them. That is not a fault —
    /// the tests are all there — and the header then states only the summed
    /// test time, labelled as such, rather than passing it off as a duration.
    public let actionSpans: [DateInterval]?

    public init(runs: [ParsedRun], actionSpans: [DateInterval]? = nil) {
        self.runs = runs
        self.actionSpans = actionSpans
    }
}

public struct ParsedRun {
    public let destination: ParsedDestination
    public let logReference: String?
    public let testables: [ParsedTestable]
}

public struct ParsedDestination {
    public let displayName: String
    public let deviceIdentifier: String
    public let modelName: String
    public let operatingSystemVersion: String
    /// What the tests ran as, which need not be what the device is: `x86_64`
    /// under Rosetta. `nil` or empty if the bundle does not say.
    public let architecture: String?
    /// What the tests ran as on a Mac. `nil` if the bundle does not say: see
    /// `TestLaunch.platform`.
    public let macPlatform: MacPlatform?

    init(
        displayName: String,
        deviceIdentifier: String,
        modelName: String,
        operatingSystemVersion: String,
        architecture: String? = nil,
        macPlatform: MacPlatform? = nil
    ) {
        self.displayName = displayName
        self.deviceIdentifier = deviceIdentifier
        self.modelName = modelName
        self.operatingSystemVersion = operatingSystemVersion
        self.architecture = architecture
        self.macPlatform = macPlatform
    }
}

/// One test target within a run — `ActionTestableSummary` on legacy, a
/// `UI test bundle` / `Unit test bundle` node on modern.
public struct ParsedTestable {
    public let targetName: String
    /// What sits directly under the target: suites, and Swift Testing tests
    /// declared outside any suite (#586).
    public let nodes: [ParsedNode]

    /// The top-level suites alone. A test outside a suite is only in `nodes`.
    public var groups: [ParsedGroup] {
        nodes.compactMap { node in
            guard case let .group(group) = node else {
                return nil
            }
            return group
        }
    }

    init(targetName: String, nodes: [ParsedNode]) {
        self.targetName = targetName
        self.nodes = nodes
    }

    init(targetName: String, groups: [ParsedGroup]) {
        self.init(targetName: targetName, nodes: groups.map { .group($0) })
    }
}

public indirect enum ParsedNode {
    case group(ParsedGroup)
    case testCase(ParsedTestCase)
}

public struct ParsedGroup {
    public let name: String
    public let identifier: String
    public let duration: TimeInterval
    public let children: [ParsedNode]
    /// True for a level Xcode adds around a target's suites, which names no
    /// suite: "Selected tests" / "All tests", and the test bundle inside it.
    /// The HTML report draws its children in its place (#267); `--json` and
    /// JUnit do not read this, so their output keeps every level.
    ///
    /// Each reader decides, because the name alone cannot: a Swift Testing
    /// suite may be displayed as "All tests" or "Fake.xctest", and the modern
    /// tree spells that exactly as legacy spells a wrapper.
    public let isWrapper: Bool

    init(
        name: String,
        identifier: String,
        duration: TimeInterval,
        children: [ParsedNode],
        isWrapper: Bool = false
    ) {
        self.name = name
        self.identifier = identifier
        self.duration = duration
        self.children = children
        self.isWrapper = isWrapper
    }
}

/// The truncation signal `Summary.validate()` reads (#478). It lives here, on
/// the shared model, rather than in either reader, so there is one
/// implementation rather than two to keep in step — the same argument
/// `ParsedActivity.interleavingFailureRows` makes for failure-row ordering.
///
/// One implementation is not by itself a guarantee that both backends behave
/// alike: shared code over unequal input still diverges, which is how the
/// withdrawn `emptyPlannedTestable` managed to fire on legacy only. What makes
/// this one agree is that the node it keys on was measured on both readers,
/// from the same bundle, and is re-measured on every toolchain by
/// `SystemFailureCanaryTests`.
extension ParsedGroup {
    /// The group Apple files host-app and system failures under.
    ///
    /// Not a heuristic reading of a message: it is the node's own name, and
    /// both formats spell it identically at the same position in the tree.
    /// Measured, not assumed — `prepareTestResults.sh` generates
    /// `CrashResults.xcresult` by trapping in the host app's
    /// `didFinishLaunchingWithOptions`, and both readers put out a group whose
    /// `name` and `identifier` are `System Failures`, directly under the
    /// testable.
    ///
    /// The group is the marker rather than its rows precisely because the rows
    /// are where the two backends stop agreeing: modern carries the crash row
    /// (`SampleApp (<pid>) encountered an error`, with the bootstrap failure as
    /// its failure activity), while XCResultKit drops it — the node is an
    /// `ActionTestSummary`, not one of the `ActionTestMetadata` entries
    /// `subtests` decodes — so legacy sees the bucket empty. Keying on the
    /// bucket makes the rule fire on both; keying on the row would have made it
    /// fire only on modern.
    ///
    /// Two consequences of keying on a display name, both accepted knowingly:
    ///
    /// - **A rename disarms the rule silently.** The bucket is a plain test
    ///   suite on both surfaces — modern's node is
    ///   `{"name": "System Failures", "nodeType": "Test Suite"}`, legacy's an
    ///   ordinary `ActionTestSummaryGroup` — so nothing structural
    ///   distinguishes it from a user's own suite, and there is no other
    ///   surface to detect it on today. If Apple renames it, healthy fixtures
    ///   go on passing and nothing reddens. That is what
    ///   `SystemFailureCanaryTests` is for: it asserts a freshly generated
    ///   crash bundle still contains this literal, on both readers, so the
    ///   rename fails the suite on the toolchain that introduces it — and the
    ///   `toolchain-drift` preview leg reaches that toolchain before a release
    ///   does. The literal appears in no binary and no `.strings` table under
    ///   `Xcode.app`; it is written into the bundle at run time, which is weak
    ///   evidence it is not localized, and no evidence at all that it is
    ///   permanent.
    /// - **A user suite named `System Failures` faults.** Contrived, and it
    ///   costs that user one `--lenient` run, which is the cheaper side of the
    ///   trade against missing a real crash.
    static let systemFailureName = "System Failures"

    /// Every test row in this group's subtree, at any depth.
    var allTestCases: [ParsedTestCase] {
        children.flatMap { child -> [ParsedTestCase] in
            switch child {
            case let .testCase(testCase):
                return [testCase]
            case let .group(group):
                return group.allTestCases
            }
        }
    }

    /// Every `System Failures` group in this subtree, including this one.
    ///
    /// Recursive, though both backends put the bucket directly under the
    /// testable today: the name is Apple's, so a nested one is still a system
    /// failure, and for a fault whose whole job is catching a run that stopped
    /// early, missing a relocated bucket is the worse way to be wrong.
    var systemFailureGroups: [ParsedGroup] {
        let nested = children
            .compactMap { child -> ParsedGroup? in
                guard case let .group(group) = child else {
                    return nil
                }
                return group
            }
            .flatMap(\.systemFailureGroups)
        return (name == Self.systemFailureName ? [self] : []) + nested
    }
}

extension ParsedTestable {
    var systemFailureGroups: [ParsedGroup] {
        groups.flatMap(\.systemFailureGroups)
    }
}

/// A test method. Carries one entry per repetition; a non-repeated test has
/// exactly one.
public struct ParsedTestCase {
    public let name: String
    public let identifier: String
    /// Swift Testing `@Test(arguments:)` values, from the modern format's
    /// `Arguments` nodes. Empty on legacy, which has no counterpart, and empty
    /// for non-parameterized tests.
    ///
    /// Present now rather than later because it is *inside* the tree: adding
    /// the slot afterwards means reshaping the port and every reader with it.
    /// Not yet exercised by any fixture — see Task 8 of the migration plan.
    public let arguments: [String]
    /// How many times the run actually executed this test (#439, A3b).
    ///
    /// Xcode's own toolbar states 21 tests and 23 *runs* on `TestResults`, and
    /// the two differ for exactly one reason here: `parameterizedAddition`
    /// executed once per argument set. `iterations` cannot carry that number —
    /// both readers deliberately collapse argument executions into one row, so
    /// a parameterized case has one iteration on either backend — and
    /// `arguments` cannot either, because only the modern format names the
    /// values.
    ///
    /// What *both* formats carry is the count, and this is where it lands:
    ///
    /// - legacy: the number of sibling metadata entries sharing the identifier,
    ///   taken before `mergingArgumentExecutions` folds them;
    /// - modern: the number of `Repetition` nodes, of the test or of each of its
    ///   arguments, and of `Arguments` nodes without any.
    ///
    /// So this converges the readers rather than reading something new: the
    /// fact was in both bundles and one of them was throwing it away.
    /// `DifferentialTests.testExecutionCountsAgreeAcrossBackends` is what holds
    /// them equal, and `1` is the floor — a test that ran once.
    public let executionCount: Int
    public let iterations: [ParsedIteration]
    /// In how many configurations of its test plan the test ran. Only the modern
    /// reader has more than one: legacy lists the test once for each. Internal,
    /// and not in `--json`.
    var configurationCount = 1
    /// The configurations in which a retry run went on after a pass, by name, with
    /// `nil` for the only one. Set by the modern reader, which knows the other
    /// tests; see `relaunchedConfigurations(in:)`. Internal, and not in `--json`.
    var relaunchedConfigurations: Set<String?> = []
}

/// The configuration of a test plan that an attempt ran in.
struct ParsedConfiguration {
    /// Its position among the test's configurations. Two can share a name.
    let index: Int
    let name: String
}

/// Test outcome, in neither backend's spelling.
///
/// Legacy says `Success`/`Failure`; modern says `Passed`/`Failed`. Carrying
/// either as a raw string would force the other reader to emit words it never
/// saw. Each reader maps into this; the spec's status table defines both
/// mappings.
public enum ParsedStatus: Equatable {
    case passed
    case failed
    case skipped
    case expectedFailure
    case unknown

    /// The one status of a test whose arguments ran once each, for both readers.
    ///
    /// A failure counts first, then a skip, so that the report does not say a
    /// test passed if some of its arguments were cancelled. A known issue of one
    /// argument leaves the test passed, as in Xcode.
    static func ofArguments(_ statuses: [ParsedStatus]) -> ParsedStatus {
        let all = Set(statuses)
        guard all.count > 1 else {
            return all.first ?? .unknown
        }
        return [.failed, .skipped, .unknown].first(where: all.contains) ?? .passed
    }
}

public struct ParsedIteration {
    /// 1-based. `nil` when the backend reports no repetition information.
    public let iterationNumber: Int?
    public let status: ParsedStatus
    public let duration: TimeInterval
    /// The timeline `--json` and JUnit write: every failure row at the top
    /// level, placed by `ParsedActivity.interleavingFailureRows`. Both are
    /// published output, so this list keeps that shape although the bundle
    /// says more — see `steps`.
    ///
    /// An iteration can hold several runs, one for each argument or test plan
    /// configuration. They follow one another, and only the rows within a run
    /// are ordered by `start`.
    public let activities: [ParsedActivity]
    /// The same rows as the HTML report draws them: each failure inside the
    /// step it was recorded in, as Xcode shows it (#323). A failure the bundle
    /// ties to no step is at the top level, exactly where `activities` has it.
    public let steps: [ParsedActivity]
    /// The reasons given to `XCTExpectFailure` and `withKnownIssue` for what
    /// failed as expected (#695), in the order it happened, each one once.
    ///
    /// They are neither failures nor steps, so no row of `activities` or `steps`
    /// stands for them. An iteration that holds several runs has those of them
    /// all, so it can have some although it passed.
    public let expectedFailureReasons: [String]
    /// Which argument set of a parameterized test this attempt ran. It is the
    /// same for all attempts of one, and means nothing else: each reader has its
    /// own. Internal, and not in `--json`: it is there to tell one argument's
    /// attempts from another's (#571).
    let argumentsID: String?
    /// True for every attempt, the first included, of a run that used
    /// `-retry-tests-on-failure`, the one kind of run in which a later attempt
    /// makes up for a failure (#592). False when the bundle does not say, so
    /// that a failure is counted rather than hidden. Internal, like
    /// `argumentsID`.
    let isFromRetryRun: Bool
    /// Set by the modern reader for a test that was repeated in several
    /// configurations. A retry in one of them does not make up for a failure in
    /// another (#619). Internal, like `argumentsID`.
    let configuration: ParsedConfiguration?
    /// Whether it recorded a Swift Testing warning. Set by the modern reader: Xcode
    /// 27.1 retries a test for that alone, though it passed. Not for an XCTest
    /// warning or a runtime issue of the system, unless the attempt has several,
    /// which cannot be told apart. Internal, like `argumentsID`.
    let hasWarning: Bool

    /// `steps` defaults to `activities`, which is right only for an iteration
    /// with no failure inside a step.
    init(
        iterationNumber: Int?,
        status: ParsedStatus,
        duration: TimeInterval,
        activities: [ParsedActivity],
        steps: [ParsedActivity]? = nil,
        expectedFailureReasons: [String] = [],
        argumentsID: String? = nil,
        isFromRetryRun: Bool = false,
        configuration: ParsedConfiguration? = nil,
        hasWarning: Bool = false
    ) {
        self.iterationNumber = iterationNumber
        self.status = status
        self.duration = duration
        self.activities = activities
        self.steps = steps ?? activities
        var known: Set<String> = []
        self.expectedFailureReasons = expectedFailureReasons.filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && known.insert($0).inserted
        }
        self.argumentsID = argumentsID
        self.isFromRetryRun = isFromRetryRun
        self.configuration = configuration
        self.hasWarning = hasWarning
    }
}

public struct ParsedActivity {
    public let title: String
    /// True when this row *is* the failure row itself — the assertion (or the
    /// appended failure message), not an activity that merely contains one.
    /// Legacy derives it from `activityType ==
    /// testAssertionFailure`; modern maps the tip of the
    /// `isAssociatedWithFailure` chain, because the new format flags every
    /// ancestor of a failure and the renderer already derives containment on
    /// its own (`Activity.hasFailingSubActivities`).
    ///
    /// This is all that survives of the legacy activity taxonomy. The other
    /// four states have no modern source, so they are out of the port rather
    /// than nil on one side of it.
    public let isFailure: Bool
    /// Start only. Modern publishes no finish time, so per-activity duration
    /// is not representable — and a fabricated `(0.00s)` is worse than none.
    public let start: Date?
    public let attachments: [ParsedAttachment]
    public let subActivities: [ParsedActivity]
    /// What a failure says beyond its message, such as the call stack of an
    /// uncaught exception (#656). Internal, and only in the HTML report.
    var details: String?
    /// What a failure row says, for the failure list of the HTML report (#718).
    /// Internal: the row is drawn and written all the same.
    var failureContent = FailureContent.message

    /// Set by the readers, because the title alone does not tell. If in doubt it is
    /// a message: to pass over one is worse than to quote a row that says little.
    enum FailureContent {
        case message
        /// The failure was recorded with an empty text. The title is blank, or only
        /// says where or of which type it was.
        case noText
        /// Why the test was skipped or cancelled. That is no failure, though both
        /// readers list it as one.
        case skipReason
    }

    /// `text` as the `details` of a failure, or `nil` if it adds nothing to the
    /// message. Xcode hands out the message itself for a long one.
    static func details(_ text: String?, besides message: String) -> String? {
        guard let text, text != message,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return nil
        }
        return text
    }

    /// Interleaves the failure rows of one run among its top-level activities.
    /// An iteration that holds several runs has them one after the other.
    ///
    /// One function, called by **both** readers, is what makes the two
    /// backends' failure-row placement agree by construction: legacy feeds it
    /// the separate `failureSummaries` list its format keeps (post-3.39
    /// xcresulttool no longer nests assertions inside activities), and the
    /// modern reader feeds it the failure tips it hoists out of its natively
    /// nested tree. Neither side may sort these rows independently.
    ///
    /// The order is **total** — `(start, kind, source index)`:
    ///  - `start`, with `nil` sorting *last* (`.distantFuture`): a row with no
    ///    timestamp is an unpositioned annotation (an appended failure
    ///    message, a skip notice) and belongs after the timeline, which is
    ///    where the modern reader's append path has always put it.
    ///  - on equal starts, activities precede failure rows — assertion
    ///    timestamps routinely equal their enclosing activity's start at the
    ///    format's millisecond granularity, so this tie is hit in practice,
    ///    not hypothetically.
    ///  - source index last, so the order is deterministic even for identical
    ///    rows. A non-total comparator here regressed once before (#443);
    ///    `PortRuleTests` pins totality directly.
    public static func interleavingFailureRows(
        activities: [ParsedActivity],
        failureRows: [ParsedActivity]
    ) -> [ParsedActivity] {
        struct Keyed {
            let start: Date
            let kind: Int
            let index: Int
            let row: ParsedActivity
        }
        let keyed = activities.enumerated().map {
            Keyed(
                start: $0.element.start ?? .distantFuture,
                kind: 0,
                index: $0.offset,
                row: $0.element
            )
        }
            + failureRows.enumerated().map {
                Keyed(
                    start: $0.element.start ?? .distantFuture,
                    kind: 1,
                    index: $0.offset,
                    row: $0.element
                )
            }
        return keyed
            .sorted { lhs, rhs in
                if lhs.start != rhs.start {
                    return lhs.start < rhs.start
                }
                if lhs.kind != rhs.kind {
                    return lhs.kind < rhs.kind
                }
                return lhs.index < rhs.index
            }
            .map(\.row)
    }

    /// A failure row and the step the bundle records it in.
    struct FailureRow {
        let row: ParsedActivity
        /// The step's position as an index per level; empty when the bundle
        /// ties the failure to no step.
        let step: [Int]
    }

    /// Puts each failure row inside the step it was recorded in (#323).
    ///
    /// Shared by both readers for the reason `interleavingFailureRows` is, and
    /// built on it, so a step orders its failures among its sub-steps exactly
    /// as the top level does. The step comes from an identifier or a nesting
    /// the bundle states, never from comparing times: steps collide at the
    /// format's millisecond granularity, and matching on them misplaced rows.
    static func nestingFailureRows(
        _ failureRows: [FailureRow], in steps: [ParsedActivity]
    ) -> [ParsedActivity] {
        func fill(_ steps: [ParsedActivity], at path: [Int]) -> [ParsedActivity] {
            let filled = steps.enumerated().map { index, step in
                ParsedActivity(
                    title: step.title,
                    isFailure: step.isFailure,
                    start: step.start,
                    attachments: step.attachments,
                    subActivities: fill(step.subActivities, at: path + [index]),
                    details: step.details,
                    failureContent: step.failureContent
                )
            }
            let rows = failureRows.filter { $0.step == path }.map(\.row)
            // A step with no failure of its own keeps its document order.
            return rows.isEmpty && !path.isEmpty
                ? filled
                : interleavingFailureRows(activities: filled, failureRows: rows)
        }
        return fill(steps, at: [])
    }
}

public struct ParsedAttachment {
    /// User-supplied name. `nil` on the modern backend, which exposes only the
    /// generated filename. One of the genuine remaining asymmetries.
    public let name: String?
    public let filename: String?
    /// Lowercased, without a leading dot. Both backends supply this: legacy
    /// maps its UTI down to an extension, modern reads it off the exported
    /// filename. `AttachmentType` needs no more than this to pick a template
    /// and a MIME type.
    public let filenameExtension: String?
    /// Opaque handle the backend's payload provider resolves to bytes.
    public let payloadReference: String?
    /// Whether the bundle says that the payload has no bytes, so that an empty
    /// file is all there is to export (#638).
    public var isEmpty = false

    /// The store id of a payload without bytes. The id of a payload is `0~` and
    /// the base64url BLAKE2b-512 of its bytes as stored, which may be compressed.
    /// Should an Xcode make its ids otherwise, an empty attachment is a fault.
    static let emptyPayloadID = "0~eGoC90IBWQPGxv2FJVLScpEvR0DhWEdhiobiF_cfVBnSXhAxr-"
        + "5YUxOJZESTTrBLkDpoWxRIt1XVb3Aa_pvizg=="

    /// The id of content without bytes that Xcode stored compressed: that of an
    /// empty zstd frame. Seen in many bundles, though never with an attachment.
    private static let compressedEmptyPayloadID = "0~dvXVJ2zzGOGW8kuYZHkyMCIVSklFfzFa"
        + "yvttIzE24eBEw7Svihv4n6Lg5as4cbdWskyAlmU8U4OXEszRGGirHA=="

    /// Whether the payload with this id had no bytes when it was stored. If one
    /// for which this is false is exported as an empty file, its bytes are lost.
    static func isEmptyPayload(id: String) -> Bool {
        id == emptyPayloadID || id == compressedEmptyPayloadID
    }

    /// The on-disk name an exported payload gets, derived from the payload's
    /// content-addressed store id — the one attachment identifier both formats
    /// share (legacy `payloadRef.id`, modern `payloadId` — the same CAS id).
    ///
    /// Naming exports after backend-native pretty names is what this replaces,
    /// and it broke two ways at once: legacy filenames embed a legacy-only
    /// uuid the modern format cannot see, and Xcode 26.2 gives every auto
    /// screen recording in a session one shared display name, so distinct
    /// payloads collapsed onto one path and concurrent copies raced on it
    /// (#449). A content-addressed name is unique per payload by construction,
    /// makes the export idempotent, and both backends produce it from shared
    /// data — filenames agree by construction rather than by mask.
    ///
    /// The id's alphabet is `0~` + base64url + `=` padding, all safe in a
    /// POSIX filename; `/` is replaced defensively in case a future tool
    /// switches to plain base64.
    public static func exportFileName(
        payloadId: String, filenameExtension: String?
    ) -> String {
        let stem = payloadId.replacingOccurrences(of: "/", with: "_")
        guard let ext = filenameExtension, !ext.isEmpty else {
            return stem
        }
        return "\(stem).\(ext)"
    }
}
