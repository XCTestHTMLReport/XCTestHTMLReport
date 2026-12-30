//
//  ModernResultReader+FailureRows.swift
//  XCTestHTMLReportCore
//
//  How the tests document's `Failure Message` nodes and the activities
//  document's failure-flagged rows become the port's failure rows: the join
//  that reunites the two halves of one failure, its inversion for expected
//  failures, and the hoist that puts the result where the legacy backend can
//  agree with it.
//

import Foundation

extension ModernResultReader {
    /// The text of one `Failure Message` node, `file:line` included.
    ///
    /// Through Xcode 26 the node's `name` is the whole string —
    /// `"FirstSuite.swift:86: XCTAssertTrue failed - Test failed"`. Xcode 27.1
    /// splits it: `name` is the bare message and the location is a structured
    /// `sourceLocation` beside it. Read as before, every failure title lost
    /// its file and line. So where a location is given, the title is put back
    /// together in exactly the shape the older tool wrote — the file's last
    /// path component, the line, the message — and one bundle reads the same
    /// on either toolchain.
    ///
    /// This composes fields the format states; it does not parse a string
    /// apart, which is what "Failure location" in the design spec rules out.
    /// A `name` that already opens with the prefix is left alone, so a tool
    /// that ever reports both does not render the location twice.
    static func failureText(of node: TestNode) -> String? {
        guard let name = node.name, let prefix = locationPrefix(of: node) else {
            return node.name
        }
        return name.hasPrefix(prefix) ? name : prefix + name
    }

    /// `File.swift:12: ` from the `sourceLocation` of a node, if it has one.
    static func locationPrefix(of node: TestNode) -> String? {
        guard
            let location = node.sourceLocation,
            let line = location.lineNumber,
            let file = location.filePath.map({ ($0 as NSString).lastPathComponent }),
            !file.isEmpty
        else {
            return nil
        }
        return "\(file):\(line): "
    }

    /// Joins the tests document's `Failure Message` nodes onto the activity
    /// tree.
    ///
    /// Both documents describe the same failure, each holding half of it. The
    /// `Failure Message` node keeps the `file:line` prefix
    /// (`"FirstSuite.swift:86: XCTAssertTrue failed - Test failed"` — written
    /// that way by the tool through Xcode 26, put back together from the
    /// node's `sourceLocation` by `failureText(of:)` from 27.1) but has
    /// no timestamp; the activities document reports the failure as a
    /// failure-flagged activity row — positioned and timestamped, nested
    /// inside the user's own activity when the assertion fired there — but
    /// drops the prefix. Sourcing titles from activities loses `file:line`
    /// everywhere; appending messages unconditionally renders two rows per
    /// failure.
    ///
    /// So: each message claims the first failure-flagged activity — pre-order,
    /// document order, first-unmatched-first, which pairs repeated identical
    /// assertions deterministically — whose title is an exact suffix of the
    /// message, and that activity is retitled with the message as given,
    /// keeping its position, nesting, start, attachments and children. The
    /// string is never parsed apart: rebuilding `fileName`/`lineNumber` from
    /// it would put visible UI on an inferred parse of a format Apple can
    /// reformat without notice (see the spec's "Failure location").
    ///
    /// Messages that match nothing still append as failure rows at the end —
    /// skip reasons ride the same node type, and their activity twins are not
    /// failure-flagged, so they have no row to claim and no timestamp to
    /// interleave on.
    ///
    /// **Expected failures invert the join.** The legacy report treats an
    /// expected failure as a non-event — status flattens to `.unknown` and
    /// nothing renders — while the modern documents carry both the `Failure
    /// Message` (the `XCTExpectFailure` text) and a matching activity row.
    /// For a test whose result is `Expected Failure`, the rows its messages
    /// name are therefore **removed** (`expectedFailureRows(named:in:)`), and
    /// no message is appended.
    ///
    /// - Parameter nodes: The test's top-level activities.
    func joiningFailureMessages(
        _ messages: [FailureMessage],
        into nodes: [ActivityNode],
        status: ParsedStatus
    ) -> [ParsedActivity] {
        guard status != .expectedFailure else {
            let isHidden = expectedFailureRows(named: messages.map(\.text), in: nodes)
            return nodes
                .filter { !isHidden($0) }
                .map { parseActivity(pruning: $0, hiding: isHidden) }
        }
        return mergingFailureMessages(messages, into: nodes.map { parseActivity(pruning: $0) })
    }

    /// Hoists failure rows out of the nested tree and interleaves them at the
    /// top level, through the same shared ordering the legacy reader uses.
    ///
    /// This is the timeline `--json` and JUnit publish, whose shape is a
    /// contract; the HTML report draws `nestingFailureRows` instead (#323).
    /// Hoisted rows keep their own subtree, title, timestamp and attachments,
    /// only their position changes.
    func hoistingFailureRows(_ activities: [ParsedActivity]) -> [ParsedActivity] {
        let (steps, failureRows) = separatingFailureRows(activities)
        return ParsedActivity.interleavingFailureRows(
            activities: steps, failureRows: failureRows.map(\.row)
        )
    }

    /// The tree with each failure row in the step the format nests it in.
    ///
    /// The rows are taken out and put back rather than left alone so that the
    /// shared function orders them: the legacy format names a failure's step
    /// but not its place among the sub-steps, so document order here would be
    /// an order legacy cannot reproduce.
    func nestingFailureRows(_ activities: [ParsedActivity]) -> [ParsedActivity] {
        let (steps, failureRows) = separatingFailureRows(activities)
        return ParsedActivity.nestingFailureRows(failureRows, in: steps)
    }

    /// Splits the tree into its steps and its failure rows, each with the
    /// position of its step in the tree that is left.
    private func separatingFailureRows(
        _ activities: [ParsedActivity]
    ) -> (steps: [ParsedActivity], failureRows: [ParsedActivity.FailureRow]) {
        var failureRows: [ParsedActivity.FailureRow] = []
        func strip(_ list: [ParsedActivity], at path: [Int]) -> [ParsedActivity] {
            var steps: [ParsedActivity] = []
            for activity in list {
                if activity.isFailure {
                    failureRows.append(.init(row: activity, step: path))
                    continue
                }
                steps.append(ParsedActivity(
                    title: activity.title,
                    isFailure: activity.isFailure,
                    start: activity.start,
                    attachments: activity.attachments,
                    subActivities: strip(activity.subActivities, at: path + [steps.count]),
                    details: activity.details
                ))
            }
            return steps
        }
        let steps = strip(activities, at: [])
        return (steps, failureRows)
    }

    /// `joined` without the expected failures of a test that also really
    /// failed, for the drawn steps. `--json` has always carried them.
    ///
    /// Such a test's result is `Failed`, so `joiningFailureMessages` treats the
    /// message of each expected failure as one more real one: it claims no row
    /// and is appended in red, while the row it belongs to stays in its step.
    /// The report draws expected failures nowhere, and legacy lists them apart
    /// from the failures.
    ///
    /// All or nothing: they go only when the rows that look like expected
    /// failures and the appended messages pair off one to one. Anything left
    /// over means one was misread, and then every row stays, because a row too
    /// many costs less than a lost step or attachment.
    ///
    /// - Parameter nodes: The top-level activities `joined` was read from.
    func removingExpectedFailures(
        from joined: [ParsedActivity],
        messages: [FailureMessage],
        nodes: [ActivityNode],
        status: ParsedStatus
    ) -> [ParsedActivity] {
        guard status == .failed else {
            return joined
        }
        func expectedRows(in nodes: [ActivityNode]) -> [ActivityNode] {
            nodes.flatMap { node in
                isExpectedFailureRow(node)
                    ? [node] : expectedRows(in: node.childActivities ?? [])
            }
        }
        let expected = expectedRows(in: nodes)
        // The join adds a row per message it could not place, and nothing else.
        let unplaced = joined.count - nodes.count
        var titles = joined.suffix(unplaced).map(\.title)
        guard !expected.isEmpty, expected.count == unplaced else {
            return joined
        }
        for row in expected {
            if let index = titles.firstIndex(of: row.title ?? "") {
                titles.remove(at: index)
            } else if row.title != Self.expectedFailureWithoutReason {
                return joined
            }
        }
        let steps = nodes
            .filter { !isExpectedFailureRow($0) }
            .map { parseActivity(pruning: $0, hiding: isExpectedFailureRow) }
        return mergingFailureMessages(messages, into: steps).dropLast(unplaced)
    }

    /// The row title of an `XCTExpectFailure` given no reason. Its message is
    /// the assertion's own text, so such a row pairs by count alone.
    static let expectedFailureWithoutReason = "Expected failure"

    /// Whether a row reports an expected failure rather than a step.
    ///
    /// Its frame says so (`hasFrame`), and unlike the row of a real failure it
    /// is not failure-flagged.
    ///
    /// A row holding anything the report draws is never taken for one. That
    /// includes an attachment. `removingLeftOutAttachments` has taken away those
    /// Xcode leaves out on purpose, so any other is either there to be shown or
    /// missing, and drawing the row is what records the fault then.
    func isExpectedFailureRow(_ node: ActivityNode) -> Bool {
        node.isAssociatedWithFailure != true
            && (node.attachments ?? []).isEmpty
            && hasFrame(node)
            && mayBeFailureRow(node)
    }

    /// Whether nothing rules out that this is the row of a failure. Where the
    /// tool states an activity type, only steps have one, and a failure's row
    /// holds no other row the report draws.
    func mayBeFailureRow(_ node: ActivityNode) -> Bool {
        node.activityType == nil && parseActivity(pruning: node).subActivities.isEmpty
    }

    /// Whether a row holds an untimed child, which names the frame of a
    /// failure. A step has none. Neither has the row of a failure recorded
    /// without a source location, so its absence proves nothing.
    func hasFrame(_ node: ActivityNode) -> Bool {
        (node.childActivities ?? []).contains { $0.startTime == nil }
    }

    /// Tells which rows are the expected failures `messages` name, in a test
    /// whose only failures were expected.
    ///
    /// The title must equal the message exactly, never fuzzily, but that alone
    /// is no proof: a step may have the same name (#574). So a row goes only if
    /// it may be a failure's and, among the rows of its title, either
    ///
    /// - it has a frame, and there are no more such rows than messages, or
    /// - it has none, and all the rows pair off one to one with the messages.
    ///   That is only a count, so it never takes a row with an attachment.
    ///
    /// Otherwise the rows stay, because a row too many costs less than a lost
    /// step or attachment.
    private func expectedFailureRows(
        named messages: [String],
        in nodes: [ActivityNode]
    ) -> (ActivityNode) -> Bool {
        let expected = Dictionary(grouping: messages) { $0 }.mapValues(\.count)
        func isCandidate(_ node: ActivityNode) -> Bool {
            expected[node.title ?? ""] != nil
                && (hasFrame(node) || (node.attachments ?? []).isEmpty)
                && mayBeFailureRow(node)
        }
        func candidates(in nodes: [ActivityNode], of parent: ActivityNode?) -> [ActivityNode] {
            nodes.flatMap { node -> [ActivityNode] in
                if isCandidate(node) {
                    // An attachment's shadow may have the same name too.
                    let isShadow = parent.map { isAttachmentShadow(node, in: $0) } ?? false
                    return isShadow && !hasFrame(node) ? [] : [node]
                }
                return candidates(in: node.childActivities ?? [], of: node)
            }
        }
        var framed: Set<String> = []
        var frameless: Set<String> = []
        let rowsByTitle = Dictionary(grouping: candidates(in: nodes, of: nil)) { $0.title ?? "" }
        for (title, rows) in rowsByTitle {
            let count = expected[title] ?? 0
            guard rows.filter(hasFrame).count <= count else {
                continue
            }
            framed.insert(title)
            if rows.count == count {
                frameless.insert(title)
            }
        }
        return { node in
            (hasFrame(node) ? framed : frameless).contains(node.title ?? "") && isCandidate(node)
        }
    }

    private func mergingFailureMessages(
        _ messages: [FailureMessage],
        into activities: [ParsedActivity]
    ) -> [ParsedActivity] {
        guard !messages.isEmpty else {
            return activities
        }

        var candidates: [(path: [Int], title: String)] = []
        func collect(_ activities: [ParsedActivity], _ prefix: [Int]) {
            for (index, activity) in activities.enumerated() {
                let path = prefix + [index]
                if activity.isFailure, !activity.title.isEmpty {
                    candidates.append((path, activity.title))
                }
                collect(activity.subActivities, path)
            }
        }
        collect(activities, [])

        var retitles: [[Int]: FailureMessage] = [:]
        var appended: [ParsedActivity] = []
        for message in messages {
            if let match = candidates.first(where: {
                retitles[$0.path] == nil && message.text.hasSuffix($0.title)
            }) {
                retitles[match.path] = message
            } else {
                appended.append(ParsedActivity(
                    title: message.text,
                    isFailure: true,
                    start: nil,
                    attachments: [],
                    subActivities: [],
                    isKnownIssue: message.isKnownIssue
                ))
            }
        }

        func rebuild(_ activities: [ParsedActivity], _ prefix: [Int]) -> [ParsedActivity] {
            activities.enumerated().map { index, activity in
                let path = prefix + [index]
                return ParsedActivity(
                    title: retitles[path]?.text ?? activity.title,
                    isFailure: activity.isFailure,
                    start: activity.start,
                    attachments: activity.attachments,
                    subActivities: rebuild(activity.subActivities, path),
                    isKnownIssue: retitles[path]?.isKnownIssue ?? false,
                    details: activity.details
                )
            }
        }
        return (retitles.isEmpty ? activities : rebuild(activities, [])) + appended
    }
}
