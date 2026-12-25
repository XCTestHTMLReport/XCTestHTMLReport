//
//  ModernResultReader+KnownIssues.swift
//  XCTestHTMLReportCore
//
//  Tells the message of a known issue (`XCTExpectFailure`, `withKnownIssue`)
//  from that of a real failure, which the pinned schema does not.
//

import Foundation

extension ModernResultReader {
    func failureMessages(of node: TestNode) -> [String] {
        (node.children ?? [])
            .filter { $0.nodeType == "Failure Message" }
            .compactMap(Self.failureText)
    }

    /// Those of `failureMessages(of:)` the format gives no location.
    func unlocatedMessages(of node: TestNode) -> [String] {
        (node.children ?? [])
            .filter { $0.nodeType == "Failure Message" && $0.sourceLocation == nil }
            .compactMap(Self.failureText)
    }

    /// `joined` with the messages of known issues marked, in a test that also
    /// really failed (#598).
    ///
    /// The pinned schema calls the message of a known issue a `Failure
    /// Message` like any other. The join finds no failure row for it and
    /// appends it. Two things tell it from a real failure: it has no location
    /// of its own, and the activities hold the row of a known issue for it.
    /// That row's title is the reason, or `expectedFailureWithoutReason`,
    /// which says only that there is one more.
    ///
    /// A message that may be a real failure stays one. For known issues given
    /// no reason, which can only be counted, that means:
    ///
    /// - The message opens with a file and line, as that of a crash or a skip
    ///   does not, and there are exactly as many such messages as rows.
    /// - The run has failure rows, and a message for each. Else the activities
    ///   may be another run's, as in a merged bundle.
    /// - If no message has a location, none ends in the text of a failure row.
    ///   It could be that failure, on another line.
    ///
    /// - Parameter unlocated: Those of `messages` with no location of their
    ///   own. Before Xcode 27.1 that is all of them.
    func markingKnownIssues(
        in joined: [ParsedActivity],
        messages: [String],
        unlocated: [String],
        nodes: [ActivityNode],
        status: ParsedStatus
    ) -> [ParsedActivity] {
        // There the join appends nothing.
        guard status != .expectedFailure else {
            return joined
        }
        let failures = failureTitles(in: nodes)
        let hasLocations = unlocated.count < messages.count
        var titles = knownIssueTitles(in: nodes)
        var unlocated = unlocated
        var marked = joined
        var unexplained: [Int] = []
        // The join adds a row per message it could not place, and nothing else.
        for index in joined.indices.dropFirst(nodes.count) {
            let text = joined[index].title
            guard let position = unlocated.firstIndex(of: text) else {
                continue
            }
            unlocated.remove(at: position)
            if let match = titles.firstIndex(of: text) {
                titles.remove(at: match)
                marked[index].isKnownIssue = true
            } else if Self.removingLocation(text) != text {
                unexplained.append(index)
            }
        }

        let withoutReason = titles.filter { $0 == Self.expectedFailureWithoutReason }.count
        guard
            unexplained.count == withoutReason,
            !failures.isEmpty,
            messages.count - failures.count == joined.count - nodes.count,
            hasLocations || !unexplained.contains(where: { index in
                failures.contains { joined[index].title.hasSuffix($0) }
            })
        else {
            return marked
        }
        for index in unexplained {
            marked[index].isKnownIssue = true
        }
        return marked
    }

    /// The titles of the rows that report a known issue, or a warning, which
    /// has the same row but no message. Unlike `isExpectedFailureRow`, which
    /// decides what to hide, this includes a row with an attachment.
    private func knownIssueTitles(in nodes: [ActivityNode]) -> [String] {
        nodes.flatMap { node in
            node.isAssociatedWithFailure != true && hasFrame(node) && mayBeFailureRow(node)
                ? [node.title ?? ""]
                : knownIssueTitles(in: node.childActivities ?? [])
        }
    }
}
