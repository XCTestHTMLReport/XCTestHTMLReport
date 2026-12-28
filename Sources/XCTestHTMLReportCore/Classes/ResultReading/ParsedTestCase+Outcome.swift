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
        struct Key: Hashable {
            let argumentsID: String?
            let configuration: Int?
        }
        let attemptsByKey = Dictionary(grouping: iterations.indices) {
            Key(
                argumentsID: iterations[$0].argumentsID,
                configuration: iterations[$0].configuration?.index
            )
        }
        return Set(attemptsByKey.values.flatMap { attempts -> [Int] in
            let failures = attempts.filter { iterations[$0].status == .failed }
            return failures.filter { !iterations[$0].isFromRetryRun }
                + unrescuedFailures(among: attempts.filter { iterations[$0].isFromRetryRun })
        })
    }

    /// The failures that stand among the attempts of one or more retry runs.
    ///
    /// A retry run stops at its first pass, so each pass is one run that ended
    /// well. If that accounts for every run, each failure was made up for.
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

    private func number(of attempt: Int) -> Int {
        iterations[attempt].iterationNumber ?? 1
    }
}
