//
//  ParameterizedFailureTests.swift
//
//  Why an argument of a parameterized Swift Testing test failed (#595). The
//  modern format keeps the message under the argument, and the activities in
//  one run per argument. The reader looked for both where an unparameterized
//  test has them, so it found neither unless the first argument was the one
//  that failed.
//
//  The crafted documents have the shapes Xcode 27.1 writes.
//

import XCTest
@testable import XCTestHTMLReportCore

final class ParameterizedFailureTests: XCTestCase {
    func testAFailureOfALaterArgumentIsReported() throws {
        let iteration = try read(
            children: [
                argument("100"),
                argument("250", [message("boom", line: 7)]),
                argument("300"),
            ],
            runs: [run(["100"]), run(["250"], [failure("boom", 2)]), run(["300"])]
        )
        XCTAssertEqual(describe(iteration.activities), ["! F.swift:7: boom"])
        XCTAssertEqual(describe(iteration.steps), ["! F.swift:7: boom"])
        XCTAssertNotNil(iteration.activities.first?.start, "it claimed the activity row")
        XCTAssertEqual(iteration.status, .failed)
    }

    /// The runs need not come in the order of the arguments. The rows keep the
    /// order of the runs, as on legacy.
    func testTheSameTextOnTwoLinesStaysWithItsArgument() throws {
        let iteration = try read(
            children: [
                argument("1", [message("boom", line: 10)]),
                argument("2", [message("boom", line: 12)]),
            ],
            runs: [
                run(["2"], [step("two", 1), failure("boom", 2)]),
                run(["1"], [step("one", 1), failure("boom", 2)]),
            ]
        )
        XCTAssertEqual(
            describe(iteration.activities),
            ["two", "! F.swift:12: boom", "one", "! F.swift:10: boom"]
        )
    }

    /// `-retry-tests-on-failure` puts the messages one level further down.
    func testEveryAttemptOfAnArgumentIsReported() throws {
        let iteration = try read(
            children: [
                argument("1"),
                argument("2", [
                    repetition([message("first", line: 5)]),
                    repetition([message("second", line: 5)]),
                ]),
            ],
            runs: [
                run(["2"], [failure("first", 1)]),
                run(["1"]),
                run(["2"], [failure("second", 2)]),
            ]
        )
        XCTAssertEqual(
            describe(iteration.activities), ["! F.swift:5: first", "! F.swift:5: second"]
        )
    }

    /// The node joins several values with ", " and writes a line break as a
    /// space.
    func testRunsAreMatchedByAllTheirValues() throws {
        let iteration = try read(
            children: [
                argument(#""a, b", 1"#, [message("boom", line: 1)]),
                argument(#""c d", 1"#, [message("boom", line: 2)]),
            ],
            runs: [
                run(["\"c\nd\"", "1"], [step("c", 1), failure("boom", 2)]),
                run([#""a, b""#, "1"], [step("a", 1), failure("boom", 2)]),
            ]
        )
        XCTAssertEqual(
            describe(iteration.activities), ["c", "! F.swift:2: boom", "a", "! F.swift:1: boom"]
        )
    }

    /// Two arguments can describe themselves alike.
    func testArgumentsWithTheSameNameAreEachReportedOnce() throws {
        let iteration = try read(
            children: [
                argument("same", [message("one", line: 1)]),
                argument("same", [message("two", line: 2)]),
            ],
            runs: [run(["same"], [failure("two", 1)]), run(["same"], [failure("one", 2)])]
        )
        XCTAssertEqual(
            Set(describe(iteration.activities)), ["! F.swift:1: one", "! F.swift:2: two"]
        )
        XCTAssertEqual(iteration.activities.count, 2)
    }

    /// Should a tool not say which argument a run had, the failures are still
    /// reported, and once.
    func testRunsThatNameNoArgumentLoseNothing() throws {
        let iteration = try read(
            children: [argument("1"), argument("2", [message("boom", line: 7)])],
            runs: [run(nil), run(nil, [step("work", 1), failure("boom", 2)])]
        )
        XCTAssertEqual(describe(iteration.activities), ["work", "! F.swift:7: boom"])
    }

    func testAMessageOnTheTestItselfIsReportedOnce() throws {
        let iteration = try read(
            children: [message("boom", line: 7), argument("1"), argument("2")],
            runs: [run(["1"]), run(["2"], [failure("boom", 1)])]
        )
        XCTAssertEqual(describe(iteration.activities), ["! F.swift:7: boom"])
    }

    func testMessagesAreReportedWithoutAnyRuns() throws {
        let iteration = try read(
            children: [argument("1", [message("boom", line: 7)])], runs: []
        )
        XCTAssertEqual(describe(iteration.activities), ["! F.swift:7: boom"])
    }

    // MARK: The JUnit report

    func testJUnitGivesTheReasonInsteadOfTheStatus() throws {
        let result = try reader(
            children: [argument("1"), argument("2", [message("boom", line: 7)])],
            runs: [run(["1"]), run(["2"], [failure("boom", 1)])]
        ).read()
        let summary = try Summary(
            parsedRuns: XCTUnwrap(result).runs,
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        )
        let testCase = try XCTUnwrap(
            summary.junit(includeRunDestinationInfo: false).suites.flatMap(\.cases).first
        )
        XCTAssertEqual(
            testCase.results.filter { $0.state == .failed }.map(\.title), ["F.swift:7: boom"]
        )
    }

    // MARK: Private

    private struct CraftedClient: XCResultToolInvoking {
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

    private typealias JSON = [String: Any]

    private func node(_ type: String, _ name: String, _ children: [JSON] = []) -> JSON {
        ["nodeType": type, "name": name, "children": children]
    }

    private func argument(_ name: String, _ children: [JSON] = []) -> JSON {
        node("Arguments", name, children)
            .merging(["result": children.isEmpty ? "Passed" : "Failed"]) { $1 }
    }

    private func repetition(_ children: [JSON]) -> JSON {
        node("Repetition", "Run", children).merging(["result": "Failed"]) { $1 }
    }

    private func message(_ text: String, line: Int) -> JSON {
        node("Failure Message", text)
            .merging(["sourceLocation": ["filePath": "/src/F.swift", "lineNumber": line]]) { $1 }
    }

    private func run(_ values: [String]?, _ activities: [JSON] = []) -> JSON {
        var run: JSON = ["activities": activities]
        run["arguments"] = values.map { $0.map { ["value": $0] } }
        return run
    }

    private func step(_ title: String, _ start: Int) -> JSON {
        ["title": title, "startTime": start]
    }

    private func failure(_ title: String, _ start: Int) -> JSON {
        step(title, start).merging([
            "isAssociatedWithFailure": true,
            "childActivities": [["title": "", "isAssociatedWithFailure": false]],
        ]) { $1 }
    }

    /// Reads a bundle holding one failed test with these children and runs.
    private func reader(children: [JSON], runs: [JSON]) throws -> ModernResultReader {
        let test = node("Test Case", "t(n:)", children)
            .merging(["nodeIdentifier": "S/t(n:)", "result": "Failed"]) { $1 }
        let plan = node("Test Plan", "P", [
            node("Unit test bundle", "B", [node("Test Suite", "S", [test])]),
        ])
        return try ModernResultReader(
            client: CraftedClient(
                tests: JSONSerialization.data(withJSONObject: [
                    "devices": [["deviceId": "D"]], "testNodes": [plan],
                ]),
                activities: JSONSerialization.data(withJSONObject: ["testRuns": runs])
            ),
            payloadStore: nil,
            faultCollector: FaultCollector()
        )
    }

    private func read(children: [JSON], runs: [JSON]) throws -> ParsedIteration {
        let result = try reader(children: children, runs: runs).read()
        let suite = try XCTUnwrap(result?.runs.first?.testables.first?.groups.first)
        let testCase = try XCTUnwrap(suite.allTestCases.first)
        XCTAssertEqual(testCase.iterations.count, 1)
        return try XCTUnwrap(testCase.iterations.first)
    }

    private func describe(_ rows: [ParsedActivity]) -> [String] {
        rows.map { ($0.isFailure ? "! " : "") + $0.title }
    }
}
