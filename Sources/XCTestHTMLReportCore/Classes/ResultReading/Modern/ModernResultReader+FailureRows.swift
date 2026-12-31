//
//  ModernResultReader+FailureRows.swift
//  XCTestHTMLReportCore
//
//  How the tests document's `Failure Message` nodes and the activities
//  document's failure-flagged rows become the port's failure rows: the join
//  that reunites the two halves of one failure, and the hoist that puts the
//  result where the legacy backend can agree with it.
//

import Foundation

/// One run's rows, with its failures among them and its known issues apart.
struct JoinedRows {
    /// What `--json` and JUnit are made of.
    var timeline: [ParsedActivity]
    /// What the HTML report draws.
    var steps: [ParsedActivity]
    /// See `ParsedIteration.expectedFailureReasons`.
    let reasons: [String]
}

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
    /// **Known issues are taken out**, message and row. Neither is a failure or
    /// a step: what they say is the reason of an expected failure. See
    /// `knownIssueRows(named:in:using:)`.
    ///
    /// - Parameter nodes: The test's top-level activities.
    func joiningFailureMessages(
        _ messages: [FailureMessage],
        into nodes: [ActivityNode],
        status: ParsedStatus
    ) -> JoinedRows {
        func rows(without isHidden: (ActivityNode) -> Bool) -> [ParsedActivity] {
            nodes.filter { !isHidden($0) }.map { parseActivity(pruning: $0, hiding: isHidden) }
        }
        let isCertain = messages.contains(where: \.isKindCertain)
        if status == .expectedFailure || isCertain {
            let texts = messages.filter { $0.isKnownIssue || !$0.isKindCertain }.map(\.text)
            let known = knownIssueRows(named: texts, in: nodes, using: isCertain ? .kinds : .result)
            // With an expected failure every message is of one, or of a skip.
            let failures = status == .expectedFailure ? [] : messages.filter { !$0.isKnownIssue }
            let joined = mergingFailureMessages(
                failures, into: rows(without: known.isHidden), status: status
            )
            return JoinedRows(timeline: joined, steps: joined, reasons: known.reasons)
        }

        let joined = mergingFailureMessages(messages, into: rows { _ in false }, status: status)
        guard status == .failed else {
            return JoinedRows(timeline: joined, steps: joined, reasons: [])
        }
        // The join adds a row per message it could not place, and nothing else.
        let unplaced = joined.dropFirst(nodes.count).map(\.title)
        let known = knownIssueRows(named: unplaced, in: nodes, using: .rows)
        let timeline = mergingFailureMessages(
            messages, into: rows(without: known.isHidden), status: status
        )
        // Nothing says for certain which messages are known issues, so `--json`
        // and JUnit keep them all (#598). The drawn steps go by the rows.
        var steps = timeline
        for text in known.claimed {
            steps.lastIndex { $0.isFailure && $0.title == text }.map { _ = steps.remove(at: $0) }
        }
        return JoinedRows(timeline: timeline, steps: steps, reasons: known.reasons)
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

    /// A row for a message whose text no row of the activities has.
    ///
    /// Every failure recorded with a text has such a row, with 26.6 and 27.1 alike. So
    /// what is left is the place of a failure without one, whose row is blank, a skip
    /// reason, or a crash.
    ///
    /// The tool of Xcode 26.6 gives a message no location and no type of its own, so
    /// there, and only here, the text has to do.
    private static func row(
        ofUnplaced message: FailureMessage, besideBlankRow hasBlankRow: Bool,
        status: ParsedStatus
    ) -> ParsedActivity {
        func matches(_ pattern: String) -> Bool {
            message.text.range(of: pattern, options: .regularExpression) != nil
        }
        // A skipped run has no other message.
        let isSkipReason = message.isSkipReason || status == .skipped
            || (!message.isKindCertain && matches(#"^Test( case)? (skipped|cancelled)\b"#))
        let isPlace = hasBlankRow && matches(#"^[^\n]+:\d+:\s*$"#)
        return ParsedActivity(
            title: message.text,
            isFailure: true,
            start: nil,
            attachments: [],
            subActivities: [],
            failureContent: isSkipReason ? .skipReason
                : message.hasText && !isPlace ? .message : .noText
        )
    }

    private func mergingFailureMessages(
        _ messages: [FailureMessage],
        into activities: [ParsedActivity],
        status: ParsedStatus
    ) -> [ParsedActivity] {
        guard !messages.isEmpty else {
            return activities
        }

        var candidates: [(path: [Int], title: String)] = []
        var hasBlankRow = false
        func collect(_ activities: [ParsedActivity], _ prefix: [Int]) {
            for (index, activity) in activities.enumerated() {
                let path = prefix + [index]
                hasBlankRow = hasBlankRow || (activity.isFailure && activity.title.isBlank)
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
                appended.append(Self.row(
                    ofUnplaced: message, besideBlankRow: hasBlankRow, status: status
                ))
            }
        }

        func rebuild(_ activities: [ParsedActivity], _ prefix: [Int]) -> [ParsedActivity] {
            activities.enumerated().map { index, activity in
                let path = prefix + [index]
                let content = retitles[path]?.isSkipReason == true ? .skipReason
                    : activity.title.isBlank ? .noText : activity.failureContent
                return ParsedActivity(
                    title: retitles[path]?.text ?? activity.title,
                    isFailure: activity.isFailure,
                    start: activity.start,
                    attachments: activity.attachments,
                    subActivities: rebuild(activity.subActivities, path),
                    details: activity.details,
                    failureContent: content
                )
            }
        }
        return (retitles.isEmpty ? activities : rebuild(activities, [])) + appended
    }
}
