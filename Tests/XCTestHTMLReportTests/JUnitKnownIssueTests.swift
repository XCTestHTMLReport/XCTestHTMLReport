//
//  JUnitKnownIssueTests.swift
//
//  A test with a known issue (`XCTExpectFailure`, `withKnownIssue`) that also
//  really fails: JUnit writes only the real failure as a `<failure>` (#598).
//
//  The crafted documents have the shapes Xcode 27.1 writes for the pinned
//  schema: a known issue is one more `Failure Message`, listed after the real
//  ones and without a location, and its row is not flagged as a failure.
//

import XCResultKit
import XCTest
@testable import XCTestHTMLReportCore

final class JUnitKnownIssueTests: XCTestCase {
    func testAKnownIssueWithAReasonIsNoFailure() throws {
        try assertFailures(
            ["F.swift:7: real"],
            others: ["known", "known"],
            messages: [message("real", line: 7), message("known")],
            rows: [known("known"), failure("real")]
        )
    }

    /// Its row does not say which it is, and its message is the assertion's.
    func testAKnownIssueWithoutAReasonIsNoFailure() throws {
        try assertFailures(
            ["F.swift:7: real"],
            others: ["Expected failure", "F.swift:6: inner"],
            messages: [message("real", line: 7), message("F.swift:6: inner")],
            rows: [failure("real"), known("Expected failure")]
        )
    }

    func testSeveralKnownIssuesAreNoFailures() throws {
        try assertFailures(
            ["F.swift:7: a", "F.swift:8: b"],
            messages: [
                message("a", line: 7), message("b", line: 8),
                message("k"), message("k"), message("F.swift:6: inner"),
            ],
            rows: [
                known("k"), known("k"), known("Expected failure"), failure("a"), failure("b"),
            ]
        )
    }

    func testAKnownIssueInsideAStepIsNoFailure() throws {
        try assertFailures(
            ["F.swift:7: real"],
            messages: [message("real", line: 7), message("known")],
            rows: [step("step", [known("known")]), failure("real")]
        )
    }

    /// Xcode does not export the attachment of a known issue, but its row is
    /// still there.
    func testAKnownIssueWithAnAttachmentIsNoFailure() throws {
        var row = known("known")
        row["attachments"] = [["name": "a.txt", "uuid": "U", "timestamp": 1]]
        try assertFailures(
            ["F.swift:7: real"],
            messages: [message("real", line: 7), message("known")],
            rows: [row, failure("real")]
        )
    }

    // MARK: A real failure is never hidden

    /// The reason or the assertion can read like the real failure.
    func testTheRealFailureWithTheSameTextStays() throws {
        try assertFailures(
            ["F.swift:7: same"],
            messages: [message("same", line: 7), message("same")],
            rows: [failure("same"), known("same")]
        )
        try assertFailures(
            ["F.swift:7: same"],
            messages: [message("same", line: 7), message("F.swift:6: same")],
            rows: [failure("same"), known("Expected failure")]
        )
    }

    /// Nothing says which of the two messages is the known issue.
    func testAMessageThatMayBeRealStays() throws {
        try assertFailures(
            ["F.swift:7: real", "F.swift:6: a", "F.swift:8: b"],
            messages: [
                message("real", line: 7), message("F.swift:6: a"), message("F.swift:8: b"),
            ],
            rows: [failure("real"), known("Expected failure")]
        )
    }

    /// The message of a known issue without a reason opens with its line, and
    /// that of a skip or a crash does not.
    func testAMessageThatOpensWithNoLocationStays() throws {
        try assertFailures(
            ["F.swift:7: real", "lost connection"],
            messages: [
                message("real", line: 7), message("F.swift:6: inner"), message("lost connection"),
            ],
            rows: [failure("real"), known("Expected failure")]
        )
    }

    /// In a merged bundle the activities can be another run's.
    func testTheRowOfAnotherRunExplainsNoMessage() throws {
        for rows in [[known("Expected failure")], [failure("other"), known("Expected failure")]] {
            let titles = try failures(
                children: [message("F.swift:7: real")], runs: [run(rows)]
            )
            XCTAssertTrue(titles.contains("F.swift:7: real"), "\(titles)")
        }
        // Not even if its reason is the text of the failure.
        let titles = try failures(
            children: [message("lost connection")],
            runs: [run([failure("other"), known("lost connection")])]
        )
        XCTAssertTrue(titles.contains("lost connection"), "\(titles)")
    }

    /// A located message is a real failure, also if it has no row.
    func testALocatedMessageStays() throws {
        try assertFailures(
            ["F.swift:7: real"],
            messages: [message("real", line: 7)],
            rows: [known("Expected failure")]
        )
    }

    func testAMessageWithoutTheRowOfAKnownIssueStays() throws {
        try assertFailures(
            ["F.swift:7: real", "work"],
            messages: [message("real", line: 7), message("work")],
            rows: [step("work"), failure("real")]
        )
    }

    /// An older Xcode locates no message. Without a reason, nothing then says
    /// that the second one is the known issue and not a real failure, whose
    /// run merely got the activities of another in a merged bundle.
    func testWithoutLocationsOnlyAReasonTellsAKnownIssue() throws {
        try assertFailures(
            ["F.swift:7: real", "F.swift:6: inner"],
            messages: [message("F.swift:7: real"), message("F.swift:6: inner")],
            rows: [failure("real"), known("Expected failure")]
        )
        try assertFailures(
            ["F.swift:7: real"],
            messages: [message("F.swift:7: real"), message("known")],
            rows: [failure("real"), known("known")]
        )
    }

    // MARK: Several runs

    func testKnownIssuesOfArgumentsAreNoFailures() throws {
        let children = [
            node("Arguments", "1", [message("known")], "Expected Failure"),
            node("Arguments", "2", [message("real", line: 7), message("known")]),
            node("Arguments", "3", [message("real", line: 7), message("F.swift:6: inner")]),
        ]
        try assertFailures(["F.swift:7: real", "F.swift:7: real"], children: children, runs: [
            run([known("known")], argument: "1"),
            run([known("known"), failure("real")], argument: "2"),
            run([known("Expected failure"), failure("real")], argument: "3"),
        ])
    }

    func testKnownIssuesOfRepetitionsAreNoFailures() throws {
        let both = [message("real", line: 7), message("known")]
        let rows = [known("known"), failure("real")]
        try assertFailures(
            ["F.swift:7: real", "F.swift:7: real"],
            children: [
                node("Repetition", "Repetition 1", both),
                node("Repetition", "Repetition 2", [message("known")], "Expected Failure"),
                node("Repetition", "Repetition 3", both),
            ],
            runs: [run(rows), run([known("known")]), run(rows)]
        )
    }

    /// Nothing says that the known issue was in the run with the failures.
    func testARunThatIsNotMatchedExplainsNoMessage() throws {
        let titles = try failures(
            children: [node("Arguments", "1", [message("real", line: 7), message("lost")])],
            runs: [run([failure("real"), known("lost")], argument: "2")]
        )
        XCTAssertEqual(titles, ["F.swift:7: real", "lost"])
    }

    /// A retry made up for the real failure, so that is no `<failure>` either.
    func testAKnownIssueOfARescuedAttemptIsOutput() throws {
        let suite = try suite(
            [
                node("Repetition", "First Run", [message("real", line: 7), message("known")]),
                node("Repetition", "Retry 1", [], "Passed"),
            ],
            [run([known("known"), failure("real")]), run([])]
        )
        XCTAssertEqual(suite.failures, 0)
        XCTAssertEqual(suite.cases.flatMap(\.results).map(\.xmlString), [
            "    <system-out>known</system-out>",
            "    <system-err>F.swift:7: real</system-err>",
            "    <system-out>known</system-out>",
        ])
    }

    // MARK: Other reports and the legacy reader

    /// `--json` publishes the row as it always has.
    func testTheJSONRowsKeepTheirFlag() throws {
        let iteration = try XCTUnwrap(testCase(
            [message("real", line: 7), message("known")],
            [run([known("known"), failure("real")])]
        ).iterations.first)
        XCTAssertEqual(iteration.activities.map(\.isFailure), [false, true, true])
    }

    /// The legacy format lists known issues apart from the failures.
    func testTheLegacyReaderReportsOnlyTheRealFailure() throws {
        func value(_ type: String, _ text: String) -> [String: Any] {
            ["_type": ["_name": type], "_value": text]
        }
        func failure(_ text: String) -> [String: Any] {
            [
                "_type": ["_name": "ActionTestFailureSummary"],
                "uuid": value("String", text),
                "message": value("String", text),
                "fileName": value("String", "F.swift"),
                "lineNumber": value("Int", "7"),
                "isPerformanceFailure": value("Bool", "false"),
            ]
        }
        func array(_ values: [[String: Any]]) -> [String: Any] {
            ["_type": ["_name": "Array"], "_values": values]
        }
        let summary = try XCTUnwrap(ActionTestSummary([
            "_type": ["_name": "ActionTestSummary"],
            "name": value("String", "t()"),
            "identifier": value("String", "S/t()"),
            "testStatus": value("String", "Failure"),
            "duration": value("Double", "0"),
            "failureSummaries": array([failure("real")]),
            "expectedFailures": array([[
                "_type": ["_name": "ActionTestExpectedFailure"],
                "failureReason": value("String", "known"),
                "failureSummary": failure("inner"),
                "isTopLevelFailure": value("Bool", "true"),
            ]]),
        ] as [String: AnyObject]))
        let bundle = URL(fileURLWithPath: "/nonexistent.xcresult")
        let reader = LegacyResultReader(
            file: ResultFile(url: bundle, faultCollector: FaultCollector())
        )
        let iteration = reader.iteration(from: summary, status: .failed, duration: 0)
        XCTAssertEqual(iteration.activities.count, 1)
        XCTAssertTrue(iteration.activities[0].title.hasSuffix("real"))
    }
}

// MARK: - Crafted documents

private extension JUnitKnownIssueTests {
    typealias JSON = [String: Any]

    struct CraftedClient: XCResultToolInvoking {
        let tests: JSON
        let activities: JSON

        var bundleDescription: String {
            "Crafted.xcresult"
        }

        func run(_: [String]) throws -> Data {
            Data()
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            let document = arguments.contains("activities") ? activities : tests
            return try JSONDecoder().decode(
                type, from: JSONSerialization.data(withJSONObject: document)
            )
        }
    }

    func node(
        _ type: String, _ name: String, _ children: [JSON], _ result: String = "Failed"
    ) -> JSON {
        ["nodeType": type, "name": name, "children": children, "result": result]
    }

    func message(_ text: String, line: Int? = nil) -> JSON {
        var message: JSON = ["nodeType": "Failure Message", "name": text]
        message["sourceLocation"] = line.map { ["filePath": "/src/F.swift", "lineNumber": $0] }
        return message
    }

    func run(_ rows: [JSON], argument: String? = nil) -> JSON {
        var run: JSON = ["activities": rows]
        run["arguments"] = argument.map { [["value": $0]] }
        return run
    }

    func step(_ title: String, _ children: [JSON] = []) -> JSON {
        [
            "title": title, "startTime": 1, "childActivities": children,
            "activityType": "com.apple.dt.xctest.activity-type.userCreated",
        ]
    }

    func known(_ title: String) -> JSON {
        ["title": title, "startTime": 1, "childActivities": [["title": ""]]]
    }

    func failure(_ title: String) -> JSON {
        known(title).merging(["isAssociatedWithFailure": true]) { $1 }
    }

    /// What the modern reader makes of one failed test.
    func testCase(_ children: [JSON], _ runs: [JSON]) throws -> ParsedTestCase {
        let test = node("Test Case", "t()", children)
            .merging(["nodeIdentifier": "S/t()"]) { $1 }
        let bundle = node("Unit test bundle", "T", [node("Test Suite", "S", [test])])
        let reader = ModernResultReader(
            client: CraftedClient(
                tests: [
                    "devices": [["deviceId": "D"]],
                    "testNodes": [node("Test Plan", "P", [bundle])],
                ],
                activities: ["testRuns": runs]
            ),
            payloadStore: nil,
            faultCollector: FaultCollector()
        )
        let suite = try XCTUnwrap(reader.read()?.runs.first?.testables.first?.groups.first)
        return try XCTUnwrap(suite.allTestCases.first)
    }

    func assertFailures(
        _ expected: [String],
        others: [String]? = nil,
        messages: [JSON],
        rows: [JSON],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        try assertFailures(
            expected, others: others, children: messages, runs: [run(rows)],
            file: file, line: line
        )
    }

    /// The JUnit report of one failed test.
    func suite(_ children: [JSON], _ runs: [JSON]) throws -> JUnitReport.TestSuite {
        let run = try ParsedRun(
            destination: SyntheticResult.parsedRun.destination,
            logReference: nil,
            testables: [ParsedTestable(targetName: "T", groups: [ParsedGroup(
                name: "S", identifier: "S", duration: 0,
                children: [.testCase(testCase(children, runs))]
            )])]
        )
        return try XCTUnwrap(Summary(
            parsedRuns: [run],
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        ).junit(includeRunDestinationInfo: false).suites.first)
    }

    func failures(children: [JSON], runs: [JSON]) throws -> [String] {
        try suite(children, runs).cases.flatMap(\.results)
            .filter { $0.state == .failed }.map(\.title)
    }

    /// - Parameter others: The titles written as `<system-out>`, which is
    ///   everything that is no `<failure>`.
    func assertFailures(
        _ expected: [String],
        others: [String]? = nil,
        children: [JSON],
        runs: [JSON],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let suite = try suite(children, runs)
        let results = try XCTUnwrap(suite.cases.first).results
        XCTAssertEqual(suite.failures, 1, file: file, line: line)
        XCTAssertEqual(
            results.filter { $0.state == .failed }.map(\.title), expected, file: file, line: line
        )
        if let others {
            XCTAssertEqual(
                results.filter { $0.state != .failed }.map(\.xmlString),
                others.map { "    <system-out>\($0)</system-out>" },
                file: file, line: line
            )
        }
    }
}
