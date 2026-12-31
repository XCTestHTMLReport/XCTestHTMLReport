//
//  LegacyResultReader.swift
//  XCTestHTMLReportCore
//
//  Translates XCResultKit's object graph into ParsedResult. This is the only
//  file in the target that imports XCResultKit; it is deleted wholesale once
//  Apple removes the legacy commands.
//

import Foundation
import XCResultKit

struct LegacyResultReader: ResultReader {
    let file: ResultFile

    func read() -> ParsedResult? {
        var losses = LegacyLosses()
        let record = file.getInvocationRecord { losses = .inRecord($0, of: file.url.relativePath) }
        guard let record else {
            return nil
        }
        let plansByAction = record.actions.map { action in
            readPlan(of: action) { losses.add($0) }
        }
        let plans = zip(record.actions, plansByAction).compactMap { action, plan in
            plan.map { (action, $0) }
        }

        // Two passes over the same walk, so the per-test reads can overlap
        // (#162). Each iteration costs one `getActionTestSummary` subprocess,
        // and those are independent; issued one at a time from inside the
        // walk they left a 1,500-test run 8× slower than 3.0.0, which read
        // them concurrently. The first pass only records which metadata the
        // walk visits, in visit order; the reads then run concurrently; the
        // second pass is the same walk consuming the results in that order.
        // Both passes run `parseRun`, so they cannot disagree about the order.
        var visited: [(metadata: ActionTestMetadata, testHasFailed: Bool)] = []
        for (action, plan) in plans {
            _ = parseRun(action, plan: plan) { metadata, testHasFailed in
                visited.append((metadata, testHasFailed))
                return nil
            }
        }
        let attempts = visited.concurrentMap {
            parseIteration($0.metadata, testHasFailed: $0.testHasFailed)
        }
        var cursor = attempts.map(\.iteration).makeIterator()
        let runs = plans.map { action, plan in
            parseRun(action, plan: plan) { _, _ in
                // The second walk visits exactly what the first did, so the
                // fallback is unreachable; it exists so a divergence renders
                // a test with no activities instead of crashing the tool.
                cursor.next() ?? nil
            }
        }
        // Same rule as the modern reader: a decodable document that yields no
        // runs is a failed read, not an empty result. Returning
        // `ParsedResult(runs: [])` would satisfy `Summary.init`'s `guard let`,
        // record no fault, and let `--lenient` write an empty report and exit
        // 0. Decoding succeeding is not evidence the bundle had content.
        guard !runs.isEmpty else {
            Logger.warning("No runs parsed from \(file.url.lastPathComponent)")
            return nil
        }
        recordUnreadable(zip(visited, attempts).filter { $0.1.iteration == nil }.map(\.0.metadata))
        attempts.forEach { losses.add($0.losses) }
        recordUndecodable(losses)
        // A run left out makes a Duration over the others too short, the same
        // rule `Summary.init` applies to a bundle it cannot read (#541).
        let lacksPlans = recordUnreadablePlans(of: record.actions, read: plansByAction)
        guard !lacksPlans, !losses.lacksRun else {
            return ParsedResult(runs: runs, actionSpans: nil)
        }
        let logReferences = plans.map(\.0.actionResult.logRef?.id)
        return ParsedResult(runs: runs, actionSpans: file.actionSpans(logReferences: logReferences))
    }

    private func parseRun(
        _ action: ActionRecord,
        plan: ActionTestPlanRunSummaries,
        iteration: (ActionTestMetadata, _ testHasFailed: Bool) -> ParsedIteration?
    ) -> ParsedRun {
        let device = action.runDestination.targetDeviceRecord
        return ParsedRun(
            destination: ParsedDestination(
                displayName: action.runDestination.displayName,
                deviceIdentifier: device.identifier,
                modelName: device.modelName,
                operatingSystemVersion: device.operatingSystemVersion,
                // Not the device's `nativeArchitecture`, which is the same
                // under Rosetta.
                architecture: action.runDestination.targetArchitecture,
                macPlatform: file.macPlatform(logReference: action.actionResult.logRef?.id)
            ),
            logReference: action.actionResult.logRef?.id,
            testables: plan.summaries.flatMap(\.testableSummaries).map { summary in
                ParsedTestable(
                    targetName: summary.targetName ?? "",
                    nodes: Self.droppingEmptyWrappers(
                        beside: parseCases(summary.globalTests, iteration: iteration),
                        in: summary.tests.map {
                            Self.markingWrappers(parseGroup($0, iteration: iteration))
                        }
                    )
                )
            }
        )
    }

    /// A target's top-level nodes: the tests outside any suite, then the
    /// suites, which is the order `parseGroup` lists a suite's children in.
    ///
    /// Xcode writes "All tests" / "Selected tests" for the XCTest half of a
    /// target even when it has none. The report counts a childless group as a
    /// test, so beside tests that did run it would be one too many (#586).
    ///
    /// `LegacyPlaceholders` has already taken out the ones known to stand for
    /// no test. What is still childless here belongs to a target that could not
    /// run, or held something that could not be read. With no tests beside it,
    /// it stays.
    static func droppingEmptyWrappers(
        beside cases: [ParsedNode], in groups: [ParsedGroup]
    ) -> [ParsedNode] {
        let kept = cases.isEmpty ? groups : groups.filter { group in
            !["All tests", "Selected tests"].contains(group.name)
                || !group.allTestCases.isEmpty
                || !group.systemFailureGroups.isEmpty
        }
        return cases + kept.map { .group($0) }
    }

    func parseGroup(
        _ group: ActionTestSummaryGroup,
        iteration: (ActionTestMetadata, _ testHasFailed: Bool) -> ParsedIteration?
    ) -> ParsedGroup {
        let cases = parseCases(group.subtests, iteration: iteration)
        return ParsedGroup(
            name: group.name ?? "---group-name-not-found---",
            identifier: group.identifier ?? "---group-identifier-not-found---",
            duration: group.duration,
            children: cases + group.subtestGroups.map {
                .group(parseGroup($0, iteration: iteration))
            }
        )
    }

    private func parseCases(
        _ subtests: [ActionTestMetadata],
        iteration: (ActionTestMetadata, _ testHasFailed: Bool) -> ParsedIteration?
    ) -> [ParsedNode] {
        // Legacy lists each repetition as its own sibling metadata entry under
        // one identifier. Merge them here so the renderer sees one test case
        // with N iterations, which is what TestGroup.init used to do inline.
        var order: [String] = []
        var buckets: [String: [ActionTestMetadata]] = [:]
        for metadata in subtests {
            let identifier = metadata.identifier ?? ""
            if buckets[identifier] == nil {
                order.append(identifier)
            }
            buckets[identifier, default: []].append(metadata)
        }

        return order.map { identifier in
            let entries = buckets[identifier] ?? []
            let hasFailed = entries.contains { Self.status($0.testStatus) == .failed }
            let read = entries.map { iteration($0, hasFailed) }
            // Repetition numbers are not necessarily distinct (older bundles
            // have none at all), so break ties on source position to keep this
            // a total order — the same tiebreak `TestCase.merge` used.
            let iterations = Self.fillingInUnread(entries, read: read)
                .enumerated()
                .sorted { ($0.element.iterationNumber ?? 0, $0.offset) <
                    ($1.element.iterationNumber ?? 0, $1.offset)
                }
                .map(\.element)
            return .testCase(ParsedTestCase(
                name: entries.first?.name ?? "",
                identifier: identifier,
                // Legacy has no counterpart to Swift Testing's Arguments nodes.
                arguments: [],
                // Counted here, before the merge below folds them: this is the
                // one point at which legacy still knows a parameterized case
                // ran three times. `mergingArgumentExecutions` exists to make
                // the two backends agree on the *rows*, and it did that by
                // discarding the number — which is why the report could state
                // 21 tests and never 23 runs. See `ParsedTestCase.executionCount`.
                executionCount: max(entries.count, 1),
                iterations: Self.strippingLoneIterationNumber(
                    Self.mergingArgumentExecutions(iterations)
                )
            ))
        }
    }

    /// Marks the two levels Xcode wraps a target's XCTest suites in, given one
    /// of the target's top-level groups.
    ///
    /// Recognised as a pair, by position, so a user's suite that shares one of
    /// the names is left alone: the outer level holds nothing but bundle
    /// levels, which are identified by their bare name where a nested suite's
    /// identifier is "Outer/Inner". Xcode 13.4 wrote that name as "". A level with no
    /// children is not marked. It is a row of its own, counted as a test, and
    /// hiding it would lose it.
    static func markingWrappers(_ group: ParsedGroup) -> ParsedGroup {
        guard ["Selected tests", "All tests"].contains(group.name), !group.children.isEmpty else {
            return group
        }
        var bundles: [ParsedNode] = []
        for child in group.children {
            guard case let .group(bundle) = child,
                  bundle.name.hasSuffix(".xctest") || bundle.name.isEmpty,
                  bundle.identifier == bundle.name
            else {
                return group
            }
            bundles.append(.group(ParsedGroup(
                name: bundle.name,
                identifier: bundle.identifier,
                duration: bundle.duration,
                children: bundle.children,
                isWrapper: !bundle.children.isEmpty
            )))
        }
        return ParsedGroup(
            name: group.name,
            identifier: group.identifier,
            duration: group.duration,
            children: bundles,
            isWrapper: true
        )
    }

    /// One attempt, or `nil` when its summary cannot be read, and what could
    /// not be decoded of it. Called concurrently, so it records no fault
    /// itself: see `recordUnreadable` and `recordUndecodable`.
    private func parseIteration(
        _ metadata: ActionTestMetadata, testHasFailed: Bool
    ) -> (iteration: ParsedIteration?, losses: LegacyLosses) {
        var losses = LegacyLosses()
        guard
            let id = metadata.summaryRef?.id,
            let summary = file.getActionTestSummary(id: id, inspect: { stored in
                losses = LegacyLosses.inSummary(
                    stored, of: Self.name(of: metadata), testHasFailed: testHasFailed
                )
            })
        else {
            return (nil, losses)
        }

        let iteration = iteration(
            from: summary,
            status: Self.status(metadata.testStatus),
            duration: metadata.duration ?? 0
        )
        return (iteration, losses)
    }

    /// One test summary translated, with no bundle access of its own.
    func iteration(
        from summary: ActionTestSummary, status: ParsedStatus, duration: TimeInterval
    ) -> ParsedIteration {
        let activities = summary.activitySummaries.map(parseActivity)

        // As of xcresulttool 3.39 assertion failures are no longer nested in
        // ActionTestActivitySummary, so failure summaries are interleaved by
        // start time. When failing sub-activities are already present we are
        // on an older tool and must not add them twice.
        let failures: [ParsedActivity]
        if activities.contains(where: hasFailure) {
            failures = []
        } else {
            failures = summary.failureSummaries.map(parseFailure)
        }
        let failureSteps = Self.failureSteps(in: summary.activitySummaries)
        let failureRows = zip(failures, summary.failureSummaries).map { row, failure in
            ParsedActivity.FailureRow(row: row, step: failureSteps[failure.uuid] ?? [])
        }

        // The skip reason lives on its own summary object, which this reader
        // previously never read — the modern reader has always surfaced the
        // equivalent `Failure Message` node, so skipping it here was a reader
        // gap, not a format limitation. Same shape as the modern append path:
        // a failure row with no timestamp, which the shared interleaving
        // orders after the timeline.
        let skipNotice: [ParsedActivity] = (summary.skipNoticeSummary?.message).map {
            [ParsedActivity(
                title: $0, isFailure: true, start: nil, attachments: [], subActivities: [],
                failureContent: .skipReason
            )]
        } ?? []

        // The interleave — `start`-keyed, per decision 1 — is not cosmetic:
        // it renders each failure row *where it occurred* rather than after
        // everything else. It lives in the port
        // (`ParsedActivity.interleavingFailureRows`) because both readers
        // must place these rows identically, and one shared function is the
        // only ordering rule that cannot drift.
        let combined = ParsedActivity.interleavingFailureRows(
            activities: activities,
            failureRows: failures + skipNotice
        )

        return ParsedIteration(
            iterationNumber: summary.repetitionPolicySummary?.iteration,
            status: status,
            duration: duration,
            activities: combined,
            steps: ParsedActivity.nestingFailureRows(
                failureRows + skipNotice.map { .init(row: $0, step: []) }, in: activities
            ),
            expectedFailureReasons: Self.reasons(of: summary.expectedFailures),
            argumentsID: summary.identifierURL.flatMap { TestArgumentURL($0).argumentsID },
            isFromRetryRun: summary.repetitionPolicySummary?.repetitionMode == .runRetryOnFailure
        )
    }

    /// The reasons of the failures that were expected, which the format lists
    /// apart from the others, by the time of the failure.
    private static func reasons(of failures: [ActionTestExpectedFailure]) -> [String] {
        failures.enumerated()
            .map { index, failure in
                let time = failure.failureSummary?.timestamp ?? .distantFuture
                return (time: time, index: index, reason: failure.failureReason)
            }
            .sorted { ($0.time, $0.index) < ($1.time, $1.index) }
            .compactMap(\.reason)
    }

    /// Where each failure happened, by failure id: the step that lists it in
    /// `failureSummaryIDs`. The format names only the innermost step; should
    /// one ever be listed by a step and its sub-step, the sub-step wins.
    private static func failureSteps(
        in activities: [ActionTestActivitySummary]
    ) -> [String: [Int]] {
        var steps: [String: [Int]] = [:]
        func visit(_ activities: [ActionTestActivitySummary], at path: [Int]) {
            for (index, activity) in activities.enumerated() {
                let step = path + [index]
                for id in activity.failureSummaryIDs
                    where step.count > (steps[id]?.count ?? 0)
                {
                    steps[id] = step
                }
                visit(activity.subactivities, at: step)
            }
        }
        visit(activities, at: [])
        return steps
    }

    /// Collapses Swift Testing argument executions into one iteration.
    ///
    /// A parameterized `@Test(arguments:)` reaches the legacy format as
    /// duplicate sibling metadata entries sharing one identifier — the same
    /// encoding as retries, except none of them carries a
    /// `repetitionPolicySummary`. Rendering them as repetitions invents retry
    /// semantics for what are argument variations ("3 succeeded", three
    /// "Iteration 0" rows), and the modern format renders the same test as a
    /// single case with `Arguments` children (answer 6). Merging on the
    /// absence of repetition metadata makes both backends agree by
    /// construction: durations sum (the rule answer 8 already sets), and
    /// activities concatenate in source order.
    ///
    /// True retries are untouched: every `-retry-tests-on-failure` repetition
    /// carries the policy summary, so at least one iteration has a number and
    /// the merge does not fire. `RetryResults` pins that in the fixture suite.
    static func mergingArgumentExecutions(
        _ iterations: [ParsedIteration]
    ) -> [ParsedIteration] {
        guard iterations.count > 1,
              iterations.allSatisfy({ $0.iterationNumber == nil })
        else {
            return iterations
        }
        return [ParsedIteration(
            iterationNumber: nil,
            status: ParsedStatus.ofArguments(iterations.map(\.status)),
            duration: iterations.reduce(0) { $0 + $1.duration },
            activities: iterations.flatMap(\.activities),
            steps: iterations.flatMap(\.steps),
            expectedFailureReasons: iterations.flatMap(\.expectedFailureReasons)
        )]
    }

    /// A single execution carries no repetition information, on either
    /// backend.
    ///
    /// Under a retry-enabled test plan, legacy stamps *every* test's summary
    /// with a `repetitionPolicySummary` — a test that ran once is "iteration
    /// 1" of a policy that never fired — while the modern format only emits
    /// `Repetition` children when there was more than one run. Nothing
    /// renders a lone iteration number (the HTML differential is green
    /// across this asymmetry), but `--json` emits the model, so the
    /// difference surfaced there: legacy `1` against modern `null` on every
    /// single-run test in `RetryResults`. Dropping the number from the lone
    /// iteration makes the backends agree by construction; true repetitions
    /// always come in twos or more and keep theirs.
    static func strippingLoneIterationNumber(
        _ iterations: [ParsedIteration]
    ) -> [ParsedIteration] {
        guard iterations.count == 1, let only = iterations.first,
              only.iterationNumber != nil
        else {
            return iterations
        }
        return [ParsedIteration(
            iterationNumber: nil,
            status: only.status,
            duration: only.duration,
            activities: only.activities,
            steps: only.steps,
            expectedFailureReasons: only.expectedFailureReasons
        )]
    }

    /// Legacy spellings into the neutral enum. The modern reader has the
    /// mirror of this; neither emits the other's vocabulary.
    static func status(_ raw: String) -> ParsedStatus {
        switch raw {
        case "Success": return .passed
        case "Failure": return .failed
        case "Skipped": return .skipped
        case "Expected Failure": return .expectedFailure
        default: return .unknown
        }
    }

    static let failureActivityType = "com.apple.dt.xctest.activity-type.testAssertionFailure"

    private func hasFailure(_ activity: ParsedActivity) -> Bool {
        activity.isFailure || activity.subActivities.contains(where: hasFailure)
    }

    private func parseActivity(_ summary: ActionTestActivitySummary) -> ParsedActivity {
        ParsedActivity(
            title: summary.title,
            // `activityType` is read only to derive this flag; the taxonomy
            // itself is out of the port (answer 2). `finish` is dropped
            // likewise (answer 1) — legacy has it, but keeping it would mean
            // the two backends disagree on every activity's duration.
            isFailure: summary.activityType == Self.failureActivityType,
            start: summary.start,
            attachments: summary.attachments.map(parseAttachment),
            subActivities: summary.subactivities.map(parseActivity)
        )
    }

    private func parseFailure(_ summary: ActionTestFailureSummary) -> ParsedActivity {
        let issueType = summary.issueType ?? "Assertion Failure"
        let message = summary.message ?? "[message not provided]"
        let file = summary.fileName?.lastPathComponent() ?? ""
        // A crash is recorded with an empty file name and line 1. The line
        // means nothing without a file, so neither is shown (#607).
        let title = file.isEmpty
            ? "\(issueType): \(message)"
            : "\(issueType) at \(file):\(summary.lineNumber):\(message)"
        return ParsedActivity(
            title: title,
            isFailure: true,
            start: summary.timestamp,
            attachments: summary.attachments.map(parseAttachment),
            subActivities: [],
            details: ParsedActivity.details(summary.detailedDescription, besides: message),
            failureContent: (summary.message ?? "").isBlank ? .noText : .message
        )
    }
}

// MARK: - Attachments

extension LegacyResultReader {
    private func parseAttachment(_ attachment: ActionTestAttachment) -> ParsedAttachment {
        // The port carries no UTI (answer 4). Map it down to an extension
        // here so both backends type attachments identically instead of
        // the difference being allow-listed.
        let ext = Self.filenameExtension(
            forUTI: attachment.uniformTypeIdentifier,
            filename: attachment.filename
        )
        let isEmpty = attachment.payloadRef.map {
            file.noteSize(attachment.payloadSize, ofPayload: $0.id)
        }
        return ParsedAttachment(
            name: attachment.name,
            // Content-addressed, not `attachment.filename`: the legacy pretty
            // name embeds a legacy-only uuid the modern format cannot see, so
            // it can never agree across backends. The payload id can — see
            // `ParsedAttachment.exportFileName`. An attachment with no payload
            // has nothing to export and gets no filename, on both backends.
            filename: attachment.payloadRef.map {
                ParsedAttachment.exportFileName(payloadId: $0.id, filenameExtension: ext)
            },
            filenameExtension: ext,
            payloadReference: attachment.payloadRef?.id,
            isEmpty: isEmpty ?? false
        )
    }

    /// Prefers the filename's own extension and falls back to the UTI.
    ///
    /// Legacy filenames are `<name>_<n>_<uuid>.<ext>`, so the extension is
    /// normally right there. `UTType` would be the direct route but is macOS
    /// 11+, and the floor here is 10.15, so the fallback is an explicit table —
    /// the same shape `Attachment.swift` already uses for MIME types.
    static func filenameExtension(forUTI uti: String?, filename: String?) -> String? {
        if let filename = filename,
           case let ext = (filename as NSString).pathExtension, !ext.isEmpty
        {
            return ext.lowercased()
        }
        switch uti {
        case "public.png": return "png"
        case "public.jpeg": return "jpeg"
        case "public.heic": return "heic"
        case "com.compuserve.gif": return "gif"
        case "public.mpeg-4": return "mp4"
        case "public.plain-text": return "txt"
        case "com.apple.log": return "log"
        case "public.html": return "html"
        case "public.zip-archive": return "zip"
        // `public.data` is itself an `AttachmentType` raw value; without this
        // entry an extensionless data attachment degrades `.data` → `.unknown`.
        case "public.data": return "dat"
        default: return nil
        }
    }
}
