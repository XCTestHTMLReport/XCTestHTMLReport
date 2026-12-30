//
//  ModernResultReader+KnownIssueRows.swift
//  XCTestHTMLReportCore
//
//  Which rows of the activities document report a known issue (`XCTExpectFailure`,
//  `withKnownIssue`) instead of a step, and the reasons they give (#581, #695).
//

import Foundation

/// The rows of one run that report a known issue.
struct KnownIssueRows {
    /// Whether to leave a row out, with all it holds.
    let isHidden: (ActivityNode) -> Bool
    /// The reasons, in the order of the issues. An issue can have none.
    let reasons: [String]
    /// The messages that belong to the rows left out.
    let claimed: [String]
}

extension ModernResultReader {
    /// What says that a message is one of a known issue.
    enum KnownIssueEvidence {
        /// The newer schema, see `markingKnownIssues(in:)`.
        case kinds
        /// The result of the test, whose only failures were expected.
        case result
        /// Nothing but that no failure's row has the text, in a test that also
        /// really failed. So a row and its message go only as a pair.
        case rows
    }

    /// The row title of a known issue given no reason.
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

    /// Tells which rows are those of known issues, and what reasons they give.
    ///
    /// The row has the reason as its title, and so has the message. The tool of
    /// Xcode 26.6 cuts it off at the first line feed there, so the reason is read
    /// from the row. Without a reason the row is called "Expected failure", and
    /// the message is the issue's own text after its location. Xcode 26.6 has no
    /// message then.
    ///
    /// A title alone is no proof: a step may have the same (#574). So a row goes
    /// only if it may be a failure's and, among the rows of its text, either
    ///
    /// - it has a frame, and there are no more such rows than messages, or
    /// - it has none, and all the rows pair off one to one with the messages.
    ///   That is only a count, so it never takes a row with an attachment.
    ///
    /// A row that still holds an attachment stays too, see `isExpectedFailureRow(_:)`.
    ///
    /// Otherwise the rows stay, because a row too many costs less than a lost
    /// step or attachment. The reason is certain even so: the message has it.
    ///
    /// - Parameter texts: The messages that are of known issues, or may be.
    func knownIssueRows(
        named texts: [String], in nodes: [ActivityNode], using evidence: KnownIssueEvidence
    ) -> KnownIssueRows {
        let counts = Dictionary(grouping: texts) { $0 }.mapValues(\.count)
        func text(of node: ActivityNode) -> String? {
            let title = node.title ?? ""
            let candidates = hasFrame(node) ? [title, Self.firstLine(of: title)] : [title]
            return candidates.first { counts[$0] != nil }
        }
        func isNamed(_ node: ActivityNode) -> Bool {
            text(of: node) != nil && mayBeFailureRow(node) && node.isAssociatedWithFailure != true
                && (evidence != .rows || isExpectedFailureRow(node))
                && (hasFrame(node) || (node.attachments ?? []).isEmpty)
        }
        func isUnnamed(_ node: ActivityNode) -> Bool {
            text(of: node) == nil && isExpectedFailureRow(node)
                && [Self.expectedFailureWithoutReason, ""].contains(node.title ?? "")
        }

        let named = rows(in: nodes, where: isNamed)
        var framed: Set<String> = []
        var frameless: Set<String> = []
        for (text, rows) in Dictionary(grouping: named, by: { text(of: $0) ?? "" }) {
            let count = counts[text] ?? 0
            let withFrame = rows.filter(hasFrame).map { $0.title ?? "" }
            let whole = withFrame.filter { $0 == text }
            if withFrame.count <= count {
                framed.formUnion(withFrame)
                if rows.count == count {
                    frameless.insert(text)
                }
            } else if whole.count <= count {
                framed.formUnion(whole)
            }
        }
        func isHiddenNamed(_ node: ActivityNode) -> Bool {
            (hasFrame(node) ? framed : frameless).contains(node.title ?? "") && isNamed(node)
                && (node.attachments ?? []).isEmpty
        }

        var claimed = named.filter(isHiddenNamed).compactMap(text(of:))
        let left = Self.removing(claimed, fromAll: texts)
        let hidesUnnamed = hidesRowsWithoutReason(
            count: rows(in: nodes, where: isUnnamed).count, messages: left,
            leavesOther: !rows(in: nodes) {
                isExpectedFailureRow($0) && !isUnnamed($0) && !isHiddenNamed($0)
            }.isEmpty,
            using: evidence
        )
        if hidesUnnamed {
            claimed += left.filter(Self.hasLocation)
        }

        let reasons = named
            .filter { isHiddenNamed($0) || (evidence != .rows && hasFrame($0)) }
            .map { (start: $0.startTime, text: isHiddenNamed($0) ? $0.title : text(of: $0)) }
            .enumerated()
            .sorted {
                ($0.element.start ?? .infinity, $0.offset)
                    < ($1.element.start ?? .infinity, $1.offset)
            }
            .compactMap(\.element.text)
        // One without a row. Its text is a reason, or it would have a location.
        let withoutRow = evidence != .kinds ? [] : left.filter {
            !Self.hasLocation($0) && !reasons.contains($0)
        }
        return KnownIssueRows(
            isHidden: { isHiddenNamed($0) || (hidesUnnamed && isUnnamed($0)) },
            reasons: reasons + withoutRow,
            claimed: claimed
        )
    }

    /// Whether the rows called "Expected failure" are those of known issues given
    /// no reason. A warning can have the same text, and then has the same row.
    ///
    /// - Parameters:
    ///   - messages: Those of no other row.
    ///   - leavesOther: Whether there are rows like theirs that no message explains.
    private func hidesRowsWithoutReason(
        count: Int, messages: [String], leavesOther: Bool, using evidence: KnownIssueEvidence
    ) -> Bool {
        let located = messages.filter(Self.hasLocation).count
        switch evidence {
        case .kinds:
            return count <= located
        case .result:
            return located == 0 || count <= located
        case .rows:
            return located == 0
                || (count == located && located == messages.count && !leavesOther)
        }
    }

    /// The rows for which `matches` holds, at any depth but not in one another.
    /// That of an attachment may have the same name, and is none of them.
    private func rows(
        in nodes: [ActivityNode], of parent: ActivityNode? = nil,
        where matches: (ActivityNode) -> Bool
    ) -> [ActivityNode] {
        nodes.flatMap { node -> [ActivityNode] in
            guard matches(node) else {
                return rows(in: node.childActivities ?? [], of: node, where: matches)
            }
            let isShadow = parent.map { isAttachmentShadow(node, in: $0) } ?? false
            return isShadow && !hasFrame(node) ? [] : [node]
        }
    }

    /// As the tool of Xcode 26.6 cuts a message off. It leaves one whole that
    /// starts with a line feed, or whose lines end with `\r\n`, which is one
    /// `Character`.
    private static func firstLine(of title: String) -> String {
        let line = String(title.prefix { $0 != "\n" })
        return line.isEmpty ? title : line
    }

    private static func hasLocation(_ message: String) -> Bool {
        removingLocation(message) != message
    }

    private static func removing(_ others: [String], fromAll texts: [String]) -> [String] {
        var texts = texts
        for other in others {
            texts.firstIndex(of: other).map { _ = texts.remove(at: $0) }
        }
        return texts
    }
}
