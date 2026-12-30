//
//  JUnitKnownIssueTests.swift
//
//  A test with a known issue (`XCTExpectFailure`, `withKnownIssue`) that also
//  really fails: JUnit writes only the real failure as a `<failure>` (#598), and
//  the reason of the known issue as output (#695).
//
//  The pinned schema calls both a `Failure Message`. Only from 0.2.0 on is a
//  known issue an `Expected Failure`, so the crafted client answers with the
//  same document under either name, as Xcode 27.1 does.
//

import XCResultKit
import XCTest
@testable import XCTestHTMLReportCore

final class JUnitKnownIssueTests: XCTestCase {
    /// With a reason, once however often it failed, and without one. Without a row
    /// in the activities nothing says that the text is a reason.
    func testKnownIssuesAreOutputAndNoFailures() throws {
        try assertReport(
            [
                message("real", line: 7), knownIssue("known"), knownIssue("known"),
                knownIssue("F.swift:6: inner"), knownIssue("nowhere"),
            ],
            [run([failure("real"), known("known"), known("known"), known("Expected failure")])],
            failures: ["F.swift:7: real"],
            output: ["Expected failure: known"]
        )
    }

    /// A crash has neither a location nor, always, a row of its own.
    func testACrashBesideAKnownIssueIsTheOnlyFailure() throws {
        try assertReport(
            [message("Crash: xctest"), knownIssue("known")], [run([known("known")])],
            failures: ["Crash: xctest"], output: ["Expected failure: known"]
        )
    }

    /// Whichever of the messages the join gives the failure's row to.
    func testTheRealFailureWithTheSameTextStays() throws {
        for rows in [[failure("same"), known("same")], [known("same")], [failure("same")]] {
            let messages = [message("same"), knownIssue("same")]
            for messages in [messages, messages.reversed()] {
                XCTAssertEqual(try failures(messages, [run(rows)]), ["same"])
            }
        }
    }

    /// The activities can be another run's, in which the text of this failure
    /// was a known issue.
    func testTheActivitiesDecideNothing() throws {
        XCTAssertEqual(
            try Set(failures(
                [message("same"), message("other", line: 7)],
                [run([known("same"), failure("other")])]
            )),
            ["same", "F.swift:7: other"]
        )
    }

    /// Schema 0.2.0 names a skip too, which this leaves as it was.
    func testASkipMessageIsNoKnownIssue() throws {
        var skip = message("Test skipped")
        skip[Self.newerType] = "Skip Message"
        XCTAssertEqual(
            try failures([message("real", line: 7), knownIssue("known"), skip], [run([])]),
            ["F.swift:7: real", "Test skipped"]
        )
    }

    // MARK: Several runs

    /// The last argument has no run of its own in the activities.
    func testKnownIssuesOfArgumentsAreNoFailures() throws {
        let children = [
            node("Arguments", "1", [knownIssue("known")], "Expected Failure"),
            node("Arguments", "2", [message("real", line: 7), knownIssue("known")]),
            node("Arguments", "3", [message("lost"), knownIssue("F.swift:6: inner")]),
        ]
        XCTAssertEqual(
            try failures(children, [
                run([known("known")], argument: "1"),
                run([known("known"), failure("real")], argument: "2"),
                run([known("lost")], argument: "4"),
            ]),
            ["F.swift:7: real", "lost"]
        )
    }

    func testKnownIssuesOfRepetitionsAreNoFailures() throws {
        let both = [message("real", line: 7), knownIssue("known")]
        let rows = [known("known"), failure("real")]
        XCTAssertEqual(
            try failures(
                [
                    node("Repetition", "Repetition 1", both),
                    node("Repetition", "Repetition 2", [knownIssue("known")], "Expected Failure"),
                    node("Repetition", "Repetition 3", both),
                ],
                [run(rows), run([known("known")]), run(rows)]
            ),
            ["F.swift:7: real", "F.swift:7: real"]
        )
    }

    /// A retry made up for the real failure, so that is no `<failure>` either.
    func testAKnownIssueOfARescuedAttemptIsOutput() throws {
        let suite = try suite(
            [
                node("Repetition", "First Run", [message("real", line: 7), knownIssue("known")]),
                node("Repetition", "Retry 1", [], "Passed"),
            ],
            [run([known("known"), failure("real")]), run([])]
        )
        XCTAssertEqual(suite.failures, 0)
        XCTAssertEqual(suite.cases.flatMap(\.results).map(\.xmlString), [
            "    <system-out>Expected failure: known</system-out>",
            "    <system-err>F.swift:7: real</system-err>",
        ])
    }

    // MARK: The second document

    /// Without a second document to go by, every message stays a failure, and
    /// that is no fault: Xcode 26 has no schema 0.2.0.
    func testWithoutAMatchingDocumentEveryMessageIsAFailure() throws {
        let messages = [message("real", line: 7), knownIssue("known")]
        let answers: [(String, JSON?)] = [
            ("refused", nil),
            ("empty", [:]),
            ("a message less", Self.document([knownIssue("known")])),
            ("a message more", Self.document(messages + [message("more")])),
            ("another order", Self.document(messages.reversed())),
            ("another type", Self.document([message("real", line: 7), node("Other", "known", [])])),
            ("another URL", Self.document([
                messages[0], messages[1].merging(["nodeIdentifierURL": "test://other"]) { $1 },
            ])),
            ("another result", Self.document([
                messages[0], messages[1].merging(["result": "Passed"]) { $1 },
            ])),
        ]
        for (name, answer) in answers {
            let client = CraftedClient(
                tests: Self.document(messages), newer: answer,
                activities: ["testRuns": [run([failure("real")])]]
            )
            let faults = FaultCollector()
            let testCase = try testCase(client, faults)
            XCTAssertEqual(
                testCase.iterations[0].activities.map(\.title), ["F.swift:7: real", "known"], name
            )
            XCTAssertEqual(testCase.iterations[0].expectedFailureReasons, [], name)
            XCTAssertEqual(testCase.iterations[0].activities.map(\.isFailure), [true, true], name)
            XCTAssertEqual(faults.faults.count, 0, name)
        }
    }

    /// Only the location tells these two messages apart. In another order the
    /// real failure would be taken for the known issue.
    func testMessagesWithTheSameTextAreToldApartByLocation() throws {
        let messages = [message("same", line: 7), knownIssue("same")]
        let answers: [(String, JSON, Bool)] = [
            ("same order", Self.document(messages), true),
            ("another order", Self.document(messages.reversed()), false),
            ("another line", Self.document([message("same", line: 8), messages[1]]), false),
        ]
        for (name, answer, isKnown) in answers {
            let testCase = try testCase(CraftedClient(
                tests: Self.document(messages), newer: answer,
                activities: ["testRuns": [run([])]]
            ))
            let iteration = testCase.iterations[0]
            XCTAssertEqual(
                iteration.activities.map(\.title), ["F.swift:7: same"] + (isKnown ? [] : ["same"]),
                name
            )
            XCTAssertEqual(iteration.expectedFailureReasons, [], "\(name): no row")
        }
    }

    /// The message of a crash has no location either, so only the text tells it
    /// from a known issue.
    func testACrashIsToldFromAKnownIssueByText() throws {
        let messages = [message("Crash: App at main()"), knownIssue("known")]
        let answers: [(String, JSON, Bool)] = [
            ("same order", Self.document(messages), true),
            ("another order", Self.document(messages.reversed()), false),
        ]
        for (name, answer, isKnown) in answers {
            let testCase = try testCase(CraftedClient(
                tests: Self.document(messages), newer: answer,
                activities: ["testRuns": [run(isKnown ? [known("known")] : [])]]
            ))
            let iteration = testCase.iterations[0]
            XCTAssertEqual(
                iteration.activities.map(\.title),
                ["Crash: App at main()"] + (isKnown ? [] : ["known"]), name
            )
            XCTAssertTrue(iteration.activities.allSatisfy(\.isFailure), name)
            XCTAssertEqual(iteration.expectedFailureReasons, isKnown ? ["known"] : [], name)
        }
    }

    /// Whatever the second document says: a known issue never has a location.
    func testAMessageWithALocationIsNeverAKnownIssue() throws {
        let located = message("real", line: 7).merging([Self.newerType: "Expected Failure"]) { $1 }
        let testCase = try testCase([located, knownIssue("known")], [run([known("known")])])
        XCTAssertEqual(testCase.iterations[0].activities.map(\.title), ["F.swift:7: real"])
        XCTAssertEqual(testCase.iterations[0].expectedFailureReasons, ["known"])
    }

    /// It is one more call for the bundle, so it is made only if a run that
    /// failed has a message that may be a known issue, or if a warning may have the
    /// text of one.
    func testTheSecondDocumentIsReadOnlyIfItCanMatter() throws {
        let cases: [(Int, [JSON])] = [
            (0, [message("real", line: 7), message("other", line: 8)]),
            (0, [node("Repetition", "Repetition 1", [knownIssue("known")], "Expected Failure")]),
            (0, [node("Repetition", "Repetition 1", [message("Test skipped")], "Skipped")]),
            (0, [message("real", line: 7), node("Runtime Warning", "real", [])]),
            (0, [node(
                "Repetition", "Repetition 1",
                [knownIssue("known"), node("Runtime Warning", "soft", [])], "Expected Failure"
            )]),
            (1, [node(
                "Repetition", "Repetition 1",
                [knownIssue("known"), node("Runtime Warning", "known", [])], "Expected Failure"
            )]),
            (1, [node(
                "Repetition", "Repetition 1",
                [knownIssue("known"), node("Runtime Warning", "Multiple Runtime Warnings", [])],
                "Expected Failure"
            )]),
            (1, [message("real", line: 7), knownIssue("known")]),
            (1, [node("Repetition", "Repetition 1", [knownIssue("known")])]),
        ]
        for (expected, children) in cases {
            let client = CraftedClient(
                tests: Self.document(children), newer: Self.document(children),
                activities: ["testRuns": [run([])]]
            )
            _ = try testCase(client)
            XCTAssertEqual(client.newerReads, expected, "\(children)")
        }
    }

    // MARK: Other reports and the legacy reader

    /// `--json` has neither the row nor the message, as from the legacy reader.
    func testTheJSONRowsLeaveOutAKnownIssue() throws {
        let iteration = try XCTUnwrap(testCase(
            [message("real", line: 7), knownIssue("known")],
            [run([known("known"), failure("real")])]
        ).iterations.first)
        XCTAssertEqual(iteration.activities.map(\.title), ["F.swift:7: real"])
        XCTAssertEqual(iteration.expectedFailureReasons, ["known"])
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
        XCTAssertEqual(iteration.expectedFailureReasons, ["known"])
    }
}

// MARK: - Crafted documents

private extension JUnitKnownIssueTests {
    typealias JSON = [String: Any]

    /// Where a crafted message says what schema 0.2.0 calls it.
    static let newerType = "newerType"

    final class CraftedClient: XCResultToolInvoking {
        let tests: JSON
        /// `nil` for a tool that refuses the version.
        let newer: JSON?
        let activities: JSON
        private(set) var newerReads = 0

        init(tests: JSON, newer: JSON?, activities: JSON) {
            self.tests = tests
            self.newer = newer.map(Self.renaming)
            self.activities = activities
        }

        var bundleDescription: String {
            "Crafted.xcresult"
        }

        func run(_ arguments: [String]) throws -> Data {
            if arguments.contains("summary") {
                return Data(#"{"totalTestCount": 1}"#.utf8)
            }
            return try JSONSerialization.data(
                withJSONObject: arguments.contains("activities") ? activities : tests
            )
        }

        func run(_ arguments: [String], schemaVersion: String) throws -> Data {
            XCTAssertEqual(arguments, ["get", "test-results", "tests"])
            XCTAssertEqual(schemaVersion, "0.2.0")
            newerReads += 1
            guard let newer else {
                throw XCResultToolError.executionFailed(
                    arguments: arguments, status: 1,
                    stderr: "Error: Unknown schema version provided: 0.2.0."
                )
            }
            return try JSONSerialization.data(withJSONObject: newer)
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: run(arguments))
        }

        private static func renaming(_ node: JSON) -> JSON {
            var node = node
            node["nodeType"] = node[newerType] ?? node["nodeType"]
            for key in ["testNodes", "children"] {
                node[key] = (node[key] as? [JSON]).map { $0.map(renaming) }
            }
            return node
        }
    }

    static func node(
        _ type: String, _ name: String, _ children: [JSON], _ result: String = "Failed"
    ) -> JSON {
        ["nodeType": type, "name": name, "children": children, "result": result]
    }

    func node(
        _ type: String, _ name: String, _ children: [JSON], _ result: String = "Failed"
    ) -> JSON {
        Self.node(type, name, children, result)
    }

    func message(_ text: String, line: Int? = nil) -> JSON {
        var message: JSON = ["nodeType": "Failure Message", "name": text]
        message["sourceLocation"] = line.map { ["filePath": "/src/F.swift", "lineNumber": $0] }
        return message
    }

    /// Xcode gives the message of a known issue no location of its own.
    func knownIssue(_ text: String) -> JSON {
        message(text).merging([Self.newerType: "Expected Failure"]) { $1 }
    }

    func run(_ rows: [JSON], argument: String? = nil) -> JSON {
        var run: JSON = ["activities": rows]
        run["arguments"] = argument.map { [["value": $0]] }
        return run
    }

    func known(_ title: String) -> JSON {
        ["title": title, "startTime": 1, "childActivities": [["title": ""]]]
    }

    func failure(_ title: String) -> JSON {
        known(title).merging(["isAssociatedWithFailure": true]) { $1 }
    }

    /// The tests document of a bundle with one failed test.
    static func document(_ children: [JSON]) -> JSON {
        let test = node("Test Case", "t()", children)
            .merging(["nodeIdentifier": "S/t()"]) { $1 }
        let bundle = node("Unit test bundle", "T", [node("Test Suite", "S", [test])])
        return ["devices": [["deviceId": "D"]], "testNodes": [node("Test Plan", "P", [bundle])]]
    }

    func testCase(
        _ client: CraftedClient, _ faults: FaultCollector = FaultCollector()
    ) throws -> ParsedTestCase {
        let reader = ModernResultReader(client: client, payloadStore: nil, faultCollector: faults)
        let suite = try XCTUnwrap(reader.read()?.runs.first?.testables.first?.groups.first)
        return try XCTUnwrap(suite.allTestCases.first)
    }

    func testCase(_ children: [JSON], _ runs: [JSON]) throws -> ParsedTestCase {
        let document = Self.document(children)
        return try testCase(CraftedClient(
            tests: document, newer: document, activities: ["testRuns": runs]
        ))
    }

    /// The JUnit report of the test.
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

    func failures(_ children: [JSON], _ runs: [JSON]) throws -> [String] {
        let suite = try suite(children, runs)
        XCTAssertEqual(suite.failures, 1)
        return suite.cases.flatMap(\.results).filter { $0.state == .failed }.map(\.title)
    }

    /// - Parameter output: What is written as `<system-out>`, which is
    ///   everything else.
    func assertReport(
        _ children: [JSON],
        _ runs: [JSON],
        failures: [String],
        output: [String],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let results = try suite(children, runs).cases.flatMap(\.results)
        XCTAssertEqual(
            results.filter { $0.state == .failed }.map(\.title), failures, file: file, line: line
        )
        XCTAssertEqual(
            results.filter { $0.state != .failed }.map(\.xmlString),
            output.map { "    <system-out>\($0)</system-out>" }, file: file, line: line
        )
    }
}
