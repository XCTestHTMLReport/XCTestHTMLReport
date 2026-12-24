//
//  ModernResultReader+Arguments.swift
//  XCTestHTMLReportCore
//
//  What each argument of a parameterized Swift Testing test did, gathered into
//  the one row the test has in the report.
//

import Foundation

extension ModernResultReader {
    /// `iteration` with the activities and failures of every argument's runs,
    /// one run after the other, as the legacy reader has them (#595).
    ///
    /// Neither document keeps them where an unparameterized test has its own.
    /// The tests document puts a failure message under the `Arguments` node it
    /// belongs to, or under a `Repetition` in that node if the argument ran
    /// more than once. The activities document has one `testRun` per run of
    /// each argument.
    ///
    /// Each run is joined to its own messages, with its own result. Another
    /// run can have failed with the same text on a different line, or have had
    /// a known issue with that text, and must not lend it that line.
    ///
    /// - Parameter iteration: The test read from `node` alone, which has the
    ///   status and the duration.
    func addingArgumentRuns(
        _ runs: [TestActivities.TestRun],
        of node: TestNode,
        to iteration: ParsedIteration
    ) -> ParsedIteration {
        let parts = argumentParts(of: node, runs: runs).map { part in
            let joined = joiningFailureMessages(
                part.messages, into: part.activities, status: part.status
            )
            return (
                activities: hoistingFailureRows(joined),
                steps: nestingFailureRows(removingExpectedFailures(
                    from: joined,
                    messages: part.messages,
                    nodes: part.activities,
                    status: part.status
                ))
            )
        }
        return ParsedIteration(
            iterationNumber: iteration.iterationNumber,
            status: iteration.status,
            duration: iteration.duration,
            activities: parts.flatMap(\.activities),
            steps: parts.flatMap(\.steps)
        )
    }

    /// Failure messages, and the activities they may be about.
    private struct ArgumentPart {
        let status: ParsedStatus
        let messages: [String]
        let activities: [ActivityNode]
    }

    /// One run as the tests document has it.
    private struct Execution {
        let status: ParsedStatus
        let messages: [String]
    }

    /// One part per run. Whatever cannot be told apart by run shares a last
    /// part, so that nothing is lost and no failure is listed twice.
    private func argumentParts(
        of node: TestNode, runs: [TestActivities.TestRun]
    ) -> [ArgumentPart] {
        let arguments = (node.children ?? [])
            .filter { $0.nodeType == "Arguments" }
            .map { (name: Self.collapsingWhitespace($0.name ?? ""), node: $0) }
        // Different arguments can have the same description, so a name can
        // have several nodes.
        var pending = Dictionary(grouping: arguments, by: \.name)
            .mapValues { $0.flatMap { executions(of: $0.node) } }
        var parts = [ArgumentPart?](repeating: nil, count: runs.count)

        // A message on the test itself could be about any of the runs.
        let ownMessages = failureMessages(of: node)
        if ownMessages.isEmpty {
            pair(runs, with: &pending, into: &parts)
        }

        let status = Self.status(node.result)
        let unplaced = arguments.flatMap { pending.removeValue(forKey: $0.name) ?? [] }
        let rest = ArgumentPart(
            status: status,
            // A known issue is no failure, and here nothing would tell its
            // message from one, unless the test had nothing else.
            messages: ownMessages + unplaced
                .filter { status == .expectedFailure || $0.status != .expectedFailure }
                .flatMap(\.messages),
            activities: zip(runs, parts)
                .filter { $0.1 == nil }
                .flatMap { $0.0.activities ?? [] }
        )
        return parts.compactMap { $0 } + [rest]
    }

    /// Finds the execution each run is, among those of its argument.
    ///
    /// By what happened in it, not by position: the two documents list the runs
    /// in different orders in a merged bundle, and when a test is repeated whose
    /// arguments have the same description. Runs that match nothing are taken
    /// in order, and only if there is an execution for each.
    private func pair(
        _ runs: [TestActivities.TestRun],
        with pending: inout [String: [Execution]],
        into parts: inout [ArgumentPart?]
    ) {
        var unmatched = Array(runs.indices)
        // The surest matches first, so that no run takes the messages of
        // another that fits them better.
        for rule in MatchRule.allCases {
            unmatched.removeAll { index in
                let activities = runs[index].activities ?? []
                guard
                    let name = Self.argumentName(of: runs[index]),
                    let match = pending[name]?.firstIndex(
                        where: { matches($0, activities, by: rule) }
                    ),
                    let execution = pending[name]?.remove(at: match)
                else {
                    return false
                }
                parts[index] = ArgumentPart(
                    status: execution.status, messages: execution.messages, activities: activities
                )
                return true
            }
        }
        let leftOver = Dictionary(grouping: unmatched) { Self.argumentName(of: runs[$0]) }
        for case let (name?, indices) in leftOver where pending[name]?.count == indices.count {
            for (index, execution) in zip(indices, pending.removeValue(forKey: name) ?? []) {
                parts[index] = ArgumentPart(
                    status: execution.status,
                    messages: execution.messages,
                    activities: runs[index].activities ?? []
                )
            }
        }
    }

    /// How closely a run has to fit an execution, the closest first.
    private enum MatchRule: CaseIterable {
        /// The same texts and no others.
        case exactTexts
        /// The same, except that a known issue given no reason is only counted:
        /// its row does not say which it is.
        case exactCount
        /// A message for each failure, whatever else there is. A crash is a
        /// message without a row.
        case partial
    }

    /// Whether a run with these activities can be this execution: the same
    /// result, and a message for each failure row.
    private func matches(
        _ execution: Execution, _ activities: [ActivityNode], by rule: MatchRule
    ) -> Bool {
        let failures = failureTitles(in: activities)
        let knownIssues = expectedFailureTitles(in: activities)
        guard
            (execution.status == .failed) == !failures.isEmpty,
            (execution.status == .expectedFailure) == (failures.isEmpty && !knownIssues.isEmpty)
        else {
            return false
        }
        guard rule != .partial else {
            return failures.allSatisfy { title in
                execution.messages.contains { $0.hasSuffix(title) }
            }
        }
        let named = knownIssues.filter { $0 != Self.expectedFailureWithoutReason }
        guard rule == .exactCount || named.count == knownIssues.count else {
            return false
        }
        let titles = failures + named
        var texts = execution.messages.map(Self.removingLocation)
        for title in titles {
            guard let index = texts.firstIndex(of: title) else {
                return false
            }
            texts.remove(at: index)
        }
        return texts.count == failures.count + knownIssues.count - titles.count
    }

    /// A failure message without the `File.swift:12: ` it opens with.
    private static func removingLocation(_ message: String) -> String {
        message.replacingOccurrences(
            of: #"^[^:\n]+\.\w+:\d+: "#, with: "", options: .regularExpression
        )
    }

    /// The runs of one argument: its repetitions, or the node itself if it has
    /// none.
    private func executions(of argument: TestNode) -> [Execution] {
        let repetitions = (argument.children ?? []).filter { $0.nodeType == "Repetition" }
        return (repetitions.isEmpty ? [argument] : repetitions).map {
            Execution(status: Self.status($0.result), messages: failureMessages(of: $0))
        }
    }

    private func failureMessages(of node: TestNode) -> [String] {
        (node.children ?? [])
            .filter { $0.nodeType == "Failure Message" }
            .compactMap(Self.failureText)
    }

    /// The titles of the failure rows, which are the innermost flagged ones.
    private func failureTitles(in activities: [ActivityNode]) -> [String] {
        activities.filter { $0.isAssociatedWithFailure == true }.flatMap { activity in
            let inner = failureTitles(in: activity.childActivities ?? [])
            return inner.isEmpty ? [activity.title ?? ""] : inner
        }
    }

    private func expectedFailureTitles(in activities: [ActivityNode]) -> [String] {
        activities.flatMap { activity in
            isExpectedFailureRow(activity)
                ? [activity.title ?? ""]
                : expectedFailureTitles(in: activity.childActivities ?? [])
        }
    }

    /// A run's arguments, spelled as the name of their `Arguments` node: the
    /// values with ", " between them.
    private static func argumentName(of run: TestActivities.TestRun) -> String? {
        run.arguments.map { arguments in
            collapsingWhitespace(arguments.compactMap(\.value).joined(separator: ", "))
        }
    }

    /// The `Arguments` node has a space where the run has a line break.
    private static func collapsingWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
