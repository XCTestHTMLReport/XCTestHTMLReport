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
            return failures.filter { !iterations[$0].isFromRetryRun }
                + unrescuedFailures(among: attempts.filter { iterations[$0].isFromRetryRun })
        })
    }

    /// The last attempt up to which a pass may have been run again, for
    /// `repeatedPassLimit` of each of these tests, which are those of a bundle.
    ///
    /// A retry run goes on after a pass only with
    /// `-test-repetition-relaunch-enabled YES`. It then runs all its tests again,
    /// up to the same number, until none fails. So if any pass was repeated, all
    /// may have been. If none visibly was, a test that was in every merged run
    /// tells how far such a run can have gone: no further than its own attempts.
    static func repeatedPassLimit(in testCases: [ParsedTestCase]) -> Int {
        var limits: [(runs: Int, limit: Int)] = []
        for testCase in testCases {
            for attempts in testCase.attemptsByArgument {
                let retried = attempts.filter { testCase.iterations[$0].isFromRetryRun }
                guard !testCase.hasRepeatedPass(among: retried) else {
                    return .max
                }
                limits.append((
                    runs: attempts.filter { testCase.number(of: $0) <= 1 }.count,
                    limit: retried.map(testCase.number).max() ?? 0
                ))
            }
        }
        // A single test is not run again after its pass.
        guard limits.count > 1 else {
            return 0
        }
        let runs = limits.map(\.runs).max()
        return limits.filter { $0.runs == runs }.map(\.limit).min() ?? 0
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

    /// The failures that stand among the attempts of one or more retry runs: those
    /// that may have been the last of their run, or that only a skip or a known
    /// issue came after.
    ///
    /// Nothing says which attempts are of one run. So a failure counts unless the
    /// numbers leave no run that can have ended there.
    private func unrescuedFailures(among attempts: [Int]) -> [Int] {
        let limit = hasRepeatedPass(among: attempts) ? .max : repeatedPassLimit

        // Whether more attempts with this number can have had one after them
        // than did. Unless passes may have been repeated, a pass had none.
        func anyCanBeLast(_ number: Int) -> Bool {
            count(number, among: attempts) { number < limit || $0.status != .passed }
                > count(number + 1, among: attempts)
        }
        // Xcode retries a first failure, so those have first claim on the second
        // attempts. Not after a crash, though: the second attempt can then be
        // that of a repeated pass.
        func isRetried(_ attempt: ParsedIteration) -> Bool {
            attempt.status == .failed && (limit <= 1 || attempt.isLocatedFailure)
        }
        func canBeLast(_ attempt: Int) -> Bool {
            guard number(of: attempt) == 1, isRetried(iterations[attempt]) else {
                return anyCanBeLast(number(of: attempt))
            }
            return count(1, among: attempts, where: isRetried) > count(2, among: attempts)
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

    /// Whether some run went on after a pass: more attempts have a number than
    /// did not pass with the one before.
    private func hasRepeatedPass(among attempts: [Int]) -> Bool {
        Set(attempts.map(number)).contains { number in
            count(number + 1, among: attempts)
                > count(number, among: attempts) { $0.status != .passed }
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
