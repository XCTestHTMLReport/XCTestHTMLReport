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
        /// really failed. So a message goes only with a row of its text.
        case rows
    }

    /// The row title of a known issue given no reason.
    static let expectedFailureWithoutReason = "Expected failure"

    /// Those of a known issue given no reason, or an empty one.
    private static let unnamedTitles = [expectedFailureWithoutReason, ""]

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
    /// the message is the issue's own text, mostly after its location. Xcode 26.6
    /// has no message then.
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
    /// step or attachment. The reason can be certain even so, see
    /// `reasons(of:among:isEachExplained:isCertain:using:)`.
    ///
    /// - Parameter texts: The messages that are of known issues, or may be.
    func knownIssueRows(
        named texts: [String], in nodes: [ActivityNode], using evidence: KnownIssueEvidence
    ) -> KnownIssueRows {
        func isNamed(_ node: ActivityNode) -> Bool {
            text(of: node, among: texts) != nil && mayBeKnownIssueRow(node)
                // A step has no frame. Without one, only a message that is known to
                // be of a known issue can tell the two apart.
                && (evidence != .rows || isExpectedFailureRow(node))
        }
        let named = rows(in: nodes, where: isNamed)
        // A known issue has a row, so these are of one that was given no reason.
        let withoutRow = texts.filter { text in
            !named.contains { self.text(of: $0, among: texts) == text }
        }
        // A reason can be empty, or be "Expected failure" itself.
        let explainedCount = texts.filter {
            Self.unnamedTitles.contains($0) || withoutRow.contains($0)
        }.count
        let isEachExplained = rows(in: nodes, where: isUnnamed).count <= explainedCount
        guard evidence != .kinds || isEachExplained else {
            // Then a message is of an issue without a reason although a row has its
            // text, which can be a warning's. Nothing says which.
            return KnownIssueRows(isHidden: { _ in false }, reasons: [], claimed: [])
        }

        let counts = Dictionary(grouping: texts) { $0 }.mapValues(\.count)
        var framed: Set<String> = []
        var frameless: Set<String> = []
        func isCounted(_ node: ActivityNode) -> Bool {
            hasFrame(node) || (node.attachments ?? []).isEmpty
        }
        for (text, rows) in Dictionary(
            grouping: named.filter(isCounted), by: { text(of: $0, among: texts) ?? "" }
        ) {
            let count = counts[text] ?? 0
            let withFrame = rows.filter(hasFrame)
            if withFrame.count <= count {
                framed.formUnion(withFrame.compactMap(\.title))
            }
            if rows.count == count {
                frameless.insert(text)
            }
        }
        func isCertain(_ node: ActivityNode) -> Bool {
            (hasFrame(node) ? framed : frameless).contains(node.title ?? "")
                && isNamed(node) && isCounted(node)
        }
        func isHiddenNamed(_ node: ActivityNode) -> Bool {
            isCertain(node) && (node.attachments ?? []).isEmpty
        }

        let claimed = named.filter(isHiddenNamed).compactMap { text(of: $0, among: texts) }
        let unnamedCount = rows(in: nodes) { isUnnamed($0) && isExpectedFailureRow($0) }.count
        // A warning can have the same text, and then has the same row. The tool of
        // Xcode 26.6 has no message for an issue without a reason, so there nothing
        // tells them apart, and a message without a row is of a real failure.
        let hidesUnnamed = evidence != .result || unnamedCount <= explainedCount
            || !withoutRow.contains(where: Self.hasLocation)
        return KnownIssueRows(
            isHidden: {
                isHiddenNamed($0)
                    || (hidesUnnamed && isUnnamed($0) && isExpectedFailureRow($0))
            },
            reasons: reasons(
                of: named, among: texts,
                isEachExplained: isEachExplained,
                isCertain: isCertain, using: evidence
            ),
            claimed: claimed
        )
    }

    /// The message a row belongs to, if one has its title.
    private func text(of node: ActivityNode, among texts: [String]) -> String? {
        let title = node.title ?? ""
        let candidates = hasFrame(node) ? [title, Self.firstLine(of: title)] : [title]
        return candidates.first(where: texts.contains)
    }

    private func mayBeKnownIssueRow(_ node: ActivityNode) -> Bool {
        mayBeFailureRow(node) && node.isAssociatedWithFailure != true
    }

    /// Whether this may be the row of a known issue given no reason.
    private func isUnnamed(_ node: ActivityNode) -> Bool {
        mayBeKnownIssueRow(node)
            && Self.unnamedTitles.contains(node.title ?? "")
            // The frame of a failure and the row of an attachment have no title.
            && (node.startTime != nil || hasFrame(node))
    }

    /// The reasons that are certain, in the order of the issues.
    ///
    /// A message alone does not tell a reason from the text of an issue that was given
    /// none. That mostly opens with a location, but need not. So its row has to.
    ///
    /// - Parameters:
    ///   - named: The rows with the text of a message.
    ///   - isEachExplained: Whether other messages explain all rows without a reason.
    ///     If not, a row without a frame may be a step with the text of such an issue.
    ///   - isCertain: Whether a row is surely that of its message. Its title is the
    ///     whole reason then, also if the row stays for its attachment.
    private func reasons(
        of named: [ActivityNode], among texts: [String], isEachExplained: Bool,
        isCertain: (ActivityNode) -> Bool, using evidence: KnownIssueEvidence
    ) -> [String] {
        // Another row with the text of these messages is of something else.
        let accounted = Dictionary(grouping: named.filter(isCertain)) {
            text(of: $0, among: texts) ?? ""
        }.filter { text, rows in rows.count >= texts.filter { $0 == text }.count }
        return named
            .filter {
                isCertain($0) || (
                    evidence != .rows && (hasFrame($0) || isEachExplained)
                        && accounted[text(of: $0, among: texts) ?? ""] == nil
                )
            }
            .map {
                (start: $0.startTime, text: isCertain($0) ? $0.title : text(of: $0, among: texts))
            }
            .enumerated()
            .sorted {
                ($0.element.start ?? .infinity, $0.offset)
                    < ($1.element.start ?? .infinity, $1.offset)
            }
            .compactMap(\.element.text)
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
}
