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
        guard let name = node.name else {
            return nil
        }
        guard
            let location = node.sourceLocation,
            let line = location.lineNumber,
            let file = location.filePath.map({ ($0 as NSString).lastPathComponent }),
            !file.isEmpty
        else {
            return name
        }
        let prefix = "\(file):\(line): "
        return name.hasPrefix(prefix) ? name : prefix + name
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
    /// For a test whose result is `Expected Failure`, each message therefore
    /// claims and **removes** the first activity whose title equals the
    /// message exactly — exact match only, never fuzzy — subtree included,
    /// and messages that match nothing are suppressed rather than appended.
    func joiningFailureMessages(
        _ messages: [String],
        into activities: [ParsedActivity],
        status: ParsedStatus
    ) -> [ParsedActivity] {
        guard status != .expectedFailure else {
            return removingExpectedFailureRows(messages, from: activities)
        }
        return mergingFailureMessages(messages, into: activities)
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
                    subActivities: strip(activity.subActivities, at: path + [steps.count])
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
        messages: [String],
        nodes: [ActivityNode],
        status: ParsedStatus
    ) -> [ParsedActivity] {
        guard status == .failed else {
            return joined
        }
        var expected: [ActivityNode] = []
        func removingRows(_ nodes: [ActivityNode]) -> [ActivityNode] {
            nodes.compactMap { node in
                if isExpectedFailureRow(node) {
                    expected.append(node)
                    return nil
                }
                return ActivityNode(
                    title: node.title,
                    startTime: node.startTime,
                    isAssociatedWithFailure: node.isAssociatedWithFailure,
                    activityType: node.activityType,
                    attachments: node.attachments,
                    childActivities: node.childActivities.map(removingRows)
                )
            }
        }
        let steps = removingRows(nodes)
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
        return mergingFailureMessages(messages, into: steps.map(parseActivity(pruning:)))
            .dropLast(unplaced)
    }

    /// The row title of an `XCTExpectFailure` given no reason. Its message is
    /// the assertion's own text, so such a row pairs by count alone.
    private static let expectedFailureWithoutReason = "Expected failure"

    /// Whether a row reports an expected failure rather than a step.
    ///
    /// The row of any failure holds an untimed child naming its frame, which a
    /// step does not, and an expected one is not failure-flagged. Where the
    /// tool states an activity type, only steps have one.
    ///
    /// A row holding anything the report draws is never taken for one. That
    /// includes an attachment: Xcode 27.1 does not export those of an expected
    /// failure, so drawing the row is what records the fault that makes the
    /// tool exit 3. Hiding it would turn a degraded report into exit 0.
    func isExpectedFailureRow(_ node: ActivityNode) -> Bool {
        node.activityType == nil
            && node.isAssociatedWithFailure != true
            && (node.attachments ?? []).isEmpty
            && (node.childActivities ?? []).contains { $0.startTime == nil }
            && parseActivity(pruning: node).subActivities.isEmpty
    }

    private func removingExpectedFailureRows(
        _ messages: [String],
        from activities: [ParsedActivity]
    ) -> [ParsedActivity] {
        var unclaimed = messages
        func removeClaimed(_ activities: [ParsedActivity]) -> [ParsedActivity] {
            activities.compactMap { activity in
                if let index = unclaimed.firstIndex(of: activity.title) {
                    unclaimed.remove(at: index)
                    return nil
                }
                return ParsedActivity(
                    title: activity.title,
                    isFailure: activity.isFailure,
                    start: activity.start,
                    attachments: activity.attachments,
                    subActivities: removeClaimed(activity.subActivities)
                )
            }
        }
        return removeClaimed(activities)
    }

    private func mergingFailureMessages(
        _ messages: [String],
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

        var retitles: [[Int]: String] = [:]
        var appended: [ParsedActivity] = []
        for message in messages {
            if let match = candidates.first(where: {
                retitles[$0.path] == nil && message.hasSuffix($0.title)
            }) {
                retitles[match.path] = message
            } else {
                appended.append(ParsedActivity(
                    title: message,
                    isFailure: true,
                    start: nil,
                    attachments: [],
                    subActivities: []
                ))
            }
        }

        func rebuild(_ activities: [ParsedActivity], _ prefix: [Int]) -> [ParsedActivity] {
            activities.enumerated().map { index, activity in
                let path = prefix + [index]
                return ParsedActivity(
                    title: retitles[path] ?? activity.title,
                    isFailure: activity.isFailure,
                    start: activity.start,
                    attachments: activity.attachments,
                    subActivities: rebuild(activity.subActivities, path)
                )
            }
        }
        return (retitles.isEmpty ? activities : rebuild(activities, [])) + appended
    }
}
