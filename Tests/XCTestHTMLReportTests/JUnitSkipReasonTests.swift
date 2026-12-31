//
//  JUnitSkipReasonTests.swift
//
//  Why a test was skipped or cancelled, as the `message` of its `<skipped>`
//  (#717). The texts are those Xcode 26.6, 27.1 and 27.3 write.
//

import XCResultKit
import XCTest
@testable import XCTestHTMLReportCore

final class JUnitSkipReasonTests: XCTestCase {
    func testTheReasonIsTheMessage() throws {
        for reason in [
            "Test skipped - why", "Test skipped: why", "Test cancelled: why",
            "Test case cancelled: why", "Test skipped - Test skipped", "Test skipped - ---",
            "Test skipped: :", "Test skipped - -", "Test skipped -\n\nwhy",
        ] {
            try assertSkipped([attempt([reason])], reason)
        }
    }

    /// Xcode has a text for a skip without a reason, or with a blank one, too.
    func testWithoutAReasonThereIsNoMessage() throws {
        for text in [
            "Test skipped", "Test cancelled", "Test case cancelled", "Test skipped: ",
            "Test cancelled: ", "Test skipped -   ", "Test skipped:   ", "",
        ] {
            try assertSkipped([attempt([text])], nil)
            XCTAssertTrue(try report([attempt([text])]).xmlString.contains("    <skipped/>\n"))
        }
        try assertSkipped([attempt([])], nil)
    }

    /// The arguments of a test, or its test plan configurations, are one attempt.
    func testDifferentReasonsAreAllWrittenOnce() throws {
        let reasons = ["Test case cancelled: b", "Test case cancelled", "Test case cancelled: a"]
        try assertSkipped(
            [attempt(reasons + reasons)], "Test case cancelled: b\nTest case cancelled: a"
        )
        try assertSkipped(
            [attempt(["Test skipped - b"], 1), attempt(["Test skipped - a"], 2),
             attempt(["Test skipped - b"], 3), attempt(["Test skipped"], 4)],
            "Test skipped - b\nTest skipped - a"
        )
    }

    /// A step says nothing of the skip, and neither does a known issue.
    func testOnlyTheReasonIsWritten() throws {
        let rows = [
            SyntheticResult.activity(title: "step"),
            row("Test case cancelled: why"),
        ]
        try assertSkipped([SyntheticResult.iteration(
            number: nil, status: .skipped, activities: rows, expectedFailureReasons: ["known"]
        )], "Test case cancelled: why")
    }

    /// Markup, line breaks and characters that XML does not allow.
    func testAnyReasonLeavesTheReportReadable() throws {
        try assertSkipped(
            [attempt(["Test skipped - a <b> & \"c\" 'd' ]]>\none\ttwo\r\nthree \u{1B}[0m é 🙂"])],
            "Test skipped - a <b> & \"c\" 'd' ]]>\none\ttwo\r\nthree \u{FFFD}[0m é 🙂"
        )
    }

    /// Statuses are as before, so the reason stays with the other output.
    func testATestThatIsNotSkippedHasNoSkippedElement() throws {
        let skipped = attempt(["Test skipped - why"], 1)
        for (status, count) in [(ParsedStatus.passed, 0), (.failed, 1)] {
            let other = SyntheticResult.iteration(number: 2, status: status, activities: [])
            let report = try report([skipped, other])
            let document = try XMLDocument(data: Data(report.xmlString.utf8))
            XCTAssertEqual(try document.nodes(forXPath: "//skipped").count, 0)
            XCTAssertEqual(report.skipped, 0)
            XCTAssertEqual(report.failures, count)
            XCTAssertEqual(
                try document.nodes(forXPath: "//testcase/system-err").map(\.stringValue),
                ["Test skipped - why"]
            )
        }
    }

    // MARK: The readers

    func testTheLegacyReaderHasTheReasonOfEachArgument() throws {
        let iterations = try ["Test case cancelled: a", "Test case cancelled", nil].map {
            try legacyIteration(skipNotice: $0)
        }
        try assertSkipped(
            LegacyResultReader.mergingArgumentExecutions(iterations), "Test case cancelled: a"
        )
        try assertSkipped([iterations[1]], nil)
        try assertSkipped([iterations[2]], nil)
    }

    /// One node for each argument, configuration or attempt.
    func testTheModernReaderHasTheReasonOfEachRun() throws {
        for type in ["Arguments", "Test Plan Configuration", "Repetition"] {
            func run(_ number: Int, _ reason: String) -> JSON {
                [
                    "nodeType": type, "name": "\(type) \(number)", "nodeIdentifier": "\(number)",
                    "result": "Skipped", "children": [message("Test skipped - \(reason)")],
                ]
            }
            let children = [run(1, "a"), run(2, "b"), run(3, "a")]
            try assertSkipped(
                modernIterations(children),
                "Test skipped - a\nTest skipped - b",
                type
            )
        }
        try assertSkipped(modernIterations([message("Test skipped - a")]), "Test skipped - a")
        try assertSkipped(modernIterations([message("Test skipped")]), nil)
    }

    /// The other argument passed, and one met a known issue.
    func testTheModernReaderHasTheReasonOfACancelledArgument() throws {
        func argument(_ name: String, _ result: String, _ children: [JSON]) -> JSON {
            ["nodeType": "Arguments", "name": name, "result": result, "children": children]
        }
        try assertSkipped(modernIterations([
            argument("1", "Passed", []),
            argument("2", "Skipped", [message("Test case cancelled: two")]),
            argument("3", "Expected Failure", [message("known")]),
        ]), "Test case cancelled: two")
    }
}

private extension JUnitSkipReasonTests {
    typealias JSON = [String: Any]

    struct CraftedClient: XCResultToolInvoking {
        let tests: JSON
        let bundleDescription = "Crafted.xcresult"

        func run(_ arguments: [String]) throws -> Data {
            if arguments.contains("summary") {
                return Data(#"{"totalTestCount": 1}"#.utf8)
            }
            let activities: JSON = ["testRuns": [JSON]()]
            return try JSONSerialization.data(
                withJSONObject: arguments.contains("activities") ? activities : tests
            )
        }

        func run(_ arguments: [String], schemaVersion _: String) throws -> Data {
            throw XCResultToolError.executionFailed(
                arguments: arguments, status: 1, stderr: "Error: Unknown schema version provided"
            )
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: run(arguments))
        }
    }

    func message(_ text: String) -> JSON {
        ["nodeType": "Failure Message", "name": text]
    }

    func modernIterations(_ children: [JSON]) throws -> [ParsedIteration] {
        let test: JSON = [
            "nodeType": "Test Case", "name": "t()", "nodeIdentifier": "S/t()",
            "result": "Skipped", "children": children,
        ]
        let suite: JSON = ["nodeType": "Test Suite", "name": "S", "children": [test]]
        let bundle: JSON = ["nodeType": "Unit test bundle", "name": "T", "children": [suite]]
        let plan: JSON = ["nodeType": "Test Plan", "name": "P", "children": [bundle]]
        let reader = ModernResultReader(
            client: CraftedClient(tests: ["devices": [["deviceId": "D"]], "testNodes": [plan]]),
            payloadStore: nil, faultCollector: FaultCollector()
        )
        let group = try XCTUnwrap(reader.read()?.runs.first?.testables.first?.groups.first)
        return try XCTUnwrap(group.allTestCases.first).iterations
    }

    func legacyIteration(skipNotice: String?) throws -> ParsedIteration {
        func value(_ type: String, _ text: String) -> JSON {
            ["_type": ["_name": type], "_value": text]
        }
        var stored: JSON = [
            "_type": ["_name": "ActionTestSummary"],
            "name": value("String", "t()"),
            "identifier": value("String", "S/t()"),
            "testStatus": value("String", "Skipped"),
            "duration": value("Double", "0"),
        ]
        stored["skipNoticeSummary"] = skipNotice.map {
            [
                "_type": ["_name": "ActionTestNoticeSummary"],
                "message": value("String", $0),
                "fileName": value("String", "F.swift"),
                "lineNumber": value("Int", "7"),
            ] as JSON
        }
        let summary = try XCTUnwrap(ActionTestSummary(stored as [String: AnyObject]))
        XCTAssertEqual(summary.skipNoticeSummary?.message, skipNotice)
        let bundle = URL(fileURLWithPath: "/nonexistent.xcresult")
        return LegacyResultReader(file: ResultFile(url: bundle, faultCollector: FaultCollector()))
            .iteration(from: summary, status: .skipped, duration: 0)
    }

    func row(_ title: String) -> ParsedActivity {
        ParsedActivity(
            title: title, isFailure: true, start: nil, attachments: [], subActivities: []
        )
    }

    func attempt(_ texts: [String], _ number: Int? = nil) -> ParsedIteration {
        SyntheticResult.iteration(number: number, status: .skipped, activities: texts.map(row))
    }

    func report(_ iterations: [ParsedIteration]) throws -> JUnitReport {
        let run = ParsedRun(
            destination: SyntheticResult.parsedRun.destination,
            logReference: nil,
            testables: [ParsedTestable(targetName: "T", groups: [ParsedGroup(
                name: "S", identifier: "S", duration: 0,
                children: [.testCase(SyntheticResult.testCase(name: "t()", iterations: iterations))]
            )])]
        )
        return Summary(
            parsedRuns: [run],
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        ).junit(includeRunDestinationInfo: false)
    }

    /// Reads the written XML with a strict parser, as a CI tool does.
    func assertSkipped(
        _ iterations: [ParsedIteration], _ message: String?, _ name: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let document = try XMLDocument(data: Data(report(iterations).xmlString.utf8))
        let elements = try document.nodes(forXPath: "//testcase/*")
        XCTAssertEqual(elements.map(\.name), ["skipped"], name, file: file, line: line)
        // By scalar: `\r\n` is one `Character`.
        XCTAssertEqual(
            (elements.first as? XMLElement)?.attribute(forName: "message")?.stringValue
                .map { Array($0.unicodeScalars) },
            message.map { Array($0.unicodeScalars) }, name, file: file, line: line
        )
        for path in ["/testsuites", "//testsuite"] {
            let counts = try document.nodes(forXPath: "\(path)/@*[name() != 'name']")
                .compactMap(\.stringValue)
            XCTAssertEqual(counts, ["1", "0", "1"], name, file: file, line: line)
        }
    }
}
