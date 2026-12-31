//
//  ModernResultReader+KnownIssues.swift
//  XCTestHTMLReportCore
//
//  Which of the messages the pinned schema calls a `Failure Message` are known
//  issues (`XCTExpectFailure`, `withKnownIssue`), as a newer schema says.
//

import Foundation

/// A `Failure Message` node of the tests document.
struct FailureMessage {
    let text: String
    let isKnownIssue: Bool
    /// Whether `isKnownIssue` says so for certain.
    let isKindCertain: Bool
    let isSkipReason: Bool
    /// `false` if the node names a place and no text. Older tools write the place into
    /// the text, see `ModernResultReader.row(ofUnplaced:besideBlankRow:status:)`.
    let hasText: Bool
}

extension ModernResultReader {
    /// The first schema that calls the message of a known issue an `Expected
    /// Failure`. Xcode 27.1 has it and Xcode 26.6 does not.
    private static let knownIssueSchemaVersion = "0.2.0"

    func failureMessages(of node: TestNode) -> [FailureMessage] {
        (node.children ?? [])
            .filter { $0.nodeType == "Failure Message" }
            .compactMap { child in
                Self.failureText(of: child).map {
                    FailureMessage(
                        text: $0, isKnownIssue: child.isKnownIssue,
                        isKindCertain: child.isKindCertain, isSkipReason: child.isSkipReason,
                        hasText: !Self.isPlaceAlone(child)
                    )
                }
            }
    }

    /// Whether `node` has a `sourceLocation` and nothing beside it.
    private static func isPlaceAlone(_ node: TestNode) -> Bool {
        guard let prefix = locationPrefix(of: node), let name = node.name else {
            return false
        }
        return (name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name).isBlank
    }

    /// `tests` with its known issues marked (#598), and its skip reasons (#718).
    ///
    /// Everything else is still read from the pinned schema. The newer document
    /// is the same tree under Xcode 27.1, and gives nothing but the type of
    /// these messages. If it cannot be read, as with every older Xcode, or is
    /// another tree, nothing is marked and each message counts as a failure.
    /// That is no fault: the report then says what it always did.
    func markingKnownIssues(in tests: TestResultsTests) -> TestResultsTests {
        guard
            let nodes = tests.testNodes, nodes.contains(where: Self.mayHoldKnownIssue),
            let newer = try? client.json(
                ["get", "test-results", "tests"],
                schemaVersion: Self.knownIssueSchemaVersion,
                as: TestResultsTests.self
            ),
            let marked = Self.markingKnownIssues(in: nodes, from: newer.testNodes ?? [])
        else {
            return tests
        }
        return TestResultsTests(devices: tests.devices, testNodes: marked)
    }

    /// Whether a run that failed has a message without a location. A known
    /// issue never has one, and in a run that did not fail it is no failure
    /// anyway. So most bundles are spared the second document.
    ///
    /// In any run a warning can have the text of such a message. Then its row could
    /// pass for one that says the text is a reason, see `knownIssueRows`.
    private static func mayHoldKnownIssue(_ node: TestNode) -> Bool {
        let children = node.children ?? []
        let unlocated = children.filter {
            $0.nodeType == "Failure Message" && $0.sourceLocation == nil
        }
        let hasWarningAlike = !unlocated.isEmpty && children.contains { child in
            child.nodeType == "Runtime Warning"
                && (child.name == severalWarnings || unlocated.contains { $0.name == child.name })
        }
        return (status(node.result) == .failed && !unlocated.isEmpty) || hasWarningAlike
            || children.contains(where: mayHoldKnownIssue)
    }

    /// `nil` if the trees differ in more than the type of a message.
    private static func markingKnownIssues(
        in nodes: [TestNode], from newer: [TestNode]
    ) -> [TestNode]? {
        guard nodes.count == newer.count else {
            return nil
        }
        var marked = nodes
        for (index, (node, other)) in zip(nodes, newer).enumerated() {
            let isMessage = node.nodeType == "Failure Message"
            guard
                isMessage || node.nodeType == other.nodeType,
                node.name == other.name,
                node.nodeIdentifierURL == other.nodeIdentifierURL,
                node.result == other.result,
                node.sourceLocation == other.sourceLocation,
                let children = markingKnownIssues(
                    in: node.children ?? [], from: other.children ?? []
                )
            else {
                return nil
            }
            // A located message is a real failure, whatever the newer type says.
            marked[index].isKnownIssue = isMessage && node.sourceLocation == nil
                && other.nodeType == "Expected Failure"
            marked[index].isSkipReason = isMessage && other.nodeType == "Skip Message"
            marked[index].isKindCertain = isMessage
            marked[index].children = node.children == nil ? nil : children
        }
        return marked
    }
}
