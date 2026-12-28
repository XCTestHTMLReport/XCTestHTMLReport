//
//  ModernResultReader+Configurations.swift
//  XCTestHTMLReportCore
//
//  What a test did in each configuration of its test plan (#611, #619, #620).
//

import Foundation

extension ModernResultReader {
    /// The nodes that hold what a test did in each configuration of its test
    /// plan. A bundle with a single configuration has none.
    static func configurations(of node: TestNode) -> [TestNode] {
        (node.children ?? []).filter { $0.nodeType == "Test Plan Configuration" }
    }

    /// The nodes that stand for one run each: the repetitions of the test or
    /// configuration, or of each of its arguments. What was not repeated is one
    /// run itself.
    static func runNodes(of node: TestNode) -> [TestNode] {
        let children = node.children ?? []
        let arguments = children.filter { $0.nodeType == "Arguments" }
        guard arguments.isEmpty else {
            return arguments.flatMap(runNodes)
        }
        let repetitions = children.filter { $0.nodeType == "Repetition" }
        return repetitions.isEmpty ? [node] : repetitions
    }

    /// How long all runs in all configurations took together, or `nil` where the
    /// document times none of them, or there are no configurations.
    static func configurationsDuration(of node: TestNode) -> TimeInterval? {
        let durations = configurations(of: node).flatMap(runNodes).compactMap(\.durationInSeconds)
        return durations.isEmpty ? nil : durations.reduce(0, +)
    }

    /// The runs of each configuration, and those of none of them.
    static func runs(
        _ runs: [TestActivities.TestRun], by configurations: [TestNode]
    ) -> (
        byConfiguration: [(configuration: TestNode, runs: [TestActivities.TestRun])],
        others: [TestActivities.TestRun]
    ) {
        let byID = Dictionary(grouping: runs) { $0.testPlanConfiguration?.configurationId }
        let known = Set(configurations.map(\.nodeIdentifier))
        return (
            configurations.map { ($0, byID[$0.nodeIdentifier] ?? []) },
            runs.filter { !known.contains($0.testPlanConfiguration?.configurationId) }
        )
    }

    /// Whether the report lists the attempts of the test one by one. As with a
    /// single configuration, it does for a test that was repeated and takes no
    /// arguments.
    static func listsAttempts(_ configurations: [TestNode]) -> Bool {
        let types = Set(configurations.flatMap { $0.children ?? [] }.map(\.nodeType))
        return types.contains("Repetition") && !types.contains("Arguments")
    }

    /// The attempts in every configuration, by their number, and those with the
    /// same number in the order of the configurations. A test need not have been
    /// repeated in each: with `-retry-tests-on-failure` it is only where it
    /// failed.
    func attempts(
        in configurations: [TestNode], runs: [TestActivities.TestRun]?, of identifier: String
    ) -> [ParsedIteration] {
        let (byConfiguration, others) = Self.runs(runs ?? [], by: configurations)
        if !others.isEmpty {
            recordMissingRuns(of: identifier)
        }
        return byConfiguration.enumerated()
            .flatMap { index, own -> [ParsedIteration] in
                let (node, ownRuns) = own
                let configuration = ParsedConfiguration(index: index, name: node.name ?? "")
                let repetitions = (node.children ?? []).filter { $0.nodeType == "Repetition" }
                let expectedCount = max(repetitions.count, 1)
                // Too few repetitions are reported where one is looked for.
                if runs != nil, others.isEmpty,
                   ownRuns.count > expectedCount || ownRuns.isEmpty && repetitions.isEmpty
                {
                    recordMissingRuns(of: identifier)
                }
                guard repetitions.isEmpty else {
                    return attempts(
                        repetitions, in: runs == nil ? nil : ownRuns, of: identifier,
                        configuration: configuration
                    )
                }
                return [parseIteration(
                    node, number: nil, nodes: ownRuns.first?.activities ?? [],
                    configuration: configuration
                )]
            }
            .enumerated()
            .sorted {
                ($0.element.iterationNumber ?? 0, $0.offset)
                    < ($1.element.iterationNumber ?? 0, $1.offset)
            }
            .map(\.element)
    }

    /// Records a fault if a configuration has fewer runs in the activities than
    /// the tests document tells of, because their steps are then missing. One
    /// too many in another does not make up for that.
    func reportMissingRuns(
        of configurations: [TestNode], in runs: [TestActivities.TestRun]?, of identifier: String
    ) {
        // An unreadable document has been reported already.
        guard let runs else {
            return
        }
        let (byConfiguration, others) = Self.runs(runs, by: configurations)
        let missingCount = byConfiguration.reduce(0) { count, own in
            count + max(0, Self.runNodes(of: own.configuration).count - own.runs.count)
        }
        // The steps of the others are in the report too.
        if missingCount > others.count {
            recordMissingRuns(of: identifier)
        }
    }

    private func recordMissingRuns(of identifier: String) {
        Logger.warning(
            "Activities document for \(identifier) does not have the runs of each configuration"
        )
        faultCollector.record(.missingActivities, identifier)
    }
}
