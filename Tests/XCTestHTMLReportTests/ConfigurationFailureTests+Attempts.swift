//
//  ConfigurationFailureTests+Attempts.swift
//
//  The attempts and arguments of a test whose test plan has several
//  configurations (#619), and that no run of it goes missing (#620).
//

import XCTest
@testable import XCTestHTMLReportCore

extension ConfigurationFailureTests {
    func attempt(
        _ name: String, _ number: Int, _ result: String, _ children: [JSON] = []
    ) -> JSON {
        node("Repetition", name, children, result: result).merging(
            ["nodeIdentifier": "\(number)", "durationInSeconds": Double(number)]
        ) { $1 }
    }

    /// `First Run` and `Retry 1` of a run with `-retry-tests-on-failure`.
    private func retried(_ first: String, _ second: String) -> [JSON] {
        func messages(_ result: String, line: Int) -> [JSON] {
            result == "Passed" ? [] : [message("boom", line: result == "Failed" ? line : nil)]
        }
        return [
            attempt("First Run", 1, first, messages(first, line: 1)),
            attempt("Retry 1", 2, second, messages(second, line: 2)),
        ]
    }

    // MARK: Attempts

    func testAttemptsAreListedForEachConfiguration() throws {
        func repetitions(line: Int) -> [JSON] {
            [
                attempt("Repetition 1", 1, "Failed", [message("boom", line: line)]),
                attempt("Repetition 2", 2, "Passed"),
            ]
        }
        let testCase = try readCase(
            [configuration("1", repetitions(line: 5)), configuration("2", repetitions(line: 6))],
            runs: [
                run("2", [step("c", 1), failure("boom", 2)]), run("1", [failure("boom", 3)]),
                run("1", [step("b", 4)]), run("2", [step("d", 5)]),
            ]
        )
        // By their number, which `--json` promises.
        XCTAssertEqual(testCase.iterations.map(\.iterationNumber), [1, 1, 2, 2])
        XCTAssertEqual(testCase.iterations.map { $0.configuration?.index }, [0, 1, 0, 1])
        XCTAssertEqual(testCase.iterations.map(\.status), [.failed, .failed, .passed, .passed])
        XCTAssertEqual(testCase.iterations.map(\.duration), [1, 1, 2, 2])
        XCTAssertEqual(
            testCase.iterations.map { describe($0.activities) },
            [["! F.swift:5: boom"], ["c", "! F.swift:6: boom"], ["b"], ["d"]]
        )
        XCTAssertEqual(testCase.executionCount, 4)
        XCTAssertEqual(testCase.status, .failure)
    }

    /// A test is retried only where it failed.
    func testATestRetriedInOneConfigurationOnly() throws {
        let configurations = [
            configuration("1", retried("Failed", "Passed"), result: "Passed"),
            configuration("2", result: "Passed"),
        ]
        let runs = [run("2", [step("b", 1)]), run("1", [failure("boom", 2)]), run("1")]
        let testCase = try readCase(configurations, runs: runs, result: "Passed")
        XCTAssertEqual(testCase.iterations.map(\.iterationNumber), [nil, 1, 2])
        XCTAssertEqual(testCase.executionCount, 3)
        XCTAssertEqual(testCase.status, .mixed)

        let html = try summary(configurations, runs: runs).generatedHtmlReport()
        for label in [
            "Configuration 2",
            "Iteration 1, Configuration 1",
            "Iteration 2, Configuration 1",
        ] {
            XCTAssertTrue(html.contains("<span class=\"row-name\">\(label)</span>"), label)
        }
    }

    /// Only the last attempt of the configuration it failed in is a `<failure>`.
    func testAnAttemptThatARetryRescuedIsNoJUnitFailure() throws {
        let testCase = try junit(
            [
                configuration("1", retried("Failed", "Failed")),
                configuration("2", retried("Failed", "Passed"), result: "Passed"),
            ],
            runs: [
                run("1", [failure("boom", 1)]), run("1", [failure("boom", 2)]),
                run("2", [failure("boom", 3)]), run("2"),
            ]
        )
        XCTAssertEqual(testCase.state, .failed)
        XCTAssertEqual(
            testCase.results.filter { $0.state == .failed }.map(\.title), ["F.swift:2: boom"]
        )
        XCTAssertEqual(testCase.results.filter { $0.state == .systemErr }.count, 2)
    }

    /// Taken together, the same attempts can also come from a run that failed.
    func testEachConfigurationIsJudgedOnItsOwn() throws {
        let testCase = try readCase(
            [
                configuration("1", retried("Failed", "Passed"), result: "Passed"),
                configuration(
                    "2", retried("Expected Failure", "Expected Failure"),
                    result: "Expected Failure"
                ),
            ],
            runs: [run("1", [failure("boom", 1)]), run("1"), run("2"), run("2")], result: "Passed"
        )
        XCTAssertEqual(testCase.status, .mixed)
        XCTAssertEqual(testCase.standingFailures, [])
    }

    // MARK: Arguments

    func testArgumentsAndTheirRunsAreCounted() throws {
        func argument(_ name: String, _ duration: Double, _ children: [JSON] = []) -> JSON {
            node("Arguments", name, children, result: "Passed")
                .merging(["durationInSeconds": duration]) { $1 }
        }
        let repeated = node("Arguments", "c", retried("Failed", "Passed"), result: "Failed")
        let configurations = [
            configuration("1", [argument("a", 1), argument("b", 1), argument("b", 1)]),
            configuration("2", [argument("b", 1), argument("a", 1), repeated]),
        ]
        let runs = [
            run("1", [step("1a", 1)], arguments: ["a"]),
            run("1", [step("1b", 2)], arguments: ["b"]),
            run("1", [step("1b", 3)], arguments: ["b"]),
            run("2", [step("2b", 4)], arguments: ["b"]),
            run("2", [step("2a", 5)], arguments: ["a"]),
            run("2", [failure("boom", 6)], arguments: ["c"]),
            run("2", [step("2c", 7)], arguments: ["c"]),
        ]
        let faults = FaultCollector()
        let testCase = try readCase(configurations, runs: runs, faults: faults)
        XCTAssertEqual(testCase.arguments, ["a", "b", "b", "c"])
        XCTAssertEqual(testCase.executionCount, 7)
        // An iteration for each, because an argument was repeated.
        XCTAssertEqual(testCase.iterations.map(\.duration), [1, 1, 1, 1, 1, 1, 2])
        XCTAssertEqual(testCase.iterations.map(\.iterationNumber), [nil, nil, nil, 1, 1, 1, 2])
        XCTAssertEqual(
            testCase.iterations.map { describe($0.steps) },
            [["1a"], ["1b"], ["1b"], ["2b"], ["2a"], ["! F.swift:1: boom"], ["2c"]]
        )
        XCTAssertEqual(testCase.status, .mixed)
        XCTAssertFalse(faults.faults.contains { $0.kind == .missingActivities })

        let html = try summary(configurations, runs: runs).generatedHtmlReport()
        XCTAssertTrue(html.contains("Iteration 2, Configuration 2</span>"))
        XCTAssertTrue(html.contains("data-runs=\"7\""))
    }

    /// Without a repetition the test is one row that counts them.
    func testTheRowCountsTheArgumentsOfEveryConfiguration() throws {
        func arguments(_ names: [String]) -> [JSON] {
            names.map { node("Arguments", $0, result: "Passed") }
        }
        let html = try summary(
            [configuration("1", arguments(["a", "b", "b"])), configuration("2", arguments(["c"]))],
            runs: ["a", "b", "b"].map { run("1", arguments: [$0]) } + [run("2", arguments: ["c"])]
        ).generatedHtmlReport()
        XCTAssertTrue(html.contains(">4 arguments, 2 configurations</span>"))
        XCTAssertTrue(html.contains("data-runs=\"4\""))
    }

    /// `result` is what Xcode calls the test.
    func testAFailedArgumentInOneConfigurationCounts() throws {
        func arguments(_ second: [JSON], _ result: String) -> [JSON] {
            [
                node("Arguments", "1", result: "Passed"),
                node("Arguments", "2", second, result: result),
            ]
        }
        let runs = [
            run("1", arguments: ["1"]), run("1", [failure("boom", 1)], arguments: ["2"]),
            run("1", arguments: ["2"]), run("2", arguments: ["1"]),
            run("2", [failure("boom", 2)], arguments: ["2"]),
        ]
        for result in ["Passed", "Failed"] {
            let testCase = try readCase(
                [
                    configuration("1", arguments(retried("Failed", "Passed"), "Passed")),
                    configuration("2", arguments([message("boom", line: 9)], "Failed")),
                ],
                runs: runs, result: result
            )
            XCTAssertEqual(testCase.status, .failure, result)
            XCTAssertEqual(testCase.standingFailures.count, 1, result)

            let rescued = try readCase(
                [
                    configuration("1", arguments(retried("Failed", "Passed"), "Passed")),
                    configuration("2", arguments([], "Passed")),
                ],
                runs: runs, result: result
            )
            XCTAssertEqual(rescued.status, .mixed, result)

            let unrepeated = try read(
                [
                    configuration("1", arguments([], "Passed")),
                    configuration("2", arguments([message("boom", line: 9)], "Failed")),
                ],
                runs: [], result: result
            )
            XCTAssertEqual(unrepeated.status, .failed, result)
        }
    }

    /// A test without arguments ran more than once too, and has none to count.
    func testTheRowSaysInHowManyConfigurationsTheTestRan() throws {
        let configurations = ["1", "2", "3"].map { configuration($0, result: "Passed") }
        let html = try summary(configurations, runs: ["1", "2", "3"].map { run($0) })
            .generatedHtmlReport()
        XCTAssertTrue(html.contains(">3 configurations</span>"))
        XCTAssertFalse(html.contains("3 arguments"))
    }

    // MARK: Missing runs

    /// Steps that are not in the report must not go unsaid.
    func testAConfigurationWithoutItsRunIsAFault() throws {
        let unrepeated = [
            configuration("1", result: "Passed"), configuration("2", result: "Passed"),
        ]
        let repeated = [
            configuration("1", retried("Failed", "Passed"), result: "Passed"),
            configuration("2", result: "Passed"),
        ]
        for (configurations, runs, isWhole) in [
            (unrepeated, ["1", "2"], true),
            (unrepeated, ["2"], false),
            (unrepeated, ["2", "2"], false),
            (unrepeated, ["2", "3"], true),
            (repeated, ["1", "1", "2"], true),
            (repeated, ["1", "1"], false),
            (repeated, ["1", "2"], false),
            (repeated, ["1", "1", "2", "2"], false),
            (repeated, ["1", "1", "3"], false),
        ] {
            let faults = FaultCollector()
            _ = try readCase(
                configurations, runs: runs.map { run($0) }, result: "Passed", faults: faults
            )
            let missing = faults.faults.filter { $0.kind == .missingActivities }
            XCTAssertEqual(missing.map(\.detail), isWhole ? [] : ["S/t()"], "\(runs)")
        }
    }

    /// A run of no known configuration still has its steps in the report.
    func testStepsOfAnUnknownConfigurationAreKept() throws {
        let iteration = try read(
            [configuration("1", result: "Passed"), configuration("2", result: "Passed")],
            runs: [run("1", [step("a", 1)]), run("9", [step("b", 2)]), run(nil, [step("c", 3)])],
            result: "Passed"
        )
        XCTAssertEqual(describe(iteration.steps), ["a", "b", "c"])
    }
}
