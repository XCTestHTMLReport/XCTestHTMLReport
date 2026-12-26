//
//  ModernResultReader+Arguments.swift
//  XCTestHTMLReportCore
//
//  What each argument of a parameterized Swift Testing test did, and what a test
//  did in each configuration of its test plan, gathered into the one row the
//  test has in the report.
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
    /// A test plan with several configurations puts one more level around all of
    /// this, for every test: a `Test Plan Configuration` node (#611). See
    /// `configurationParts(of:runs:)`.
    ///
    /// - Parameter iteration: The test read from `node` alone, which has the
    ///   status and the duration.
    func addingRuns(
        _ runs: [TestActivities.TestRun],
        of node: TestNode,
        to iteration: ParsedIteration
    ) -> ParsedIteration {
        let hasConfigurations = !Self.configurations(of: node).isEmpty
        let allParts = hasConfigurations
            ? configurationParts(of: node, runs: runs) : argumentParts(of: node, runs: runs).all
        let parts = allParts.map { part in
            var joined = joiningFailureMessages(
                part.messages, into: part.activities, status: part.status
            )
            // Skipped in one configuration only. The reason is no failure, and
            // in a test that was not skipped it would be taken for one.
            if hasConfigurations, part.status == .skipped, iteration.status != .skipped {
                joined = joined.map(Self.withoutFailureFlag)
            }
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
        let messages: [FailureMessage]
        let activities: [ActivityNode]
    }

    /// One run as the tests document has it.
    private struct Execution {
        let status: ParsedStatus
        let messages: [FailureMessage]
        /// The texts of the messages with a location of their own. From Xcode
        /// 27.1 on those are the real failures, and a known issue has none.
        /// Empty with an older Xcode.
        let locatedTexts: [String]
    }

    /// One run as the activities document has it.
    private struct Run {
        let name: String?
        let activities: [ActivityNode]
        let failures: [String]
        let knownIssues: [String]
    }

    /// The nodes that hold what a test did in each configuration of its test
    /// plan. A bundle with a single configuration has none.
    static func configurations(of node: TestNode) -> [TestNode] {
        (node.children ?? []).filter { $0.nodeType == "Test Plan Configuration" }
    }

    private static func withoutFailureFlag(_ activity: ParsedActivity) -> ParsedActivity {
        ParsedActivity(
            title: activity.title,
            isFailure: false,
            start: activity.start,
            attachments: activity.attachments,
            subActivities: activity.subActivities
        )
    }

    /// The parts of each configuration, one configuration after the other, as
    /// the legacy reader has them.
    ///
    /// The row is one test's, not one per configuration. So it has the steps of
    /// the test's first run, and of each other run that failed or was skipped.
    private func configurationParts(
        of node: TestNode, runs: [TestActivities.TestRun]
    ) -> [ArgumentPart] {
        let configurations = Self.configurations(of: node)
        let parts = configurations.flatMap { configuration -> [ArgumentPart] in
            let own = runs.enumerated().filter {
                $0.element.testPlanConfiguration?.configurationId == configuration.nodeIdentifier
            }
            let parts = argumentParts(of: configuration, runs: own.map(\.element))
            return zip(own, parts.placed).compactMap { run, part in
                part.flatMap { run.offset == 0 || hasReason($0) ? $0 : nil }
            } + [parts.rest]
        }
        // Should the first run be of no known configuration, its steps stay.
        guard
            let first = runs.first,
            !configurations.contains(where: {
                $0.nodeIdentifier == first.testPlanConfiguration?.configurationId
            })
        else {
            return parts
        }
        return [ArgumentPart(
            status: Self.status(node.result), messages: [], activities: first.activities ?? []
        )] + parts
    }

    /// Whether a run says why it failed or was skipped.
    private func hasReason(_ part: ArgumentPart) -> Bool {
        part.status == .failed || part.status == .skipped
            || !failureTitles(in: part.activities).isEmpty
    }

    /// The part of each run, in the order of the runs, `nil` where it cannot be
    /// told. All of those share the last part, so that nothing is lost and no
    /// failure is listed twice.
    private struct ArgumentParts {
        let placed: [ArgumentPart?]
        let rest: ArgumentPart

        var all: [ArgumentPart] {
            placed.compactMap { $0 } + [rest]
        }
    }

    /// What the runs below a node did, by the name of their argument. Several
    /// can have the same. It is `nil` for a test without arguments, which has its
    /// messages or repetitions right in the node.
    private func executionsByArgument(
        of node: TestNode
    ) -> (names: [String?], executions: [String?: [Execution]]) {
        let arguments = (node.children ?? []).filter { $0.nodeType == "Arguments" }
        guard !arguments.isEmpty else {
            return ([nil], [nil: executions(of: node)])
        }
        let named = arguments.map { (name: Self.collapsingWhitespace($0.name ?? ""), node: $0) }
        return (
            named.map(\.name),
            Dictionary(grouping: named) { $0.name }
                .mapValues { $0.flatMap { executions(of: $0.node) } }
        )
    }

    /// Whether a node, a test or one of its `Device` nodes, tells of just these
    /// runs: each has the result and the texts of another execution, and no
    /// execution is left over.
    func tells(_ node: TestNode, of runs: [TestActivities.TestRun]) -> Bool {
        let configurations = Self.configurations(of: node)
        guard configurations.isEmpty else {
            let own = Dictionary(grouping: runs) { $0.testPlanConfiguration?.configurationId }
            return Set(own.keys).isSubset(of: configurations.map(\.nodeIdentifier))
                && configurations.allSatisfy { tells($0, of: own[$0.nodeIdentifier] ?? []) }
        }
        // The activities do not show a skip, so its message has no row to fit.
        var pending = executionsByArgument(of: node).executions.mapValues { executions in
            executions.map {
                $0.status == .skipped
                    ? Execution(status: .skipped, messages: [], locatedTexts: []) : $0
            }
        }
        var unmatched = runs.map(run)
        for rule in [MatchRule.exactTexts, .exactCount] {
            unmatched.removeAll { run in
                let match = pending[run.name]?.firstIndex { matches($0, run, by: rule) }
                return match.map { pending[run.name]?.remove(at: $0) } != nil
            }
        }
        return unmatched.isEmpty && pending.values.allSatisfy(\.isEmpty)
    }

    /// Whether a row of these runs has the text of a known issue. Without one,
    /// the report does not show the text at all.
    func nameKnownIssues(_ runs: [TestActivities.TestRun]) -> Bool {
        runs.map(run).contains { run in
            run.knownIssues.contains { $0 != Self.expectedFailureWithoutReason }
        }
    }

    private func run(_ run: TestActivities.TestRun) -> Run {
        let activities = run.activities ?? []
        return Run(
            name: Self.argumentName(of: run),
            activities: activities,
            failures: failureTitles(in: activities),
            knownIssues: expectedFailureTitles(in: activities)
        )
    }

    /// - Parameter node: A parameterized test, or a configuration of any test.
    private func argumentParts(
        of node: TestNode, runs: [TestActivities.TestRun]
    ) -> ArgumentParts {
        let children = node.children ?? []
        var (names, pending) = executionsByArgument(of: node)
        var parts = [ArgumentPart?](repeating: nil, count: runs.count)

        // A message on the test itself could be about any of the runs.
        let holdsRuns = children.contains { ["Arguments", "Repetition"].contains($0.nodeType) }
        let ownMessages = holdsRuns ? failureMessages(of: node) : []
        if ownMessages.isEmpty {
            pair(runs, with: &pending, into: &parts)
        }

        let status = Self.status(node.result)
        let unplaced = names.flatMap { pending.removeValue(forKey: $0) ?? [] }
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
        return ArgumentParts(placed: parts, rest: rest)
    }

    /// Finds the execution each run is, among those of its argument.
    ///
    /// By what happened in it before position: the two documents list the runs
    /// of a merged bundle in different orders. Position decides between
    /// executions that fit equally well. Runs that match nothing are taken in
    /// order, and only if there is an execution for each.
    private func pair(
        _ runs: [TestActivities.TestRun],
        with pending: inout [String?: [Execution]],
        into parts: inout [ArgumentPart?]
    ) {
        let runs = runs.map(run)
        var unmatched = Array(runs.indices)
        // The surest matches first, so that no run takes the messages of
        // another that fits them better.
        for rule in MatchRule.allCases {
            unmatched.removeAll { index in
                let run = runs[index]
                guard
                    let match = pending[run.name]?
                        .firstIndex(where: { matches($0, run, by: rule) }),
                    let execution = pending[run.name]?.remove(at: match)
                else {
                    return false
                }
                parts[index] = ArgumentPart(
                    status: execution.status,
                    messages: execution.messages,
                    activities: run.activities
                )
                return true
            }
        }
        let leftOver = Dictionary(grouping: unmatched) { runs[$0].name }
        for (name, indices) in leftOver where pending[name]?.count == indices.count {
            for (index, execution) in zip(indices, pending.removeValue(forKey: name) ?? []) {
                parts[index] = ArgumentPart(
                    status: execution.status,
                    messages: execution.messages,
                    activities: runs[index].activities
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

    /// Whether a run can be this execution: the same result, and a message for
    /// each failure row.
    private func matches(_ execution: Execution, _ run: Run, by rule: MatchRule) -> Bool {
        let failures = run.failures
        let knownIssues = run.knownIssues
        guard
            (execution.status == .failed) == !failures.isEmpty,
            (execution.status == .expectedFailure) == (failures.isEmpty && !knownIssues.isEmpty),
            // Else a known issue here could pass for a real failure of the run.
            execution.locatedTexts.isEmpty || execution.locatedTexts.sorted() == failures.sorted()
        else {
            return false
        }
        guard rule != .partial else {
            return failures.allSatisfy { title in
                execution.messages.contains { $0.text.hasSuffix(title) }
            }
        }
        let named = knownIssues.filter { $0 != Self.expectedFailureWithoutReason }
        guard rule == .exactCount || named.count == knownIssues.count else {
            return false
        }
        let titles = failures + named
        var texts = execution.messages.map { Self.removingLocation($0.text) }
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

    /// The runs of one argument or configuration: its repetitions, or the node
    /// itself if it has none.
    ///
    /// Arguments with the same description share a node. It lists them by
    /// repetition, but the activities document has all runs of the first, then
    /// all of the second, so the repetitions are put in that order.
    private func executions(of argument: TestNode) -> [Execution] {
        let repetitions = (argument.children ?? []).filter { $0.nodeType == "Repetition" }
        let ordered = Dictionary(grouping: repetitions, by: Self.duplicateNumber)
            .sorted { $0.key < $1.key }
            .flatMap(\.value)
        return (ordered.isEmpty ? [argument] : ordered).map { node in
            Execution(
                status: Self.status(node.result),
                messages: failureMessages(of: node),
                locatedTexts: (node.children ?? [])
                    .filter { $0.nodeType == "Failure Message" && $0.sourceLocation != nil }
                    .compactMap(\.name)
            )
        }
    }

    /// Which of the arguments with the same description a repetition is of, from
    /// the `&disc=1` its URL ends in. The first has none, and neither does a
    /// bundle that does not say, whose repetitions so stay in their order.
    private static func duplicateNumber(of repetition: TestNode) -> Int {
        guard
            let url = repetition.nodeIdentifierURL,
            let key = url.range(of: "&disc=", options: .backwards)
        else {
            return 0
        }
        return Int(url[key.upperBound...]) ?? 0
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
