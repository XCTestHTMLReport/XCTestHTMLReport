//
//  ParameterizedFailureTests+Attempts.swift
//
//  The outcome of a parameterized test follows from the attempts of each of its
//  arguments (#589, #683, #685), whatever `xcresulttool` calls the test: 27.1
//  fails one that a retry rescued, and 27.3 passes one that failed for good.
//  So every case here is read with both results.
//

import XCTest
@testable import XCTestHTMLReportCore

extension ParameterizedFailureTests {
    // MARK: One test run

    func testAnArgumentRescuedByARetryIsMixed() throws {
        let testCase = try assertOutcome(
            of: [argument("1"), argument("2", retried("Failed", "Passed"))],
            runs: [run(["1"]), run(["2"], [failure("boom", 1)]), run(["2"])],
            is: .mixed, failures: [], rescued: ["F.swift:1: boom"]
        )
        XCTAssertEqual(testCase.iterations.map(\.iterationNumber), [1, 1, 2])
        XCTAssertEqual(testCase.iterations.map(\.status), [.passed, .failed, .passed])
        XCTAssertEqual(testCase.iterations.map { describe($0.steps) }, [
            [], ["! F.swift:1: boom"], [],
        ])
        XCTAssertEqual(testCase.executionCount, 3)
    }

    func testAnArgumentThatFailedEveryAttemptFails() throws {
        try assertOutcome(
            of: [
                argument("1", retried("Failed", "Passed", line: 10)),
                argument("2", retried("Failed", "Failed", line: 20)),
            ],
            runs: [
                run(["1"], [failure("boom", 1)]), run(["2"], [failure("boom", 2)]),
                run(["1"]), run(["2"], [failure("boom", 3)]),
            ],
            is: .failure, failures: ["F.swift:21: boom"],
            rescued: ["F.swift:10: boom", "F.swift:20: boom"]
        )
    }

    /// Two equal arguments share one node. The pass of one is no retry of the
    /// other.
    func testAPassOfAnEqualArgumentRescuesNothing() throws {
        try assertOutcome(
            of: [argument("7", [
                attempt("First Run", 1, "Failed", line: 1),
                attempt("First Run", 1, "Passed", duplicate: 1),
                attempt("Retry 1", 2, "Failed", line: 2),
            ])],
            runs: [
                run(["7"], [failure("boom", 1)]), run(["7"], [failure("boom", 2)]), run(["7"]),
            ],
            is: .failure, failures: ["F.swift:2: boom"], rescued: ["F.swift:1: boom"]
        )
    }

    /// `-test-iterations` without a retry: a later pass makes up for nothing.
    func testAFailedRepetitionStandsWithoutARetry() throws {
        try assertOutcome(
            of: [argument("1", [
                attempt("Repetition 1", 1, "Failed", line: 1),
                attempt("Repetition 2", 2, "Passed"),
            ])],
            runs: [run(["1"], [failure("boom", 1)]), run(["1"])],
            is: .failure, failures: ["F.swift:1: boom"]
        )
    }

    // MARK: Merged bundles

    /// Two retry runs, of which the second failed.
    func testAFailedRunOfAMergedBundleIsNotHidden() throws {
        try assertOutcome(
            of: [argument("2", [
                attempt("First Run", 1, "Failed", line: 1),
                attempt("First Run", 1, "Failed", line: 1),
                attempt("Retry 1", 2, "Passed"),
                attempt("Retry 1", 2, "Failed", line: 2),
            ])],
            runs: [
                run(["2"], [failure("boom", 1)]), run(["2"]),
                run(["2"], [failure("boom", 2)]), run(["2"], [failure("boom", 3)]),
            ],
            is: .failure, failures: ["F.swift:2: boom"],
            rescued: ["F.swift:1: boom", "F.swift:1: boom"]
        )
    }

    func testAFailureOutsideTheRetryRunStands() throws {
        try assertOutcome(
            of: [argument("2", [
                attempt("First Run", 1, "Failed", line: 1),
                attempt("Repetition 1", 1, "Failed", line: 5),
                attempt("Repetition 2", 2, "Passed"),
                attempt("Retry 1", 2, "Passed"),
            ])],
            runs: [
                run(["2"], [failure("boom", 1)]), run(["2"]),
                run(["2"], [failure("boom", 2)]), run(["2"]),
            ],
            is: .failure, failures: ["F.swift:5: boom"], rescued: ["F.swift:1: boom"]
        )
    }

    // MARK: Runs that cannot be placed

    /// More runs than results: which is whose is not known, so nothing says that
    /// the failure was the one made up for.
    func testAFailureCountsWhereARunHasNoResult() throws {
        let testCase = try assertOutcome(
            of: [argument("1"), argument("2", retried("Failed", "Passed"))],
            runs: [
                run(["1"]), run(["2"], [step("a", 1), failure("boom", 2)]), run(["2"]),
                run(["2"], [step("b", 3)]),
            ],
            is: .failure, failures: ["F.swift:1: boom"]
        )
        XCTAssertEqual(
            testCase.iterations.map { describe($0.steps) }, [["a", "! F.swift:1: boom", "b"]]
        )
    }

    /// The result of each attempt is known without its steps.
    func testAttemptsWithoutARunKeepTheirResults() throws {
        for runs in [[], [run(["1"])]] {
            let testCase = try assertOutcome(
                of: [argument("1"), argument("2", retried("Failed", "Passed"))],
                runs: runs, is: .mixed, failures: [], rescued: ["F.swift:1: boom"]
            )
            XCTAssertEqual(testCase.iterations.count, 3)
        }
    }

    func testAMessageBesideRepeatedArgumentsCounts() throws {
        try assertOutcome(
            of: [message("early", line: 9), argument("2", retried("Failed", "Passed"))],
            runs: [run(["2"], [failure("boom", 1)]), run(["2"])],
            is: .failure, failures: ["F.swift:1: boom", "F.swift:9: early"]
        )
    }

    // MARK: Arguments that ran once

    /// As in the legacy reader. A failure counts whatever the test is called,
    /// and a failed test stays one if no argument says why.
    func testTheOutcomeOfArgumentsThatRanOnce() throws {
        for (results, expected): ([String], Status) in [
            (["Passed", "Passed"], .success),
            (["Passed", "Failed"], .failure),
            (["Skipped", "Failed", "Passed"], .failure),
            (["Passed", "Skipped", "Passed"], .skipped),
            (["Passed", "Expected Failure"], .success),
            (["Passed", "Expected Failure", "Skipped"], .skipped),
            (["Expected Failure", "Expected Failure"], .expectedFailure),
        ] {
            let children = results.enumerated().map { argument("\($0)", result: $1) }
            let runs = results.indices.map { run(["\($0)"]) }
            let testCase = try readCase(children: children, runs: runs, result: "Passed")
            XCTAssertEqual(testCase.status, expected, "\(results)")
            XCTAssertEqual(testCase.iterations.count, 1, "\(results)")
            // The same attempts in the legacy reader.
            let legacy = LegacyResultReader.mergingArgumentExecutions(results.map {
                ParsedIteration(
                    iterationNumber: nil, status: ModernResultReader.status($0), duration: 0,
                    activities: []
                )
            })
            XCTAssertEqual(legacy.map { Status($0.status) }, [expected], "\(results)")
        }
        XCTAssertEqual(
            try readCase(children: [argument("1")], runs: [run(["1"])], result: "Failed").status,
            .failure
        )
    }

    /// Arguments with one description share a node, which has a repetition with the
    /// number 0 for each. Only in a merged bundle can one of them have several.
    func testEqualArgumentsThatRanOnceAreNoAttempts() throws {
        func plain(_ position: Int, _ result: String, duplicate: Int = 0) -> JSON {
            attempt("Repetition \(position)", 0, result, line: 5, duplicate: duplicate)
        }
        for (second, status): (String, Status) in [
            ("Failed", .failure), ("Skipped", .skipped), ("Passed", .success),
        ] {
            let testCase = try readCase(
                children: [argument("7", [plain(1, "Passed"), plain(2, second, duplicate: 1)])],
                runs: [run(["7"]), run(["7"], second == "Failed" ? [failure("boom", 1)] : [])],
                result: "Passed"
            )
            XCTAssertEqual(testCase.iterations.map(\.iterationNumber), [nil], second)
            XCTAssertEqual(testCase.status, status, second)
            XCTAssertEqual(testCase.executionCount, 2, second)
        }
        let merged = try readCase(
            children: [argument("7", [plain(1, "Failed"), plain(2, "Passed")])],
            runs: [run(["7"], [failure("boom", 1)]), run(["7"])], result: "Passed"
        )
        XCTAssertEqual(merged.iterations.map(\.status), [.failed, .passed])
        XCTAssertEqual(merged.iterations.map(\.iterationNumber), [1, 1])
        XCTAssertEqual(merged.status, .failure)
    }

    // MARK: Helpers

    private func attempt(
        _ name: String, _ number: Int, _ result: String, line: Int = 0, duplicate: Int = 0
    ) -> JSON {
        repetition(
            result == "Failed" ? [message("boom", line: line)] : [], result: result,
            duplicate: duplicate, number: number, isNumberInURL: true
        ).merging(["name": name]) { $1 }
    }

    /// `First Run` and `Retry 1` of a run with `-retry-tests-on-failure`.
    private func retried(_ first: String, _ second: String, line: Int = 1) -> [JSON] {
        [
            attempt("First Run", 1, first, line: line),
            attempt("Retry 1", 2, second, line: line + 1),
        ]
    }

    func readCase(children: [JSON], runs: [JSON], result: String) throws -> ParsedTestCase {
        let parsed = try reader(children: children, runs: runs, result: result).read()
        let suite = try XCTUnwrap(parsed?.runs.first?.testables.first?.groups.first)
        return try XCTUnwrap(suite.allTestCases.first)
    }

    /// - Parameters:
    ///   - failures: What JUnit writes as `<failure>`.
    ///   - rescued: What it writes as `<system-err>`.
    @discardableResult
    private func assertOutcome(
        of children: [JSON], runs: [JSON], is status: Status, failures: [String],
        rescued: [String] = [], file: StaticString = #filePath, line: UInt = #line
    ) throws -> ParsedTestCase {
        for result in ["Failed", "Passed"] {
            // A test that has a message of its own is a failed one.
            guard result == "Failed" || !children.contains(where: {
                $0["nodeType"] as? String == "Failure Message"
            }) else {
                continue
            }
            let parsed = try XCTUnwrap(
                reader(children: children, runs: runs, result: result).read()
            )
            let summary = Summary(
                parsedRuns: parsed.runs, payloads: SyntheticResult.payloads,
                renderingMode: .linking, downsizeImagesEnabled: false, downsizeScaleFactor: 0.5,
                bundleNames: ["Synthetic"]
            )
            let junit = try XCTUnwrap(
                summary.junit(includeRunDestinationInfo: false).suites.flatMap(\.cases).first
            )
            let testCase = try readCase(children: children, runs: runs, result: result)
            XCTAssertEqual(testCase.status, status, result, file: file, line: line)
            XCTAssertEqual(
                junit.results.filter { $0.state == .failed }.map(\.title), failures,
                result, file: file, line: line
            )
            XCTAssertEqual(
                junit.results.filter { $0.state == .systemErr }.map(\.title), rescued,
                result, file: file, line: line
            )
        }
        return try readCase(children: children, runs: runs, result: "Failed")
    }
}
