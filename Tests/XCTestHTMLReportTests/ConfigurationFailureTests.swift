//
//  ConfigurationFailureTests.swift
//
//  Why a test failed or was skipped when its test plan has several
//  configurations (#611). The modern format then puts a node for each
//  configuration between the test and its messages, and the activities in one
//  run per configuration. The reader looked for the messages right under the
//  test, and only at the first run.
//
//  The crafted documents have the shapes Xcode 27.1 writes.
//

import XCTest
@testable import XCTestHTMLReportCore

final class ConfigurationFailureTests: XCTestCase {
    func testAFailureInEveryConfigurationIsReportedForEach() throws {
        let iteration = try read(
            [
                configuration("1", [message("boom", line: 7)]),
                configuration("2", [message("boom", line: 9)]),
            ],
            // Xcode does not always list them in the order of the configurations.
            runs: [
                run("2", [step("two", 3), failure("boom", 4)]),
                run("1", [step("one", 1), failure("boom", 2)]),
            ]
        )
        let expected = ["one", "! F.swift:7: boom", "two", "! F.swift:9: boom"]
        XCTAssertEqual(describe(iteration.activities), expected)
        XCTAssertEqual(describe(iteration.steps), expected)
        XCTAssertEqual(
            iteration.activities.map { $0.start?.timeIntervalSince1970 }, [1, 2, 3, 4]
        )
    }

    func testAFailureInTheSecondConfigurationOnlyIsReported() throws {
        let iteration = try read(
            [configuration("1", result: "Passed"), configuration("2", [message("boom", line: 7)])],
            runs: [run("1", [step("one", 1)]), run("2", [step("two", 2), failure("boom", 3)])]
        )
        XCTAssertEqual(describe(iteration.activities), ["one", "two", "! F.swift:7: boom"])
        XCTAssertEqual(iteration.status, .failed)
        XCTAssertEqual(iteration.duration, 0.5, "the test's own")
    }

    /// The row is one test's, so it has the steps of every run (#620).
    func testAPassingTestHasTheStepsOfEveryRun() throws {
        let iteration = try read(
            [configuration("1", result: "Passed"), configuration("2", result: "Passed")],
            runs: [run("1", [step("one", 1)]), run("2", [step("two", 2)])], result: "Passed"
        )
        XCTAssertEqual(describe(iteration.activities), ["one", "two"])
        XCTAssertEqual(describe(iteration.steps), ["one", "two"])
    }

    /// A crash has a message and no row.
    func testACrashInOneConfigurationIsReported() throws {
        let iteration = try read(
            [configuration("1", result: "Passed"), configuration("2", [message("Crash: xctest")])],
            runs: [run("1"), run("2", [step("before", 1)])]
        )
        XCTAssertEqual(describe(iteration.activities), ["before", "! Crash: xctest"])
    }

    func testASkippedTestHasItsReasons() throws {
        let iteration = try read(
            [
                configuration("1", [message("Test skipped - a")], result: "Skipped"),
                configuration("2", [message("Test skipped - b")], result: "Skipped"),
            ],
            runs: [run("1"), run("2")], result: "Skipped"
        )
        XCTAssertEqual(
            describe(iteration.activities), ["! Test skipped - a", "! Test skipped - b"]
        )
    }

    /// The reason must not be listed as one more failure.
    func testASkipInOneConfigurationIsNoFailure() throws {
        let skipped = configuration("1", [message("Test skipped - a")], result: "Skipped")
        let passed = try read(
            [skipped, configuration("2", result: "Passed")],
            runs: [run("1"), run("2")], result: "Passed"
        )
        XCTAssertEqual(describe(passed.activities), ["Test skipped - a"])

        let failed = [skipped, configuration("2", [message("boom", line: 7)])]
        let runs = [run("1"), run("2", [failure("boom", 1)])]
        XCTAssertEqual(
            try describe(read(failed, runs: runs).steps), ["Test skipped - a", "! F.swift:7: boom"]
        )
        let testCase = try junit(failed, runs: runs)
        XCTAssertEqual(
            testCase.results.filter { $0.state == .failed }.map(\.title), ["F.swift:7: boom"]
        )
        XCTAssertTrue(testCase.results.contains { $0.title == "Test skipped - a" })
    }

    /// The report draws no expected failure, nor does it lend its text to a
    /// real one.
    func testAnExpectedFailureInOneConfigurationIsNotReported() throws {
        let expected = configuration("1", [message("boom")], result: "Expected Failure")
        let iteration = try read(
            [expected, configuration("2", [message("boom", line: 7)])],
            runs: [run("1", [known("boom", 1)]), run("2", [failure("boom", 2)])]
        )
        XCTAssertEqual(describe(iteration.activities), ["! F.swift:7: boom"])
        XCTAssertEqual(describe(iteration.steps), ["! F.swift:7: boom"])
    }

    /// A merged bundle does not list the repetitions in the order of the runs:
    /// here are two runs with a retry each.
    func testEveryRepetitionInAConfigurationIsReported() throws {
        let testCase = try readCase(
            [
                configuration("1", [
                    attempt("First Run", 1, "Failed", [message("first", line: 1)]),
                    attempt("First Run", 1, "Failed", [message("third", line: 3)]),
                    attempt("Retry 1", 2, "Failed", [message("second", line: 2)]),
                    attempt("Retry 1", 2, "Failed", [message("fourth", line: 4)]),
                ]),
                configuration("2", result: "Passed"),
            ],
            runs: [
                run("1", [failure("first", 1)]), run("1", [failure("second", 2)]),
                run("1", [failure("third", 3)]), run("1", [failure("fourth", 4)]),
                run("2", [step("two", 5)]),
            ]
        )
        XCTAssertEqual(
            testCase.iterations.map { describe($0.activities) },
            [
                ["two"], ["! F.swift:1: first"], ["! F.swift:3: third"], ["! F.swift:2: second"],
                ["! F.swift:4: fourth"],
            ]
        )
    }

    /// The runs of a parameterized test come in no order at all.
    func testArgumentsAreMatchedWithinTheirConfiguration() throws {
        func arguments(line: Int) -> [JSON] {
            [
                node("Arguments", "1", result: "Passed"),
                node("Arguments", "2", [message("boom", line: line)], result: "Failed"),
            ]
        }
        let iteration = try read(
            [configuration("1", arguments(line: 5)), configuration("2", arguments(line: 6))],
            runs: [
                run("1", arguments: ["1"]),
                run("2", [failure("boom", 1)], arguments: ["2"]),
                run("1", [failure("boom", 2)], arguments: ["2"]),
                run("2", [step("passed", 3)], arguments: ["1"]),
            ]
        )
        XCTAssertEqual(
            describe(iteration.activities), ["! F.swift:5: boom", "! F.swift:6: boom", "passed"]
        )
    }

    // MARK: Crafted documents

    struct CraftedClient: XCResultToolInvoking {
        let tests: Data
        let activities: Data

        var bundleDescription: String {
            "Crafted.xcresult"
        }

        func run(_: [String]) throws -> Data {
            Data()
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try JSONDecoder().decode(
                type, from: arguments.contains("activities") ? activities : tests
            )
        }
    }

    typealias JSON = [String: Any]

    func node(
        _ type: String, _ name: String, _ children: [JSON] = [], result: String? = nil
    ) -> JSON {
        var node: JSON = ["nodeType": type, "name": name, "children": children]
        node["result"] = result
        return node
    }

    func configuration(
        _ id: String, _ children: [JSON] = [], result: String = "Failed"
    ) -> JSON {
        node("Test Plan Configuration", "Configuration \(id)", children, result: result)
            .merging(["nodeIdentifier": id]) { $1 }
    }

    /// Xcode gives a skip, a crash and a known issue no location.
    func message(_ text: String, line: Int? = nil) -> JSON {
        var message = node("Failure Message", text)
        message["sourceLocation"] = line.map { ["filePath": "/src/F.swift", "lineNumber": $0] }
        return message
    }

    func run(
        _ configuration: String?, _ activities: [JSON] = [], arguments: [String]? = nil
    ) -> JSON {
        var run: JSON = ["activities": activities]
        run["testPlanConfiguration"] = configuration.map { ["configurationId": $0] }
        run["arguments"] = arguments.map { $0.map { ["value": $0] } }
        return run
    }

    func step(_ title: String, _ start: Int) -> JSON {
        ["title": title, "startTime": start]
    }

    func failure(_ title: String, _ start: Int) -> JSON {
        known(title, start).merging(["isAssociatedWithFailure": true]) { $1 }
    }

    /// Not flagged, but with a frame like a failure's.
    func known(_ title: String, _ start: Int) -> JSON {
        step(title, start).merging(["childActivities": [["title": ""]]]) { $1 }
    }

    /// Reads a bundle holding one test with these configurations and runs.
    func parse(
        _ configurations: [JSON], runs: [JSON], result: String,
        faults: FaultCollector = FaultCollector()
    ) throws -> ParsedResult {
        let test = node("Test Case", "t()", configurations, result: result)
            .merging(["nodeIdentifier": "S/t()", "durationInSeconds": 0.5]) { $1 }
        let plan = node("Test Plan", "P", [
            node("Unit test bundle", "B", [node("Test Suite", "S", [test])]),
        ])
        let reader = try ModernResultReader(
            client: CraftedClient(
                tests: JSONSerialization.data(withJSONObject: [
                    "devices": [["deviceId": "D"]], "testNodes": [plan],
                ]),
                activities: JSONSerialization.data(withJSONObject: ["testRuns": runs])
            ),
            payloadStore: nil,
            faultCollector: faults
        )
        return try XCTUnwrap(reader.read())
    }

    func read(
        _ configurations: [JSON], runs: [JSON], result: String = "Failed"
    ) throws -> ParsedIteration {
        let testCase = try readCase(configurations, runs: runs, result: result)
        XCTAssertEqual(testCase.iterations.count, 1)
        return try XCTUnwrap(testCase.iterations.first)
    }

    func readCase(
        _ configurations: [JSON], runs: [JSON], result: String = "Failed",
        faults: FaultCollector = FaultCollector()
    ) throws -> ParsedTestCase {
        let parsed = try parse(configurations, runs: runs, result: result, faults: faults)
        let suite = try XCTUnwrap(parsed.runs.first?.testables.first?.groups.first)
        return try XCTUnwrap(suite.allTestCases.first)
    }

    func junit(_ configurations: [JSON], runs: [JSON]) throws -> JUnitReport.TestCase {
        try XCTUnwrap(
            summary(configurations, runs: runs)
                .junit(includeRunDestinationInfo: false).suites.flatMap(\.cases).first
        )
    }

    func summary(_ configurations: [JSON], runs: [JSON]) throws -> Summary {
        try Summary(
            parsedRuns: parse(configurations, runs: runs, result: "Failed").runs,
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        )
    }

    func describe(_ rows: [ParsedActivity]) -> [String] {
        rows.map { ($0.isFailure ? "! " : "") + $0.title }
    }
}

// MARK: - Messages that belong to no run

extension ConfigurationFailureTests {
    /// Should a tool not say which configuration a run had, or have no runs,
    /// the failures are still reported, and once.
    func testMessagesWithoutTheirRunAreReportedOnce() throws {
        let children = [
            configuration("1", result: "Passed"), configuration("2", [message("boom", line: 7)]),
        ]
        XCTAssertEqual(
            try describe(read(
                children, runs: [run(nil, [step("one", 1)]), run(nil, [failure("boom", 2)])]
            ).activities),
            ["one", "! F.swift:7: boom"]
        )
        XCTAssertEqual(try describe(read(children, runs: []).activities), ["! F.swift:7: boom"])
    }

    /// The skip and the expected failure keep what they are without a run too.
    func testMessagesWithoutTheirRunKeepTheResultOfTheirConfiguration() throws {
        let children = [
            configuration("1", [message("Test skipped - a")], result: "Skipped"),
            configuration("2", [message("known")], result: "Expected Failure"),
            configuration("3", [message("boom", line: 7)]),
        ]
        for runs in [[], [run(nil), run(nil), run(nil)]] {
            XCTAssertEqual(
                try describe(read(children, runs: runs).activities),
                ["Test skipped - a", "! F.swift:7: boom"]
            )
        }
    }

    /// Such a message can be about any argument, but only of its configuration.
    func testAMessageBesideTheArgumentsStaysInItsConfiguration() throws {
        func failed(_ id: String, line: Int) -> JSON {
            configuration(id, [
                message("boom", line: line), node("Arguments", "1", result: "Failed"),
            ])
        }
        let known = configuration(
            "3", [message("known"), node("Arguments", "1", result: "Expected Failure")],
            result: "Expected Failure"
        )
        let iteration = try read(
            [failed("1", line: 7), failed("2", line: 9), known],
            runs: [
                run("2", [failure("boom", 2)], arguments: ["1"]),
                run("1", [failure("boom", 1)], arguments: ["1"]),
                run("3", arguments: ["1"]),
            ]
        )
        XCTAssertEqual(describe(iteration.activities), ["! F.swift:7: boom", "! F.swift:9: boom"])
        XCTAssertEqual(iteration.activities.map { $0.start?.timeIntervalSince1970 }, [1, 2])
    }
}

// MARK: - Arguments with a name that was cut

/// Xcode cuts the name of an `Arguments` node after 256 characters (#670). What
/// the report leaves out for a short argument it leaves out for a long one too.
extension ConfigurationFailureTests {
    /// Two arguments with short descriptions, and two with long ones that begin
    /// alike.
    private var argumentPairs: [(descriptions: [String], names: [String])] {
        let start = String(repeating: "x", count: 256)
        return [(["1", "2"], ["1", "2"]), ([start + "1", start + "2"], [start, start])]
    }

    func testEveryRunOfALongArgumentHasItsSteps() throws {
        for (descriptions, names) in argumentPairs {
            func arguments(_ children: [JSON], result: String) -> [JSON] {
                [
                    node("Arguments", names[0], result: "Passed"),
                    node("Arguments", names[1], children, result: result),
                ]
            }
            let iteration = try read(
                [
                    configuration("1", arguments([], result: "Passed"), result: "Passed"),
                    configuration("2", arguments([message("boom", line: 7)], result: "Failed")),
                ],
                runs: [
                    run("1", [step("first", 1)], arguments: [descriptions[0]]),
                    run("1", [step("second", 2)], arguments: [descriptions[1]]),
                    run("2", [step("third", 3)], arguments: [descriptions[0]]),
                    run(
                        "2", [step("fourth", 4), failure("boom", 5)], arguments: [descriptions[1]]
                    ),
                ]
            )
            XCTAssertEqual(
                describe(iteration.activities),
                ["first", "second", "third", "fourth", "! F.swift:7: boom"]
            )
        }
    }

    /// The report draws no expected failure of a run that had nothing else.
    func testAnExpectedFailureOfALongArgumentIsNotReported() throws {
        for (descriptions, names) in argumentPairs {
            let iteration = try read(
                [configuration("1", [
                    node("Arguments", names[0], [message("why")], result: "Expected Failure"),
                    node("Arguments", names[1], [message("boom", line: 7)], result: "Failed"),
                ])],
                runs: [
                    run("1", [step("one", 1), known("why", 2)], arguments: [descriptions[0]]),
                    run("1", [step("two", 3), failure("boom", 4)], arguments: [descriptions[1]]),
                ]
            )
            XCTAssertEqual(describe(iteration.activities), ["one", "two", "! F.swift:7: boom"])
        }
    }
}
