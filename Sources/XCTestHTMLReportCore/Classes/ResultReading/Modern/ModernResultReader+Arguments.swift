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
    /// one argument after the other (#595).
    ///
    /// Neither document keeps them where an unparameterized test has its own.
    /// The tests document puts a failure message under the `Arguments` node it
    /// belongs to, or under a `Repetition` in that node if the argument ran
    /// more than once. The activities document has one `testRun` per run of
    /// each argument.
    ///
    /// A message is joined only to the rows of its own argument. The runs need
    /// not come in the order of the arguments, and two arguments can fail with
    /// the same text on different lines, so joining them all at once would swap
    /// the lines. Arguments are listed as the runs are, which is the order the
    /// legacy reader has them in.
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
        var messages: [String]
        var activities: [ActivityNode]
    }

    /// One part per argument. Whatever cannot be told apart by argument shares
    /// a last part, so that nothing is lost and no failure is listed twice.
    private func argumentParts(
        of node: TestNode, runs: [TestActivities.TestRun]
    ) -> [ArgumentPart] {
        let status = Self.status(node.result)
        var rest = ArgumentPart(
            status: status, messages: failureMessages(under: node), activities: []
        )
        let arguments = (node.children ?? []).filter { $0.nodeType == "Arguments" }
        // A message on the test itself could be about any of the runs.
        guard rest.messages.isEmpty else {
            rest.messages += arguments.flatMap(failureMessages)
            rest.activities = runs.flatMap { $0.activities ?? [] }
            return [rest]
        }

        // Different arguments can have the same description. Nothing tells
        // their runs apart, so they share a part.
        let argumentsByName = Dictionary(grouping: arguments) {
            Self.collapsingWhitespace($0.name ?? "")
        }
        var parts: [ArgumentPart] = []
        var claimed: Set<String> = []
        for run in runs {
            guard
                let name = Self.argumentName(of: run),
                let sameName = argumentsByName[name]
            else {
                rest.activities += run.activities ?? []
                continue
            }
            guard claimed.insert(name).inserted else {
                continue
            }
            let statuses = Set(sameName.map { Self.status($0.result) })
            parts.append(ArgumentPart(
                status: statuses.count == 1 ? statuses.first ?? status : status,
                messages: sameName.flatMap(failureMessages),
                activities: runs
                    .filter { Self.argumentName(of: $0) == name }
                    .flatMap { $0.activities ?? [] }
            ))
        }
        rest.messages = arguments
            .filter { !claimed.contains(Self.collapsingWhitespace($0.name ?? "")) }
            .flatMap(failureMessages)
        return parts + [rest]
    }

    /// The failure messages of a node and of its repetitions.
    private func failureMessages(under node: TestNode) -> [String] {
        (node.children ?? []).flatMap { child -> [String] in
            switch child.nodeType {
            case "Failure Message": return [Self.failureText(of: child)].compactMap { $0 }
            case "Repetition": return failureMessages(under: child)
            default: return []
            }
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
