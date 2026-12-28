//
//  ModernResultReader+ArgumentAttempts.swift
//  XCTestHTMLReportCore
//
//  The attempts of a test with arguments, and what its runs add up to (#589,
//  #683, #685).
//

import Foundation

/// One run of one argument.
struct ArgumentAttempt {
    /// The `Repetition`, or the `Arguments` node if it ran once.
    let node: TestNode
    /// The same for all attempts of one argument. Its node, and what the URL
    /// says, because equal arguments share a node.
    let argumentsID: String
    /// `nil` if it is not known which run it is.
    let activities: [ActivityNode]?
}

extension ModernResultReader {
    /// One iteration for each attempt of each argument, if any was repeated, by
    /// their number. The legacy reader lists them the same way.
    ///
    /// The status then follows from them. The result `xcresulttool` gives the
    /// test, and even the argument, does not do: 27.1 calls an argument failed
    /// that a retry rescued, and 27.3 one passed that failed in another of the
    /// merged runs, or has an equal one that passed.
    ///
    /// - Returns: `nil` for any other test, and if some run belongs to no attempt
    ///   for certain. The test then has one iteration, and any failure counts.
    func argumentAttempts(
        of node: TestNode, in runs: [TestActivities.TestRun]?, identifier: String
    ) -> [ParsedIteration]? {
        let configurations = Self.configurations(of: node)
        let parts = configurations.isEmpty ? [node] : configurations
        guard parts.contains(where: hasRepeatedArgument) else {
            return nil
        }
        let (byConfiguration, others) = Self.runs(runs ?? [], by: configurations)
        guard configurations.isEmpty || others.isEmpty else {
            return nil
        }

        var iterations: [ParsedIteration] = []
        var isComplete = true
        for (index, part) in parts.enumerated() {
            let ownRuns = configurations.isEmpty ? runs ?? [] : byConfiguration[index].runs
            guard let attempts = argumentAttempts(of: part, runs: ownRuns) else {
                return nil
            }
            let configuration = configurations.isEmpty
                ? nil : ParsedConfiguration(index: index, name: part.name ?? "")
            // One that ran once is its first attempt, if others had more.
            let single = hasRepeatedArgument(part) ? 1 : nil
            for attempt in attempts {
                // One that was not repeated in its run of a merged bundle has 0.
                let number = Self.repetitionNumber(of: attempt.node).flatMap { $0 == 0 ? nil : $0 }
                isComplete = isComplete && attempt.activities != nil
                iterations.append(parseIteration(
                    attempt.node,
                    number: number ?? single,
                    nodes: attempt.activities ?? [],
                    configuration: configuration,
                    argumentsID: attempt.argumentsID
                ))
            }
        }
        // An unreadable document has been reported already.
        if runs != nil, !isComplete {
            recordMissingRuns(of: identifier)
        }
        return iterations.enumerated()
            .sorted {
                ($0.element.iterationNumber ?? 0, $0.offset)
                    < ($1.element.iterationNumber ?? 0, $1.offset)
            }
            .map(\.element)
    }

    /// The status of a test that has one iteration for all its runs, those of its
    /// arguments or of the configurations of its test plan.
    ///
    /// A failed run counts, whatever the test is called, and so does the result
    /// of the test if no run says why it failed.
    static func outcomeInOneRow(of node: TestNode) -> ParsedStatus {
        let result = status(node.result)
        let configurations = configurations(of: node)
        let runs = (configurations.isEmpty ? [node] : configurations).map { part in
            runNodes(of: part).map { status($0.result) }
        }
        guard result != .failed, !runs.joined().contains(.failed) else {
            return .failed
        }
        guard !arguments(of: node).isEmpty else {
            return result
        }
        // What the configurations add up to is Xcode's to say, as for a test
        // without arguments.
        let outcomes = Set(runs.map(ParsedStatus.ofArguments))
        return outcomes.count == 1 ? outcomes.first ?? result : result
    }

    /// Whether an argument ran more than once. Arguments with one description that
    /// did not share a node too, with a repetition for each. Those have the number
    /// 0, and different URLs.
    private func hasRepeatedArgument(_ node: TestNode) -> Bool {
        (node.children ?? []).filter { $0.nodeType == "Arguments" }.contains { argument in
            let repetitions = (argument.children ?? []).filter { $0.nodeType == "Repetition" }
            let arguments = Set(repetitions.map {
                $0.nodeIdentifierURL.flatMap { TestArgumentURL($0).argumentsID }
            })
            return arguments.count < repetitions.count
                || repetitions.contains { Self.repetitionNumber(of: $0) != 0 }
        }
    }
}
