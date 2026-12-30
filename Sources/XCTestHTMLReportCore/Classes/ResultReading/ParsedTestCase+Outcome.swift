//
//  ParsedTestCase+Outcome.swift
//  XCTestHTMLReportCore
//
//  What a test's attempts add up to. Every report asks here, so they agree.
//

import Foundation

extension ParsedTestCase {
    /// The test's outcome: failed if a failure stands, otherwise what every
    /// attempt says, or mixed when they differ.
    var status: Status {
        guard standingFailures.isEmpty else {
            return .failure
        }
        let statuses = Set(iterations.map { Status($0.status) })
        if statuses.count > 1 {
            return .mixed
        }
        return statuses.first ?? .unknown
    }

    /// The failed attempts that make this test a failure, by position in
    /// `iterations`. Empty when nothing failed or a retry rescued the test.
    ///
    /// Xcode's rule for a single run (#592): any failed attempt fails the
    /// test, unless the run used `-retry-tests-on-failure` and a later attempt
    /// passed. Each argument set of a parameterized test is retried on its
    /// own, so each is judged on its own. So is each configuration of a test
    /// plan.
    ///
    /// A merged bundle lists the attempts of several runs together, not in run
    /// order. The rule holds for each of those runs, and an attempt says which
    /// kind of run it is from. Xcode's own result for the test is no
    /// substitute there: it changes with the order of the merge, and can say
    /// passed when one of the runs failed.
    var standingFailures: Set<Int> {
        Set(attemptsByArgument.flatMap { attempts -> [Int] in
            let failures = attempts.filter { iterations[$0].status == .failed }
            let retried = attempts.filter { iterations[$0].isFromRetryRun }
            // The attempts of a single run are in order, relaunched or not.
            let areOfSeveralRuns = Set(retried.map(number)).count < retried.count
            let configuration = attempts.first.flatMap { iterations[$0].configuration?.name }
            let repeatedPasses = relaunchedConfigurations.contains(configuration)
                || hasRepeatedWarning(among: retried)
            return failures.filter { !iterations[$0].isFromRetryRun }
                + (areOfSeveralRuns && repeatedPasses
                    ? failuresThatMayStand(among: retried) : unrescuedFailures(among: retried))
        })
    }

    /// The names of the configurations in which one of these tests visibly ran
    /// again after a pass, with `nil` for the only one, for
    /// `relaunchedConfigurations`. The tests are those of one target on one device.
    ///
    /// A retry run goes on after a pass without a Swift Testing warning only with
    /// `-test-repetition-relaunch-enabled YES`. It then runs all tests of the
    /// target in that configuration and on that device again, until none fails.
    /// So one test tells for the others, but only for those. If none does, a
    /// failure can stay hidden: `F P P` with `F F` lists what `F P` with `F F P`
    /// does.
    ///
    /// A pass with such a warning tells nothing about other tests: Xcode 27.1
    /// retries a test that recorded one, without relaunch and only that test. See
    /// `hasRepeatedWarning(among:)`, and `ParsedIteration.hasWarning` for what counts
    /// as one. Xcode 26 also retries Swift Testing tests that passed if another of the
    /// target failed. `ModernResultReader` asks for XCTest tests alone where the action
    /// log allows it (#701).
    static func relaunchedConfigurations(in testCases: [ParsedTestCase]) -> Set<String?> {
        Set(testCases.flatMap { testCase in
            testCase.attemptsByArgument
                .map { $0.filter { testCase.iterations[$0].isFromRetryRun } }
                .filter(testCase.hasRepeatedPass)
                .map { $0.first.flatMap { testCase.iterations[$0].configuration?.name } }
        })
    }

    /// The positions of the attempts of each argument in each configuration. A
    /// retry of one makes up for no failure of another.
    private var attemptsByArgument: [[Int]] {
        struct Key: Hashable {
            let argumentsID: String?
            let configuration: Int?
        }
        return Array(Dictionary(grouping: iterations.indices) {
            Key(
                argumentsID: iterations[$0].argumentsID,
                configuration: iterations[$0].configuration?.index
            )
        }.values)
    }

    /// The failures that stand among the attempts of one or more retry runs.
    ///
    /// A retry run stops at its first pass, so each pass is one run that ended
    /// well. If that accounts for every run, each failure was made up for.
    ///
    /// Two kinds of run do go on after a pass: one with relaunch, and one of a Swift
    /// Testing test that recorded a warning, by Xcode 27.1. If the attempts show it,
    /// `failuresThatMayStand(among:)` judges them. If not, they are counted here,
    /// and in a merged bundle can hide a failure of another run.
    private func unrescuedFailures(among attempts: [Int]) -> [Int] {
        func count(_ number: Int, where matches: (ParsedStatus) -> Bool = { _ in true }) -> Int {
            attempts.filter {
                self.number(of: $0) == number && matches(iterations[$0].status)
            }.count
        }

        // Every run has a first attempt. Taking the largest group instead of
        // number 1 keeps a failure from being hidden if one is missing.
        let runs = Set(attempts.map(number)).map { count($0) }.max() ?? 0
        let passedRuns = attempts.filter { iterations[$0].status == .passed }.count
        // A run can also end at once without a failure, in a skip for one.
        // Failures have first claim on the second attempts, since every
        // failure is retried.
        let retriedWithoutFailure = max(0, count(2) - count(1) { $0 == .failed })
        let endedWithoutFailure = max(
            0, count(1) { $0 != .failed && $0 != .passed } - retriedWithoutFailure
        )
        let failures = attempts.filter { iterations[$0].status == .failed }
        guard runs > passedRuns + endedWithoutFailure else {
            // Xcode writes no failure without a pass after it here. Should one
            // turn up, it is not hidden.
            let lastPass = attempts.filter { iterations[$0].status == .passed }.map(number).max()
            return failures.filter { number(of: $0) >= lastPass ?? 0 }
        }

        // Some run did not pass after a second attempt. In a merged bundle it
        // may be one that never failed: Swift Testing retried a known issue
        // before Xcode 27.3, and no retry passed. Another run's failure was then
        // made up for, but the same attempts also come from a run that failed,
        // so it counts.
        //
        // The failures a run ended in are those with no attempt
        // after them. Without any, it ended in a skip or an expected failure
        // after failing, and nothing says which failure that was.
        let last = failures.filter {
            count(number(of: $0)) { $0 == .failed } > count(number(of: $0) + 1)
        }
        return last.isEmpty ? failures : last
    }

    /// The failures that stand among the attempts of several retry runs, some of
    /// which repeated their passes: those that may have been the last of their run,
    /// or that only a skip or a known issue came after.
    ///
    /// Nothing says which attempts are of one run. So a failure counts unless the
    /// numbers leave no run that can have ended there.
    private func failuresThatMayStand(among attempts: [Int]) -> [Int] {
        func anyCanBeLast(_ number: Int) -> Bool {
            count(number, among: attempts) > count(number + 1, among: attempts)
        }
        // Xcode retries a first failure, so those have first claim on the second
        // attempts. Not after a crash, though: the second attempt can then be
        // that of a repeated pass.
        func canBeLast(_ attempt: Int) -> Bool {
            guard number(of: attempt) == 1, iterations[attempt].isLocatedFailure else {
                return anyCanBeLast(number(of: attempt))
            }
            return count(1, among: attempts, where: \.isLocatedFailure)
                > count(2, among: attempts)
        }
        // A run can also fail, and then end in a skip or an expected failure.
        // In a merged bundle that may be another run, which never failed: Swift
        // Testing retried a known issue before Xcode 27.3, and no retry passed.
        // The same attempts also come from a run that failed, so it counts.
        func canEndWithoutPass(after number: Int) -> Bool {
            let next = number + 1
            let others = count(next, among: attempts) {
                $0.status != .failed && $0.status != .passed
            }
            return others > 0 && (anyCanBeLast(next) || canEndWithoutPass(after: next))
        }
        return attempts.filter {
            iterations[$0].status == .failed
                && (canBeLast($0) || canEndWithoutPass(after: number(of: $0)))
        }
    }

    /// Whether some run went on after a pass with a Swift Testing warning: more
    /// attempts have a number than did not pass with the one before, one of which has
    /// such a warning. This is about the attempts of one argument, and says nothing
    /// about others.
    private func hasRepeatedWarning(among attempts: [Int]) -> Bool {
        Set(attempts.map(number)).contains { number in
            count(number, among: attempts) { $0.status == .passed && $0.hasWarning } > 0
                && count(number + 1, among: attempts)
                > count(number, among: attempts) { $0.status != .passed }
        }
    }

    /// Whether some run went on after a pass: more attempts have a number than
    /// were a reason to go on with the one before. See
    /// `relaunchedConfigurations(in:)` on a warning.
    private func hasRepeatedPass(among attempts: [Int]) -> Bool {
        Set(attempts.map(number)).contains { number in
            count(number + 1, among: attempts)
                > count(number, among: attempts) { $0.status != .passed || $0.hasWarning }
        }
    }

    private func count(
        _ number: Int, among attempts: [Int],
        where matches: (ParsedIteration) -> Bool = { _ in true }
    ) -> Int {
        attempts.filter { self.number(of: $0) == number && matches(iterations[$0]) }.count
    }

    private func number(of attempt: Int) -> Int {
        iterations[attempt].iterationNumber ?? 1
    }
}

private extension ParsedIteration {
    /// Whether it failed, and all its failures name a source line. That of a crash,
    /// an early exit or an exceeded time limit does not, and nothing need have
    /// run after it.
    var isLocatedFailure: Bool {
        let failures = activities.filter { $0.isFailure && !$0.isKnownIssue }
        return status == .failed && !failures.isEmpty && failures.allSatisfy {
            $0.title.range(of: #"^[^:\n]+\.\w+:\d+: "#, options: .regularExpression) != nil
        }
    }
}
