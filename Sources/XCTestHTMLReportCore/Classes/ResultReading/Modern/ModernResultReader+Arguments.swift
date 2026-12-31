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
    /// - Parameter iteration: The test read from `node` alone, which with a single
    ///   configuration has the duration.
    func addingRuns(
        _ runs: [TestActivities.TestRun],
        of node: TestNode,
        to iteration: ParsedIteration
    ) -> ParsedIteration {
        let status = Self.outcomeInOneRow(of: node)
        let hasConfigurations = !Self.configurations(of: node).isEmpty
        let allParts = hasConfigurations
            ? configurationParts(of: node, runs: runs) : argumentParts(of: node, runs: runs)
        let parts = allParts.map { part in
            var joined = joiningFailureMessages(
                part.messages, into: part.activities, status: part.status
            )
            // Skipped in one configuration only. The reason is no failure, and
            // in a test that was not skipped it would be taken for one.
            if hasConfigurations, part.status == .skipped, status != .skipped {
                joined.timeline = joined.timeline.map(Self.withoutFailureFlag)
                joined.steps = joined.steps.map(Self.withoutFailureFlag)
            }
            return (
                activities: hoistingFailureRows(joined.timeline),
                steps: nestingFailureRows(joined.steps),
                reasons: joined.reasons
            )
        }
        return ParsedIteration(
            iterationNumber: iteration.iterationNumber,
            status: status,
            // The test's own is the average of its configurations.
            duration: Self.configurationsDuration(of: node) ?? iteration.duration,
            activities: parts.flatMap(\.activities),
            steps: parts.flatMap(\.steps),
            expectedFailureReasons: parts.flatMap(\.reasons)
        )
    }

    /// Failure messages, and the activities they may be about.
    private struct ArgumentPart {
        let status: ParsedStatus
        let messages: [FailureMessage]
        let activities: [ActivityNode]
        /// Set if it is one run whose result is known.
        var execution: Execution?
    }

    /// One run as the tests document has it.
    private struct Execution {
        let status: ParsedStatus
        let messages: [FailureMessage]
        /// The texts of all messages, without a location.
        let texts: [String]
        /// The texts of the messages with a location of their own. From Xcode
        /// 27.1 on those are the real failures, and a known issue has none.
        /// Empty with an older Xcode.
        let locatedTexts: [String]
        /// Those, and the ones without a location that are known to be no known
        /// issue, such as a crash or an exceeded time limit.
        let realTexts: [String]
        /// The texts of its known issues that were given no reason. Their message
        /// opens with a location, and their row does not have the text. `nil` if
        /// it is not known which messages are known issues.
        let textsWithoutReason: [String]?
        /// Its warnings and runtime issues. Their rows look like a known
        /// issue's. Two or more are the one text `severalWarnings`.
        var warnings: [String]
        /// Its number in its own test run, from 1, or 0 if it was not repeated.
        let number: Int?
        /// Where it comes from, and its position there among the repetitions.
        let node: TestNode
        let position: Int
        /// See `ArgumentAttempt.argumentsID`.
        var argumentsID = ""
    }

    /// One run as the activities document has it.
    private struct Run {
        /// Which argument it is of.
        var key: ArgumentKey?
        let activities: [ActivityNode]
        let failures: [String]
        let knownIssues: [String]
    }

    private static func withoutFailureFlag(_ activity: ParsedActivity) -> ParsedActivity {
        ParsedActivity(
            title: activity.title,
            isFailure: false,
            start: activity.start,
            attachments: activity.attachments,
            subActivities: activity.subActivities,
            details: activity.details,
            failureContent: activity.failureContent
        )
    }

    /// The parts of each configuration, one configuration after the other, as
    /// the legacy reader has them.
    ///
    /// The row is one test's, not one per configuration, so it has the steps of
    /// every run (#620).
    private func configurationParts(
        of node: TestNode, runs: [TestActivities.TestRun]
    ) -> [ArgumentPart] {
        let (byConfiguration, others) = Self.runs(runs, by: Self.configurations(of: node))
        var parts: [ArgumentPart] = []
        // Should some runs be of no known configuration, they are of one without
        // runs. Failures are looked for in all of those, so none is listed twice.
        var failures: [FailureMessage] = []
        for (configuration, own) in byConfiguration {
            let ownParts = argumentParts(of: configuration, runs: own)
            if own.isEmpty, !others.isEmpty, Self.status(configuration.result) == .failed {
                failures += ownParts.flatMap(\.messages)
            } else {
                parts += ownParts
            }
        }
        return others.isEmpty ? parts : parts + [ArgumentPart(
            status: Self.status(node.result),
            messages: failures,
            activities: others.flatMap { $0.activities ?? [] }
        )]
    }

    /// The runs as both documents have them.
    private struct RunsByArgument {
        let runs: [Run]
        /// The key of each `Arguments` node. Several can have the same. It is
        /// `nil` for a test without arguments, which has its messages or
        /// repetitions right in the node.
        let keys: [ArgumentKey?]
        /// What the runs with each key did.
        let executions: [ArgumentKey?: [Execution]]
    }

    private func runsByArgument(
        _ runs: [TestActivities.TestRun], of node: TestNode
    ) -> RunsByArgument {
        let arguments = (node.children ?? []).filter { $0.nodeType == "Arguments" }
        var keys = Self.argumentKeys(of: runs, and: arguments)
        var keyedRuns = zip(runs, keys.runs).map { run($0, key: $1) }
        guard !arguments.isEmpty else {
            return RunsByArgument(
                runs: keyedRuns, keys: [nil], executions: [nil: executions(of: node)]
            )
        }
        let own = arguments.enumerated().map { index, argument in
            executions(of: argument).map { execution in
                var execution = execution
                let url = execution.node.nodeIdentifierURL.map(TestArgumentURL.init)
                execution.argumentsID = "\(index) " + (url?.argumentsID ?? "")
                return execution
            }
        }
        let runsByName = Dictionary(grouping: keyedRuns.indices) {
            keyedRuns[$0].key?.withoutPosition
        }
        for (name, nodes) in Dictionary(
            grouping: own.indices,
            by: { keys.nodes[$0].withoutPosition }
        )
            where nodes.contains(where: { keys.nodes[$0].position > 0 })
        {
            let indices = runsByName[name] ?? []
            let orderedCount = nodes.reduce(0) { count, node in
                let ownRuns = indices.map { keyedRuns[$0] }.filter { $0.key == keys.nodes[node] }
                return count + fittingCount(of: ownRuns, to: own[node])
            }
            // By what happened in them, more runs fit without the order of the
            // nodes. So it is none.
            if fittingCount(
                of: indices.map { keyedRuns[$0] }, to: nodes.flatMap { own[$0] }
            ) > orderedCount {
                nodes.forEach { keys.nodes[$0] = name }
                indices.forEach { keyedRuns[$0].key = name }
            }
        }
        return RunsByArgument(
            runs: keyedRuns, keys: keys.nodes,
            executions: Dictionary(grouping: zip(keys.nodes, own)) { $0.0 }
                .mapValues { $0.flatMap(\.1) }
        )
    }

    /// Whether each run has the result and the texts of another execution, and no
    /// execution is left over.
    private func fits(_ runs: [Run], _ executions: [Execution]) -> Bool {
        runs.count == executions.count && fittingCount(of: runs, to: executions) == runs.count
    }

    /// How many runs at most have the result and the texts of another execution.
    private func fittingCount(of runs: [Run], to executions: [Execution]) -> Int {
        assignment(of: runs, to: Self.droppingTextsWithoutRow(executions, of: runs))
            .compactMap { $0 }.count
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
        let own = runsByArgument(runs, of: node)
        let runsByKey = Dictionary(grouping: own.runs, by: \.key)
        return Set(runsByKey.keys) == Set(own.executions.keys)
            && own.executions.allSatisfy { key, executions in
                fits(runsByKey[key] ?? [], executions)
            }
    }

    /// Like `tells(_:of:)`, but the row of any warning may be missing. So that is no
    /// reason to refuse a node, while a row that the node does not explain still is.
    func mayTell(_ node: TestNode, of runs: [TestActivities.TestRun]) -> Bool {
        let configurations = Self.configurations(of: node)
        guard configurations.isEmpty else {
            let own = Dictionary(grouping: runs) { $0.testPlanConfiguration?.configurationId }
            return Set(own.keys).isSubset(of: configurations.map(\.nodeIdentifier))
                && configurations.allSatisfy { mayTell($0, of: own[$0.nodeIdentifier] ?? []) }
        }
        let own = runsByArgument(runs, of: node)
        // What orders arguments with the same description can be a warning too.
        let runsByName = Dictionary(grouping: own.runs) { $0.key?.withoutPosition }
        let executionsByName = Dictionary(
            own.executions.map { ($0.key?.withoutPosition, $0.value) }, uniquingKeysWith: +
        )
        return Set(runsByName.keys) == Set(executionsByName.keys)
            && executionsByName.allSatisfy { name, executions in
                let runs = runsByName[name] ?? []
                return runs.count == executions.count
                    && !assignment(of: runs, to: executions, by: [.missingWarnings]).contains(nil)
            }
    }

    /// Whether a run can be a repetition of a test without arguments, by their
    /// indices. If only roughly, the repetition can have messages without a row.
    func fitting(
        of runs: [TestActivities.TestRun], to repetitions: [TestNode]
    ) -> (_ run: Int, _ repetition: Int, _ roughly: Bool) -> Bool {
        let runs = runs.map { run($0) }
        let executions = Self.droppingTextsWithoutRow(
            repetitions.flatMap(executions), of: runs
        )
        return { run, repetition, roughly in
            let rules = Self.closeRules + (roughly ? [.partial] : [])
            return rules.contains { matches(executions[repetition], runs[run], by: $0) }
        }
    }

    /// An assignment of runs to executions to start from.
    private struct KnownAssignment {
        private(set) var executionOfRun: [Int?]
        private(set) var runOfExecution: [Int?]
        let certainRunOfExecution: [Int?]

        /// - Parameters:
        ///   - certain: The execution of each run that keeps it.
        ///   - usual: The execution of each run otherwise. It keeps it if that is
        ///     free, and no run needs it that could have no other.
        init(certain: [Int?], usual: [Int?], executionCount: Int) {
            executionOfRun = usual.map { _ in nil }
            runOfExecution = [Int?](repeating: nil, count: executionCount)
            for case let (run, index?) in zip(certain.indices, certain) {
                executionOfRun[run] = index
                runOfExecution[index] = run
            }
            certainRunOfExecution = runOfExecution
            for case let (run, index?) in zip(usual.indices, usual)
                where executionOfRun[run] == nil && runOfExecution[index] == nil
            {
                executionOfRun[run] = index
                runOfExecution[index] = run
            }
        }
    }

    /// The execution of each run by its texts, `nil` for a run left without one.
    ///
    /// The surest matches come first, so that no run takes the messages of
    /// another that fits them better. That alone can leave a run without one,
    /// because an execution with several warnings fits many runs. So a run then
    /// takes that of another which can have another. Not recursive: a test can
    /// have thousands of attempts, and the stack of a thread does not hold a call
    /// for each.
    ///
    /// - Parameter known: What is known before the search.
    private func assignment(
        of runs: [Run], to executions: [Execution], known: KnownAssignment? = nil,
        by rules: [MatchRule] = closeRules
    ) -> [Int?] {
        var runOfExecution: [Int?] = known?.runOfExecution ?? executions.map { _ in nil }
        var executionOfRun: [Int?] = known?.executionOfRun ?? runs.map { _ in nil }
        // What a search reached in vain leads nowhere in a later one either, and
        // none may go through what is certain.
        var reachedInVain = known?.certainRunOfExecution ?? runOfExecution
        func firstFree(for run: Int, by rules: [MatchRule]) -> Int? {
            executions.indices.first { index in
                runOfExecution[index] == nil
                    && rules.contains { matches(executions[index], runs[run], by: $0) }
            }
        }
        for rule in rules {
            for run in runs.indices where executionOfRun[run] == nil {
                if let index = firstFree(for: run, by: [rule]) {
                    runOfExecution[index] = run
                    executionOfRun[run] = index
                }
            }
        }
        for start in runs.indices where executionOfRun[start] == nil {
            var reachedFrom = reachedInVain
            var queue = [start]
            var next = 0
            var free: Int?
            while free == nil, next < queue.count {
                let run = queue[next]
                next += 1
                free = firstFree(for: run, by: rules)
                if let free {
                    reachedFrom[free] = run
                    continue
                }
                for index in executions.indices where reachedFrom[index] == nil {
                    if let other = runOfExecution[index],
                       rules.contains(where: { matches(executions[index], runs[run], by: $0) })
                    {
                        reachedFrom[index] = run
                        queue.append(other)
                    }
                }
            }
            if free == nil {
                reachedInVain = reachedFrom
            }
            // Each run on the way takes the execution it reached.
            while let index = free, let run = reachedFrom[index] {
                free = executionOfRun[run]
                runOfExecution[index] = run
                executionOfRun[run] = index
            }
        }
        return executionOfRun
    }

    /// Whether a row of these runs has the text of a known issue. Without one,
    /// the report does not show the text at all.
    func nameKnownIssues(_ runs: [TestActivities.TestRun]) -> Bool {
        runs.map { run($0) }.contains { run in
            run.knownIssues.contains { $0 != Self.expectedFailureWithoutReason }
        }
    }

    private func run(_ run: TestActivities.TestRun, key: ArgumentKey? = nil) -> Run {
        let activities = run.activities ?? []
        return Run(
            key: key,
            activities: activities,
            failures: failureTitles(in: activities),
            knownIssues: expectedFailureTitles(in: activities)
        )
    }

    /// What the runs of a test or configuration are, as far as it can be told.
    private struct PlacedRuns {
        /// The part of each run, `nil` where its result is not known.
        let parts: [ArgumentPart?]
        /// The results that no run is known to have.
        let unplaced: [Execution]
        /// Messages that could be about any of the runs.
        let ownMessages: [FailureMessage]
    }

    private func placing(
        _ runs: [TestActivities.TestRun], of node: TestNode
    ) -> PlacedRuns {
        let children = node.children ?? []
        let own = runsByArgument(runs, of: node)
        var pending = own.executions
        var parts = [ArgumentPart?](repeating: nil, count: runs.count)

        // A message on the test itself could be about any of the runs.
        let holdsRuns = children.contains { ["Arguments", "Repetition"].contains($0.nodeType) }
        let ownMessages = holdsRuns ? failureMessages(of: node) : []
        if ownMessages.isEmpty {
            pair(own.runs, from: runs, with: &pending, into: &parts)
        }

        return PlacedRuns(
            parts: parts,
            unplaced: own.keys.flatMap { pending.removeValue(forKey: $0) ?? [] },
            ownMessages: ownMessages
        )
    }

    /// The part of each run, in the order of the runs, where it can be told. All
    /// others share the last part, so that nothing is lost and no failure is
    /// listed twice.
    ///
    /// - Parameter node: A parameterized test, or a configuration of any test.
    private func argumentParts(
        of node: TestNode, runs: [TestActivities.TestRun]
    ) -> [ArgumentPart] {
        let placed = placing(runs, of: node)
        let status = Self.status(node.result)
        let rest = ArgumentPart(
            status: status,
            // A known issue is no failure, and here nothing would tell its
            // message from one, unless the test had nothing else.
            messages: placed.ownMessages + placed.unplaced
                .filter { status == .expectedFailure || $0.status != .expectedFailure }
                .flatMap(\.messages),
            activities: zip(runs, placed.parts)
                .filter { $0.1 == nil }
                .flatMap { $0.0.activities ?? [] }
        )
        return placed.parts.compactMap { $0 } + [rest]
    }

    /// Every attempt of every argument: those whose run is known in the order of
    /// the runs, then the others, without activities.
    ///
    /// - Returns: `nil` if a run or a message belongs to no attempt for certain.
    func argumentAttempts(
        of node: TestNode, runs: [TestActivities.TestRun]
    ) -> [ArgumentAttempt]? {
        let placed = placing(runs, of: node)
        let known = placed.parts.compactMap { part in
            part?.execution.map { ($0, part?.activities) }
        }
        guard placed.ownMessages.isEmpty, known.count == runs.count else {
            return nil
        }
        return (known + placed.unplaced.map { ($0, nil) }).map { execution, activities in
            ArgumentAttempt(
                node: execution.node, argumentsID: execution.argumentsID, activities: activities
            )
        }
    }

    /// Finds the execution each run is, among those of its argument.
    ///
    /// By position where the two documents list them in the same order, else by
    /// what happened in it: a merged bundle can have them in different orders.
    /// There, the names and numbers of the repetitions can make some certain.
    /// Position only decides between executions that fit equally well.
    /// Runs that match nothing are taken in order, and only if there is an
    /// execution for each.
    private func pair(
        _ runs: [Run],
        from testRuns: [TestActivities.TestRun],
        with pending: inout [ArgumentKey?: [Execution]],
        into parts: inout [ArgumentPart?]
    ) {
        var unmatched = Array(runs.indices)
        func place(_ index: Int, _ execution: Execution) {
            parts[index] = ArgumentPart(
                status: execution.status,
                messages: execution.messages,
                activities: runs[index].activities,
                execution: execution
            )
        }
        pairByPosition(runs, with: &pending, place)
        unmatched.removeAll { parts[$0] != nil }
        for (key, indices) in Dictionary(grouping: unmatched, by: { runs[$0].key }) {
            let executions = pending[key] ?? []
            let own = indices.map { runs[$0] }
            var assigned = assignment(of: own, to: executions)
            // If each run fits by what happened in it, an order in which some only
            // fit roughly is none.
            if let orders = executionOrders(
                of: indices.map { testRuns[$0] }, among: executions,
                mayFitRoughly: assigned.contains(nil)
            ) {
                assigned = orders.correcting(assignment(of: own, to: executions, known: .init(
                    certain: orders.certain, usual: assigned, executionCount: executions.count
                )))
            }
            for case let (index, own?) in zip(indices, assigned) {
                place(index, executions[own])
            }
            let taken = Set(assigned)
            pending[key] = executions.indices.filter { !taken.contains($0) }
                .map { executions[$0] }
        }
        unmatched.removeAll { parts[$0] != nil }
        unmatched.removeAll { index in
            let run = runs[index]
            guard
                let match = pending[run.key]?
                    .firstIndex(where: { matches($0, run, by: .partial) }),
                let execution = pending[run.key]?.remove(at: match)
            else {
                return false
            }
            place(index, execution)
            return true
        }
        let leftOver = Dictionary(grouping: unmatched) { runs[$0].key }
        for (key, indices) in leftOver where pending[key]?.count == indices.count {
            zip(indices, pending.removeValue(forKey: key) ?? []).forEach(place)
        }
    }

    /// Which executions of one argument each of its runs can be. `nil` if nothing
    /// is known of their order.
    private func executionOrders(
        of runs: [TestActivities.TestRun], among executions: [Execution], mayFitRoughly: Bool
    ) -> AttemptOrders? {
        let inDocument = executions.indices.sorted {
            executions[$0].position < executions[$1].position
        }
        // Several nodes with this name each have an order of their own.
        guard inDocument.map({ executions[$0].position }) == Array(executions.indices) else {
            return nil
        }
        let orders = attemptOrders(
            of: runs, among: inDocument.map { executions[$0].node }, mayFitRoughly: mayFitRoughly
        )
        return orders.map { orders in
            AttemptOrders(possible: orders.possible.map { Set($0.map { inDocument[$0] }) })
        }
    }

    /// Places the runs of each argument whose executions are certain to be in the
    /// same order. The other executions lose each warning that no run of the
    /// argument has a row of, because it tells none of them apart.
    private func pairByPosition(
        _ runs: [Run],
        with pending: inout [ArgumentKey?: [Execution]],
        _ place: (Int, Execution) -> Void
    ) {
        for (key, indices) in Dictionary(grouping: runs.indices, by: { runs[$0].key }) {
            guard let executions = pending[key] else {
                continue
            }
            if executions.count == indices.count, Self.isRunOrder(executions),
               zip(indices, executions).allSatisfy({ matches($1, runs[$0], by: .position) })
            {
                zip(indices, executions).forEach(place)
                pending[key] = nil
                continue
            }
            pending[key] = Self.droppingWarningsWithoutRow(
                executions, of: indices.map { runs[$0] }
            )
        }
    }

    /// The executions of one argument without the texts that no row can have.
    /// The activities do not show a skip, so its message is one of them.
    private static func droppingTextsWithoutRow(
        _ executions: [Execution], of runs: [Run]
    ) -> [Execution] {
        droppingWarningsWithoutRow(executions.map {
            $0.status != .skipped ? $0 : Execution(
                status: .skipped, messages: [], texts: [], locatedTexts: [], realTexts: [],
                textsWithoutReason: [], warnings: $0.warnings, number: $0.number,
                node: $0.node, position: $0.position
            )
        }, of: runs)
    }

    /// The executions of one argument with their warnings as the rows have them, and
    /// without each that none of its runs has a row of.
    ///
    /// The tool of Xcode 26 opens a warning with its location, but not its row. That
    /// of 27.1 does so with neither, but the text of a warning can look like it.
    private static func droppingWarningsWithoutRow(
        _ executions: [Execution], of runs: [Run]
    ) -> [Execution] {
        var rows = Set(runs.flatMap(\.knownIssues))
        if runs.contains(where: { $0.knownIssues.count > 1 }) {
            rows.insert(severalWarnings)
        }
        return executions.map { execution in
            var execution = execution
            execution.warnings = execution.warnings.compactMap { warning in
                [warning, removingLocation(warning)].first(where: rows.contains)
            }
            return execution
        }
    }

    /// Whether the activities document has just as many runs in this very order.
    ///
    /// It has them as they ended. The tests document takes that list and sorts
    /// it by the number a run has in its own test run: from 1, or 0 for one that
    /// was not repeated. So the order is the same if all numbers are 0, also in
    /// a merged bundle, and if one argument was repeated in one test run.
    private static func isRunOrder(_ executions: [Execution]) -> Bool {
        let numbers = executions.map(\.number)
        return numbers.allSatisfy { $0 == 0 } || numbers == Array(1 ... numbers.count)
    }

    /// How closely a run has to fit an execution.
    private enum MatchRule {
        /// Enough for two that are at the same position: a row for each located
        /// message, and a message for each failure row.
        case position
        /// The same texts and no others.
        case exactTexts
        /// The same, except that a known issue given no reason is only counted:
        /// its row does not say which it is.
        case exactCount
        /// The same, but the warnings are only known to be two or more. That
        /// fits many runs, so it comes after all that say what they had.
        case severalWarnings
        /// The same, but any warning may lack its row.
        case missingWarnings
        /// A message for each failure, whatever else there is. A crash is a
        /// message without a row.
        case partial
    }

    /// The rules that look at all a run had, the surest first.
    private static let closeRules: [MatchRule] = [.exactTexts, .exactCount, .severalWarnings]

    /// Whether a run can be this execution: the same result, and a message for
    /// each failure row.
    private func matches(_ execution: Execution, _ run: Run, by rule: MatchRule) -> Bool {
        guard rule != .missingWarnings else {
            return matchesButForWarnings(execution, run)
        }
        let failures = run.failures
        guard rule != .position else {
            return (failures.isEmpty || execution.status == .failed)
                && Self.removing(execution.locatedTexts, from: failures) != nil
                && Self.removing(failures, from: execution.texts) != nil
        }
        let hasSeveralWarnings = execution.warnings.contains(Self.severalWarnings)
        guard rule == .partial || hasSeveralWarnings == (rule == .severalWarnings) else {
            return false
        }
        let withoutWarnings = hasSeveralWarnings
            ? run.knownIssues : Self.removing(execution.warnings, from: run.knownIssues)
        let isExpected = failures.isEmpty && !(withoutWarnings ?? run.knownIssues).isEmpty
        guard
            (execution.status == .failed) == !failures.isEmpty,
            hasSeveralWarnings || (execution.status == .expectedFailure) == isExpected,
            // Else a known issue here could pass for a real failure of the run.
            execution.locatedTexts.isEmpty
            || [execution.locatedTexts, execution.realTexts]
            .contains(where: { $0.sorted() == failures.sorted() })
        else {
            return false
        }
        guard rule != .partial else {
            return failures.allSatisfy { title in
                execution.messages.contains { $0.text.hasSuffix(title) }
            }
        }
        guard let rows = withoutWarnings,
              let knownIssues = Self.removing(failures, from: execution.texts),
              let others = Self.rowsLeft(of: rows, by: knownIssues, in: execution)
        else {
            return false
        }
        return (rule != .exactTexts || !rows.contains(Self.expectedFailureWithoutReason))
            && (hasSeveralWarnings ? others > 1 : others == 0)
    }

    /// Whether a run can be this execution if any warning may lack its row. All else
    /// needs one, and each row has to be of something.
    private func matchesButForWarnings(_ execution: Execution, _ run: Run) -> Bool {
        guard
            (execution.status == .failed) == !run.failures.isEmpty,
            // The row of a known issue without a reason does not name it.
            let named = Self.removing(
                run.failures + (execution.textsWithoutReason ?? []), from: execution.texts
            )
        else {
            return false
        }
        var unexplained = run.knownIssues.filter { $0 != Self.expectedFailureWithoutReason }
        let unnamedCount = run.knownIssues.count - unexplained.count
        var withoutRow: [String] = []
        for text in named {
            if let index = unexplained.firstIndex(of: text) {
                unexplained.remove(at: index)
            } else {
                withoutRow.append(text)
            }
        }
        // The message of a skip has no row. The tool of Xcode 26 does not say which
        // known issues have no reason, and gives some of them no message.
        let mostWithoutRow = execution.textsWithoutReason == nil ? unnamedCount : 0
        guard
            execution.status == .skipped || withoutRow.count <= mostWithoutRow,
            // With a known issue, a test did not just pass.
            execution.status != .passed || unnamedCount == 0,
            execution.status != .expectedFailure || !run.knownIssues.isEmpty,
            execution.textsWithoutReason.map({ $0.count == unnamedCount }) ?? true
        else {
            return false
        }
        return execution.warnings.contains(Self.severalWarnings) || unexplained.isEmpty
            || execution.warnings.contains {
                unexplained == [$0] || unexplained == [Self.removingLocation($0)]
            }
    }

    /// How many of the rows are not a known issue's, or `nil` if the known
    /// issues do not fit them. One without a reason has a row that does not say
    /// which it is, and a warning's row can have the same text.
    private static func rowsLeft(
        of rows: [String], by knownIssues: [String], in execution: Execution
    ) -> Int? {
        let named = rows.filter { $0 != expectedFailureWithoutReason }
        let unnamedCount = rows.count - named.count
        if let withoutReason = execution.textsWithoutReason {
            guard withoutReason.count == unnamedCount else {
                return nil
            }
            return removing(withoutReason, from: knownIssues)
                .flatMap { removing($0, from: named) }?.count
        }
        // The tool of Xcode 26 gives a known issue without a reason only a row, no
        // message.
        let namedCount = max(0, knownIssues.count - unnamedCount)
        var unclaimed = named
        for text in knownIssues {
            unclaimed.firstIndex(of: text).map { _ = unclaimed.remove(at: $0) }
        }
        guard named.count - unclaimed.count >= namedCount else {
            return nil
        }
        return named.count - namedCount
    }

    /// The name of the one node Xcode writes for two or more warnings of a run,
    /// runtime issues of the system included. It has none of their texts.
    static let severalWarnings = "Multiple Runtime Warnings"

    /// `texts` without one of each of `others`, or `nil` if one is not there.
    private static func removing(_ others: [String], from texts: [String]) -> [String]? {
        var texts = texts
        for other in others {
            guard let index = texts.firstIndex(of: other) else {
                return nil
            }
            texts.remove(at: index)
        }
        return texts
    }

    /// A failure message or warning without the `File.swift:12: ` it opens with, or
    /// the `<compiler-generated>:0: ` of an issue that no source line recorded.
    static func removingLocation(_ message: String) -> String {
        message.replacingOccurrences(
            of: #"^([^:\n]+\.\w+|<compiler-generated>):\d+: "#, with: "",
            options: .regularExpression
        )
    }

    /// The text of a `Failure Message` node as its row in the activities has it. A
    /// location that stands beside the text need not look like one.
    private static func rowText(of node: TestNode) -> String? {
        guard let location = locationPrefix(of: node) else {
            return node.name.map(removingLocation)
        }
        return node.name.map { $0.hasPrefix(location) ? String($0.dropFirst(location.count)) : $0 }
    }

    /// The runs of one argument or configuration: its repetitions, or the node
    /// itself if it has none.
    private func executions(of argument: TestNode) -> [Execution] {
        let repetitions = (argument.children ?? []).filter { $0.nodeType == "Repetition" }
        let ordered = Self.likelyRunOrder(of: repetitions).map { ($0, repetitions[$0]) }
        return (ordered.isEmpty ? [(0, argument)] : ordered).map { position, node in
            let children = node.children ?? []
            let nodes = children.filter { $0.nodeType == "Failure Message" }
            let messages = failureMessages(of: node)
            return Execution(
                status: Self.status(node.result),
                messages: messages,
                texts: nodes.compactMap(Self.rowText),
                locatedTexts: nodes.filter { $0.sourceLocation != nil }.compactMap(\.name),
                realTexts: nodes
                    .filter { $0.sourceLocation != nil || ($0.isKindCertain && !$0.isKnownIssue) }
                    .compactMap(\.name),
                textsWithoutReason: nodes.contains(where: \.isKindCertain)
                    ? messages.filter(\.isKnownIssue).map(\.text)
                    .filter { Self.removingLocation($0) != $0 }.map(Self.removingLocation) : nil,
                warnings: children.filter { $0.nodeType == "Runtime Warning" }.compactMap(\.name),
                number: Self.repetitionNumber(of: node),
                node: node,
                position: position
            )
        }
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
}
