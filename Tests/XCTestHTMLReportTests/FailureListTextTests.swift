//
//  FailureListTextTests.swift
//
//  What the failure list quotes if a failure was recorded with an empty text, or
//  the test was skipped after it (#718). The documents are as `xcresulttool` of
//  Xcode 26.6 and 27.1 writes them for an `XCTIssue` that a test builds itself.
//

import XCResultKit
import XCTest
@testable import XCTestHTMLReportCore

final class FailureListTextTests: XCTestCase {
    /// The first attempt has a text, and the second one, which counts, has none.
    func testAnEmptyTextIsNoMessage() throws {
        for file in ["F.swift", "Made", "<compiler-generated>"] {
            try assertList(
                [[Failure("real")], [Failure("", file)]],
                quotes: "F.swift:7: real", legacy: "Assertion Failure at F.swift:7:real"
            )
        }
        for type in ["Assertion Failure", "System", "Uncaught Exception"] {
            try assertList(
                [[Failure("real")], [Failure("", nil, type)]],
                quotes: "F.swift:7: real", legacy: "Assertion Failure at F.swift:7:real"
            )
        }
    }

    /// The next failure of the same attempt comes before another attempt.
    func testTheAttemptThatCountsComesFirst() throws {
        try assertList(
            [[Failure("real")], [Failure(""), Failure("second")]],
            quotes: "F.swift:7: second", legacy: "Assertion Failure at F.swift:7:second"
        )
    }

    /// Where it was says more than nothing.
    func testWithoutAnyMessageThePlaceIsQuoted() throws {
        try assertList(
            [[Failure("")], [Failure("")]],
            quotes: "F.swift:7:", legacy: "Assertion Failure at F.swift:7:"
        )
        try assertList([[Failure("", nil)]], quotes: "", legacy: "Assertion Failure:")
    }

    func testASkipReasonIsNeverQuoted() throws {
        for reason in ["Test skipped - why", "Test cancelled: why", "Test skipped"] {
            try assertList(
                [[Failure("real")], [Failure(""), .skip(reason)]],
                quotes: "F.swift:7: real", legacy: "Assertion Failure at F.swift:7:real"
            )
            try assertList(
                [[Failure(""), .skip(reason)]],
                quotes: "F.swift:7:", legacy: "Assertion Failure at F.swift:7:"
            )
            try assertList(
                [[.skip(reason), Failure("real")]],
                quotes: "F.swift:7: real", legacy: "Assertion Failure at F.swift:7:real"
            )
        }
    }

    /// If in doubt it is a message.
    func testATextThatLooksLikeAPlaceOrASkipIsAMessage() throws {
        for text in [
            "Timed out at 10:30:", "localhost:8080:", "System Error:", "Assertion Failure:",
            "Test skipped - by hand",
        ] {
            try assertList(
                [[Failure("real")], [Failure(text, nil)]],
                quotes: text, legacy: "Assertion Failure: \(text)"
            )
            try assertList(
                [[Failure("real")], [Failure(text)]],
                quotes: "F.swift:7: \(text)", legacy: "Assertion Failure at F.swift:7:\(text)"
            )
        }
    }

    /// A crash has no row in the activities, and need not have a location.
    func testACrashAfterAnEmptyTextIsAMessage() throws {
        let crash = Failure("Crash: App at main()", nil, "Crash", hasRow: false)
        try assertList(
            [[Failure("real")], [Failure(""), crash]],
            quotes: "Crash: App at main()", legacy: "Crash: Crash: App at main()"
        )
    }

    /// Nothing else changes: JUnit still has a row for each.
    func testTheRowsStay() throws {
        for tool in Tool.allCases {
            let rows = try modern([[Failure(""), .skip("Test skipped - why")]], tool)
                .iterations.flatMap(\.activities)
            XCTAssertEqual(rows.map(\.title), ["", "F.swift:7: ", "Test skipped - why"])
            XCTAssertTrue(rows.allSatisfy(\.isFailure))
        }
    }
}

// MARK: - The written report

private extension FailureListTextTests {
    typealias JSON = [String: Any]

    enum Tool: CaseIterable {
        case xcode26, xcode27
    }

    /// A failure as a test records it, or the reason of a skip.
    struct Failure {
        let text: String
        let file: String?
        let type: String
        var hasRow = true
        var isSkip = false

        init(
            _ text: String, _ file: String? = "F.swift", _ type: String = "Assertion Failure",
            hasRow: Bool = true
        ) {
            self.text = text
            self.file = file
            self.type = type
            self.hasRow = hasRow
        }

        static func skip(_ reason: String) -> Self {
            var skip = Self(reason, nil, hasRow: false)
            skip.isSkip = true
            return skip
        }
    }

    /// `attempts` are those of a run with `-retry-tests-on-failure`, all failed.
    func assertList(
        _ attempts: [[Failure]], quotes modern: String, legacy: String,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        var tests = try Tool.allCases.map { try ("\($0)", self.modern(attempts, $0), modern) }
        try tests.append(("legacy", self.legacy(attempts), legacy))
        for (name, test, quoted) in tests {
            let summary = Summary(
                parsedRuns: [ParsedRun(
                    destination: SyntheticResult.parsedRun.destination,
                    logReference: nil,
                    testables: [ParsedTestable(targetName: "T", groups: [ParsedGroup(
                        name: "S", identifier: "S", duration: 0, children: [.testCase(test)]
                    )])]
                )],
                payloads: SyntheticResult.payloads,
                renderingMode: .linking,
                downsizeImagesEnabled: false,
                downsizeScaleFactor: 0.5,
                bundleNames: ["Synthetic"]
            )
            XCTAssertEqual(
                summary.runs.flatMap(\.failureRows).map {
                    $0.message.trimmingCharacters(in: .whitespaces)
                },
                [quoted], name, file: file, line: line
            )
        }
    }
}

// MARK: - Modern encoding

private extension FailureListTextTests {
    struct CraftedClient: XCResultToolInvoking {
        let tests: JSON
        /// Schema 0.2.0, which Xcode 26.6 does not have.
        let newer: JSON?
        let activities: JSON
        let bundleDescription = "Crafted.xcresult"

        func run(_ arguments: [String]) throws -> Data {
            if arguments.contains("summary") {
                return Data(#"{"totalTestCount": 1}"#.utf8)
            }
            return try JSONSerialization.data(
                withJSONObject: arguments.contains("activities") ? activities : tests
            )
        }

        func run(_ arguments: [String], schemaVersion _: String) throws -> Data {
            guard let newer else {
                throw XCResultToolError.executionFailed(
                    arguments: arguments, status: 1,
                    stderr: "Error: Unknown schema version provided"
                )
            }
            return try JSONSerialization.data(withJSONObject: newer)
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: run(arguments))
        }
    }

    func modern(_ attempts: [[Failure]], _ tool: Tool) throws -> ParsedTestCase {
        func message(_ failure: Failure, skipType: String) -> JSON? {
            // A failure without either has no message, only its row.
            guard failure.file != nil || !failure.text.isEmpty else {
                return nil
            }
            var node: JSON = [
                "nodeType": failure.isSkip ? skipType : "Failure Message", "name": failure.text,
            ]
            if let file = failure.file {
                switch tool {
                case .xcode26:
                    node["name"] = "\(file):7: \(failure.text)"
                case .xcode27:
                    node["sourceLocation"] = ["filePath": "/x/\(file)", "lineNumber": 7] as JSON
                }
            }
            return node
        }
        func document(skipType: String) -> JSON {
            func node(_ type: String, _ name: String, _ children: [JSON]) -> JSON {
                ["nodeType": type, "name": name, "children": children, "result": "Failed"]
            }
            let repetitions = attempts.enumerated().map { index, failures in
                node(
                    "Repetition", index == 0 ? "First Run" : "Retry \(index)",
                    failures.compactMap { message($0, skipType: skipType) }
                ).merging(["nodeIdentifier": String(index + 1)]) { $1 }
            }
            let test = node("Test Case", "t()", repetitions)
                .merging(["nodeIdentifier": "S/t()"]) { $1 }
            let bundle = node("Unit test bundle", "T", [node("Test Suite", "S", [test])])
            return [
                "devices": [["deviceId": "D", "deviceName": "Mac"]],
                "testNodes": [node("Test Plan", "P", [bundle])],
            ]
        }
        let runs = attempts.map { failures -> JSON in
            ["activities": failures.filter(\.hasRow).map { failure -> JSON in
                ["title": failure.text, "startTime": 1, "isAssociatedWithFailure": true]
            }]
        }
        let reader = ModernResultReader(
            client: CraftedClient(
                tests: document(skipType: "Failure Message"),
                newer: tool == .xcode26 ? nil : document(skipType: "Skip Message"),
                activities: ["testRuns": runs]
            ),
            payloadStore: nil, faultCollector: FaultCollector()
        )
        let group = try XCTUnwrap(reader.read()?.runs.first?.testables.first?.groups.first)
        return try XCTUnwrap(group.allTestCases.first)
    }
}

// MARK: - Legacy encoding

private extension FailureListTextTests {
    func legacy(_ attempts: [[Failure]]) throws -> ParsedTestCase {
        func object(_ type: String, _ fields: JSON) -> JSON {
            fields.merging(["_type": ["_name": type]]) { field, _ in field }
        }
        func value(_ type: String, _ text: String) -> JSON {
            object(type, ["_value": text])
        }
        let reader = LegacyResultReader(file: ResultFile(
            url: URL(fileURLWithPath: "/nonexistent.xcresult"), faultCollector: FaultCollector()
        ))
        let iterations = try attempts.enumerated().map { index, failures -> ParsedIteration in
            let summaries = failures.filter { !$0.isSkip }.map { failure in
                object("ActionTestFailureSummary", [
                    "uuid": value("String", UUID().uuidString),
                    "message": value("String", failure.text),
                    "fileName": value("String", failure.file.map { "/x/\($0)" } ?? ""),
                    "lineNumber": value("Int", "7"),
                    "issueType": value("String", failure.type),
                ])
            }
            var stored: JSON = [
                "name": value("String", "t()"),
                "identifier": value("String", "S/t()"),
                "testStatus": value("String", "Failure"),
                "duration": value("Double", "0"),
                "failureSummaries": object("Array", ["_values": summaries]),
                "repetitionPolicySummary": object("ActionTestRepetitionPolicySummary", [
                    "iteration": value("Int", String(index + 1)),
                    "totalIterations": value("Int", String(attempts.count)),
                    "repetitionMode": value("String", "RunRetryOnFailure"),
                ]),
            ]
            stored["skipNoticeSummary"] = failures.first(where: \.isSkip).map {
                object("ActionTestNoticeSummary", [
                    "message": value("String", $0.text),
                    "fileName": value("String", "F.swift"),
                    "lineNumber": value("Int", "7"),
                ])
            }
            let summary = try XCTUnwrap(
                ActionTestSummary(object("ActionTestSummary", stored) as [String: AnyObject])
            )
            XCTAssertEqual(summary.failureSummaries.count, summaries.count, "crafted wrong")
            return reader.iteration(from: summary, status: .failed, duration: 0)
        }
        return SyntheticResult.testCase(name: "t()", iterations: iterations)
    }
}
