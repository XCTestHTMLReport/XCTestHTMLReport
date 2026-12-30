//
//  ModernResultReader.swift
//  XCTestHTMLReportCore
//
//  Builds ParsedResult from `xcresulttool get test-results`.
//
//  The new tree omits the two wrapper levels legacy interposes
//  ("Selected tests" / "All tests", then "<target>.xctest"). We render the
//  natural flat tree rather than synthesising them: whether the wrapper is
//  "Selected tests" or "All tests" depends on run filtering, which the new
//  format does not expose, so one of the two labels would always be invented.
//

import Foundation

struct ModernResultReader: ResultReader {
    // MARK: Internal

    let client: XCResultToolInvoking
    let payloadStore: ModernPayloadStore?
    /// The collector `Summary.init` owns, so a fault recorded here reaches
    /// `summary.faults` and drives the CLI's exit-3 degradation path.
    let faultCollector: FaultCollector

    /// Modern vocabulary into the neutral enum — the mirror of
    /// `LegacyResultReader.status`. Neither reader emits the other's
    /// spelling; that was the point of the design spec's answer 5.
    ///
    /// The full `TestResult` enum is `Passed`, `Failed`, `Skipped`,
    /// `Expected Failure`, `unknown`, taken from
    /// `xcresulttool get test-results tests --schema`. No fixture produces
    /// `unknown`, so it is handled from the published schema rather than from
    /// observed data.
    static func status(_ result: String?) -> ParsedStatus {
        switch result {
        case "Passed": return .passed
        case "Failed": return .failed
        case "Skipped": return .skipped
        case "Expected Failure": return .expectedFailure
        default: return .unknown
        }
    }

    /// Swift Testing `@Test(arguments:)` values.
    ///
    /// `Arguments` is one of the documented `TestNodeType` values, and since
    /// the sample app gained a parameterized `@Test` it is also exercised by
    /// the `TestResults` fixture: one child node per argument set, whose
    /// `name` is the argument's value.
    ///
    /// Each configuration of a test plan lists them again. One that all of
    /// them have is one argument.
    static func arguments(of node: TestNode) -> [String] {
        let configurations = configurations(of: node)
        guard configurations.isEmpty else {
            var names: [String] = []
            var counts: [String: Int] = [:]
            for configuration in configurations {
                var ownCounts: [String: Int] = [:]
                for name in arguments(of: configuration) {
                    ownCounts[name, default: 0] += 1
                    if ownCounts[name, default: 0] > counts[name, default: 0] {
                        counts[name, default: 0] += 1
                        names.append(name)
                    }
                }
            }
            return names
        }
        return (node.children ?? [])
            .filter { $0.nodeType == "Arguments" }
            .compactMap(\.name)
    }

    /// How long a parameterized test's argument runs took together, or `nil`
    /// where the document times none of them.
    ///
    /// The test's own `durationInSeconds` is their average (#477), so a test
    /// with three argument sets would show a third of the time legacy adds up.
    /// An argument set that ran more than once — retried, or in a merged
    /// bundle — has no duration itself, only its `Repetition` children have.
    static func argumentsDuration(of node: TestNode) -> TimeInterval? {
        let durations = (node.children ?? [])
            .filter { $0.nodeType == "Arguments" }
            .flatMap(runNodes)
            .compactMap(\.durationInSeconds)
        return durations.isEmpty ? nil : durations.reduce(0, +)
    }

    func read() -> ParsedResult? {
        do {
            let tests = try markingKnownIssues(in: client.json(
                ["get", "test-results", "tests"], as: TestResultsTests.self
            ))

            // A decodable document that yields no destinations is a failed
            // read, not an empty result. Returning `ParsedResult(runs: [])`
            // here would satisfy `Summary.init`'s `guard let`, record no
            // fault, and let `--lenient` write an empty report and exit 0 —
            // where legacy's equivalent failure records
            // `.missingInvocationRecord` and reaches exit 3. Returning nil
            // routes it to the same fault.
            //
            // The general rule, which every reader follows: a structurally
            // empty but successfully decoded read is a failure. Decoding
            // succeeding is not evidence that the bundle had content.
            let devices = Self.devices(of: tests)
            guard !devices.isEmpty else {
                Logger.warning("No destinations reported for \(client.bundleDescription)")
                return nil
            }

            let isComplete = recordMissingTests(from: tests)
            recordUnknownResults(in: tests)
            let actions = readActionLog()
            recordMacCatalystBesideMacOS(in: actions, on: devices)

            // Two passes over the same walk, so the per-test reads can
            // overlap (#162). Each test case costs one `activities`
            // subprocess, and those are independent; issued one at a time
            // from inside the walk they left a 1,500-test run 8× slower than
            // 3.0.0, which read them concurrently. The first pass only records
            // which test nodes the walk visits, in visit order; the reads then
            // run concurrently; the second pass is the same walk consuming the
            // results in that order. Both passes run `runs(on:from:testCase:)`,
            // so they cannot disagree about the order.
            var visited: [TestNode] = []
            let unread = runs(on: devices, from: tests) { node in
                visited.append(node)
                return Self.unreadTestCase
            }
            let shared = Self.sharedIdentifiers(in: visited)
            let read = visited.concurrentMap { node in
                readIsolated(node, testID: Self.testID(of: node, sharedIdentifiers: shared))
            }
            let relaunched = Self.relaunchedConfigurations(
                of: read.map(\.0), nodes: visited, in: unread,
                actions: isComplete && Self.isOfOnePlan(tests, actions) ? actions : []
            )
            var cursor = zip(read, relaunched).makeIterator()
            let macPlatforms = Self.macPlatforms(in: actions)
            return ParsedResult(runs: runs(on: devices, macPlatforms, from: tests) { _ in
                // The second walk visits exactly what the first did, so the
                // fallback is unreachable; it exists so a divergence renders
                // an empty row instead of crashing the tool.
                guard case ((var testCase, let faults), let relaunched)? = cursor.next() else {
                    return Self.unreadTestCase
                }
                // Replayed in walk order, so the faults a read records are
                // listed in the same order whatever order the reads finished.
                for fault in faults {
                    faultCollector.record(fault.kind, fault.detail)
                }
                testCase?.relaunchedConfigurations = relaunched
                return testCase
            }, actionSpans: Self.spans(of: actions))
        } catch {
            Logger.warning("Modern reader failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: Private

    /// The section of each test action in the action log, or none if it cannot be
    /// read.
    ///
    /// The log has two shapes, measured on Xcode 27.1. A one-action bundle's
    /// root *is* the action ("Test MainScheme", with a `startTime`). A bundle
    /// of several — merged, or several destinations — wraps them in an
    /// "Action Log" root that has no `startTime`, one subsection per action.
    /// Taking the subsections of the first shape would read the action's own
    /// steps ("Launch actions") instead, some milliseconds short.
    ///
    /// One subprocess per bundle, and no fault on failure: rendering reads this
    /// log again and records `.logExportFailed` there if it is unreadable.
    private func readActionLog() -> [LogSection] {
        guard
            let log = try? client.json(
                ["get", "log", "--type", "action"], as: LogSection.self
            )
        else {
            return []
        }
        return log.startTime != nil ? [log] : (log.subsections ?? [])
    }

    /// One span per test action (#541), all or nothing, as on legacy. That reads
    /// the same sections out of each action's own log, so the two agree by
    /// construction — see `ParsedResult.actionSpans` for why not
    /// `get test-results summary`.
    private static func spans(of actions: [LogSection]) -> [DateInterval]? {
        guard !actions.isEmpty else {
            return nil
        }
        var spans: [DateInterval] = []
        for action in actions {
            guard
                let start = action.startTime,
                let duration = action.duration,
                duration >= 0
            else {
                return nil
            }
            spans.append(DateInterval(
                start: Date(timeIntervalSince1970: start), duration: duration
            ))
        }
        return spans
    }

    /// Stands in for a test case the first walk has not read yet. Never
    /// reaches a report: the first walk's output is discarded.
    private static let unreadTestCase = ParsedTestCase(
        name: "", identifier: "", arguments: [], executionCount: 0, iterations: []
    )

    /// `parseTestCase`, safe to run concurrently with other test cases.
    ///
    /// Faults go to a collector of this read's own and come back with the
    /// result, so `read()` can record them in walk order: written straight to
    /// the shared collector they would be listed in completion order, which
    /// changes from run to run. The payload store keeps its own collector; it
    /// records at most once per bundle, for the bulk export.
    private func readIsolated(_ node: TestNode, testID: String) -> (ParsedTestCase?, [Fault]) {
        let faults = FaultCollector()
        let reader = ModernResultReader(
            client: client, payloadStore: payloadStore, faultCollector: faults
        )
        return (reader.parseTestCase(node, testID: testID), faults.faults)
    }

    /// - Parameter testID: What to ask `xcresulttool` for this test by; see
    ///   `testID(of:sharedIdentifiers:)`.
    /// - Returns: `nil` if the test did not run on the device it is read for.
    private func parseTestCase(_ node: TestNode, testID: String) -> ParsedTestCase? {
        // Queried once for the whole test, however many times it ran: the
        // document already carries every repetition in `testRuns`, and
        // `iteration` only selects which one to read. Held as a local rather
        // than cached across tests — every read of it happens below, so
        // retaining it for the length of the whole run would grow with test
        // count and buy nothing.
        let document = testID.isEmpty
            ? nil : activitiesDocument(for: node, testID: testID)

        guard let (node, runs) = results(of: node, in: document) else {
            return nil
        }
        let repetitions = (node.children ?? []).filter { $0.nodeType == "Repetition" }
        let identifier = node.nodeIdentifier ?? ""
        let argumentSets = Self.arguments(of: node)

        let configurations = Self.configurations(of: node)

        let iterations: [ParsedIteration]
        if Self.listsAttempts(configurations) {
            iterations = attempts(in: configurations, runs: runs, of: identifier)
        } else if let attempts = argumentAttempts(of: node, in: runs, identifier: identifier) {
            iterations = attempts
        } else if repetitions.isEmpty, !argumentSets.isEmpty || !configurations.isEmpty {
            reportMissingRuns(of: configurations, in: runs, of: identifier)
            iterations = [addingRuns(
                runs ?? [],
                of: node,
                to: parseIteration(node, number: nil, nodes: [])
            )]
        } else if repetitions.isEmpty {
            iterations = [parseIteration(
                node,
                number: nil,
                nodes: activities(in: runs, for: identifier, iteration: nil)
            )]
        } else {
            iterations = attempts(repetitions, in: runs, of: identifier)
        }

        return ParsedTestCase(
            // The identifier's last component, not `node.name`. For XCTest the
            // two are the same string; for Swift Testing `node.name` is the
            // `@Test` display name ("Tagged multiplication check"), which the
            // legacy format cannot see. A name only one backend can fill does
            // not belong in the port (the same rule that removed
            // `activityType`), so both readers carry the function-form name
            // the identifier gives them. The display name is deliberately
            // unused until the redesign models it.
            name: identifier.isEmpty
                ? (node.name ?? "")
                : (identifier.components(separatedBy: "/").last ?? node.name ?? ""),
            identifier: identifier,
            arguments: argumentSets,
            // Counted run by run, as on legacy: each repetition, also of an
            // argument, and each argument that was not repeated. See
            // `ParsedTestCase.executionCount`.
            executionCount: configurations.isEmpty
                ? Self.runNodes(of: node).count
                : configurations.reduce(0) { $0 + Self.runNodes(of: $1).count },
            iterations: iterations,
            configurationCount: max(configurations.count, 1)
        )
    }

    /// One iteration for each repetition of a test without arguments.
    ///
    /// See `argumentAttempts(of:in:identifier:)` for one with arguments.
    ///
    /// The parent node's own `result` summarises the retries and is not the
    /// legacy status: a test that failed then passed reports "Passed" there
    /// while legacy reports mixed. So the status is derived from these.
    func attempts(
        _ repetitions: [TestNode],
        in runs: [TestActivities.TestRun]?,
        of identifier: String,
        configuration: ParsedConfiguration? = nil
    ) -> [ParsedIteration] {
        let runIndices = runIndices(of: repetitions, in: runs ?? [])
        return repetitions.enumerated().map { index, repetition in
            parseIteration(
                repetition,
                number: repetition.nodeIdentifier.flatMap(Int.init) ?? (index + 1),
                nodes: activities(in: runs, for: identifier, iteration: runIndices[index]),
                configuration: configuration
            )
        }
    }

    /// One execution of a test: the test node itself, or one `Repetition`.
    func parseIteration(
        _ node: TestNode,
        number: Int?,
        nodes: [ActivityNode],
        configuration: ParsedConfiguration? = nil,
        argumentsID: String? = nil
    ) -> ParsedIteration {
        let status = Self.status(node.result)
        let messages = failureMessages(of: node)
        let joined = joiningFailureMessages(messages, into: nodes, status: status)
        return ParsedIteration(
            iterationNumber: number,
            status: status,
            duration: Self.argumentsDuration(of: node) ?? node.durationInSeconds ?? 0,
            activities: hoistingFailureRows(joined),
            steps: nestingFailureRows(removingExpectedFailures(
                from: joined, messages: messages, nodes: nodes, status: status
            )),
            argumentsID: argumentsID,
            isFromRetryRun: Self.isFromRetryRun(node),
            configuration: configuration,
            // Of the tests document, so it does not take the activities.
            hasWarning: node.children?.contains(where: Self.isRetriedWarning) == true
        )
    }

    /// Whether this is the node of a warning for which Xcode 27.1 retries a Swift
    /// Testing test. An XCTest warning and a runtime issue of the system have the
    /// same kind of node, named by their text, and are not retried. The one node for
    /// several does not say what they are, so it counts. The tool of Xcode 26 opens
    /// the name with the location of the warning.
    private static func isRetriedWarning(_ node: TestNode) -> Bool {
        node.nodeType == "Runtime Warning"
            && (node.name.map(removingLocation)?.hasPrefix("Issue recorded") == true
                || node.name == severalWarnings)
    }

    /// `-retry-tests-on-failure` names its attempts "First Run", "Retry 1",
    /// "Retry 2"; every other repetition is "Repetition 1" and so on, also in
    /// a merged bundle. The name is the only place the format says it, so a
    /// rename turns this off, and a rescued test then counts as failed.
    static func isFromRetryRun(_ node: TestNode) -> Bool {
        guard node.nodeType == "Repetition", let name = node.name else {
            return false
        }
        return name == "First Run" || name.hasPrefix("Retry ")
    }

    /// One repetition's activities, read out of the test's single document.
    ///
    /// `identifier` is carried only so a malformed document can name itself in
    /// the warning and the fault.
    private func activities(
        in runs: [TestActivities.TestRun]?,
        for identifier: String,
        iteration: Int?
    ) -> [ActivityNode] {
        guard let runs else {
            return []
        }
        let run: TestActivities.TestRun?
        if let index = iteration {
            // The document carries one testRun per repetition.
            // An index the document cannot satisfy is a document anomaly,
            // not a format limitation: falling back to `runs.first` here
            // would silently render repetition 1's activities under
            // repetition N, which is worse than rendering none and
            // saying so.
            guard runs.indices.contains(index) else {
                Logger.warning(
                    "Activities document for \(identifier) has \(runs.count) "
                        + "testRun(s); repetition index \(index) is out of range"
                )
                faultCollector.record(.missingActivities, identifier)
                return []
            }
            run = runs[index]
        } else {
            run = runs.first
        }
        return run?.activities ?? []
    }

    /// The `activities` document for one test — the reader's one subprocess per
    /// test case, and the axis that dominates a run at roughly 115 ms a time
    /// (`docs/reader-performance.md`).
    ///
    /// Called once per test rather than once per repetition, so a failed query
    /// now warns and records its fault once instead of once per retry. That is
    /// a change of degree, not of kind: the fault still reaches
    /// `summary.faults` and still drives exit 3.
    private func activitiesDocument(for node: TestNode, testID: String) -> TestActivities? {
        let identifier = node.nodeIdentifier ?? ""
        do {
            return try removingLeftOutAttachments(
                from: addingIssueDescriptions(
                    to: queryActivities(testID: testID, retryingWith: node.nodeIdentifierURL)
                ),
                of: node
            )
        } catch {
            // A failed activities query is a genuine read failure, not a
            // format limitation: the test renders with no activities at all.
            // Without a fault the CLI would exit 0 on a visibly gutted report.
            Logger.warning(
                "Can't read activities for \(identifier): \(error.localizedDescription)"
            )
            faultCollector.record(.missingActivities, identifier)
            return nil
        }
    }

    /// Translates an activity node, dropping two families of bookkeeping rows
    /// Xcode 26.2 nests inside real activities and the legacy tree never had:
    ///
    /// 1. **Symbol annotations** — children with no `startTime`, titled with
    ///    the failing frame (`RetryTests.testJustFail()`, `closure #1 in …`).
    ///    The timeline model orders on `start` (answer 1); a row without one
    ///    is an annotation, not an event. A no-start row that carries
    ///    attachments, a failure flag, or surviving children is **kept**, not
    ///    dropped: dropping content because a future format variant stopped
    ///    stamping times would silently gut real data, and rendering it
    ///    unordered is the lesser harm.
    ///
    /// 2. **Attachment shadows** — for every attachment the document also
    ///    emits one childless, non-failure child row whose `startTime` equals
    ///    the attachment's `timestamp`. See `isAttachmentShadow`.
    ///
    /// Both are decided on the node as the document states it, so a step
    /// emptied by `isHidden` is never mistaken for bookkeeping.
    ///
    /// - Parameter isHidden: Rows to leave out as well, with all they hold.
    func parseActivity(
        pruning node: ActivityNode, hiding isHidden: (ActivityNode) -> Bool = { _ in false }
    ) -> ParsedActivity {
        let children: [ParsedActivity] = (node.childActivities ?? []).compactMap { child in
            let isAnnotation = child.startTime == nil && !hasContent(child)
            if isAnnotation || isAttachmentShadow(child, in: node) || isHidden(child) {
                return nil
            }
            return parseActivity(pruning: child, hiding: isHidden)
        }
        // Tip-of-chain, not the raw flag: the new format sets
        // `isAssociatedWithFailure` on every ancestor of a failure, while the
        // port's `isFailure` means "this row IS the assertion row". The tip is
        // the flagged node with no flagged children; containers revert to
        // plain activities, and the renderer derives containment itself. A
        // chain with several assertion rows has several tips — each flagged
        // node without flagged children qualifies independently.
        let flagged = node.isAssociatedWithFailure ?? false
        let childFlagged = (node.childActivities ?? [])
            .contains { $0.isAssociatedWithFailure ?? false }
        return ParsedActivity(
            title: node.title ?? "",
            isFailure: flagged && !childFlagged,
            start: node.startTime.map { Date(timeIntervalSince1970: $0) },
            attachments: (node.attachments ?? []).map(parseAttachment),
            subActivities: children,
            details: ParsedActivity.details(node.issueDescription, besides: node.title ?? "")
        )
    }

    /// Whether a row says anything beyond its title and start: a failure, an
    /// attachment, or a row that is itself drawn.
    private func hasContent(_ node: ActivityNode) -> Bool {
        node.isAssociatedWithFailure == true
            || !(node.attachments ?? []).isEmpty
            || (node.childActivities ?? []).contains { $0.startTime != nil || hasContent($0) }
    }

    /// Whether `child` only repeats an attachment of its parent.
    ///
    /// Its title is the attachment's user-supplied name, which the spec
    /// deliberately does not mine — see "Reconstructing lost fields by
    /// heuristic" — so it is claimed by a timestamp join, mirroring the
    /// failure-message join. The leaf and non-failure guards are load-bearing:
    /// a genuine failure row can share the attachment's millisecond (observed
    /// on `testWithSpecialChars()`), and must survive.
    ///
    /// So can a real empty step (#575). Xcode 27.1 states a type on every step
    /// and none on a shadow, which settles it. Where the parent states no type
    /// either, the rows are counted: each attachment has one, and if there are
    /// more, one of them is a step. All of them stay then, because a row too
    /// many costs less than a lost step.
    func isAttachmentShadow(_ child: ActivityNode, in parent: ActivityNode) -> Bool {
        guard let start = child.startTime else {
            return false
        }
        let attachments = (parent.attachments ?? []).filter { $0.timestamp == start }
        func mayBeShadow(_ row: ActivityNode) -> Bool {
            row.startTime == start && row.activityType == nil && !hasContent(row)
        }
        guard !attachments.isEmpty, mayBeShadow(child) else {
            return false
        }
        // The row of an expected failure is no step, so it is no loss here and
        // does not count as a possible one.
        if parent.activityType != nil || isExpectedFailureRow(child) {
            return true
        }
        let rows = (parent.childActivities ?? [])
            .filter { mayBeShadow($0) && !isExpectedFailureRow($0) }
        return rows.count <= attachments.count
    }

    private func parseAttachment(_ attachment: ActivityAttachment) -> ParsedAttachment {
        let exported = attachment.uuid.flatMap { payloadStore?.exportedFileName(uuid: $0) }
        if let uuid = attachment.uuid, let payloadID = attachment.payloadId {
            payloadStore?.notePayloadID(payloadID, uuid: uuid)
        }
        // Prefer the attachment's own filename; fall back to the exported
        // file. Both are `<something>.<ext>`, and this matches the order
        // `LegacyResultReader.filenameExtension(forUTI:filename:)` uses, so
        // the two backends type attachments identically.
        let ext = [attachment.name, exported]
            .compactMap { $0 }
            .map { ($0 as NSString).pathExtension.lowercased() }
            .first { !$0.isEmpty }
        return ParsedAttachment(
            // The user-supplied name is not exposed by the new format; the
            // display name falls back to the type-derived label (the
            // `attachmentDisplayNames` allow-list entry).
            name: nil,
            // Content-addressed, not `attachment.name`: Xcode 26.2 gives every
            // auto screen recording in a session one shared display name, so
            // naming exports after it collapsed distinct payloads onto one
            // path and raced concurrent copies (#449). `payloadId` is the same
            // CAS id legacy calls `payloadRef.id`, so both backends derive the
            // identical name — see `ParsedAttachment.exportFileName`.
            filename: attachment.payloadId.map {
                ParsedAttachment.exportFileName(payloadId: $0, filenameExtension: ext)
            },
            filenameExtension: ext,
            payloadReference: attachment.uuid,
            isEmpty: attachment.payloadId.map(ParsedAttachment.isEmptyPayload) ?? false
        )
    }
}
