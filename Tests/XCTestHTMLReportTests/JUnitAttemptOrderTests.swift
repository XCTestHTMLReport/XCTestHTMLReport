//
//  JUnitAttemptOrderTests.swift
//
//  Which attempts decide a repeated test's JUnit outcome when the list a
//  reader produces is not simply first to last (#571). The input is written as
//  each bundle format writes it, with the order and numbers taken from real
//  Xcode 27.1 bundles, and goes through the reader itself.
//

import SwiftSoup
import XCResultKit
import XCTest
@testable import XCTestHTMLReportCore

final class JUnitAttemptOrderTests: XCTestCase {
    // MARK: - Modern reader

    /// `-retry-tests-on-failure` and friends: numbered from 1, in run order.
    func testModernRepetitionsOfOneRunKeepTheLastAttemptRule() throws {
        try assertModern([(1, "Failed"), (2, "Passed")], failures: [])
        try assertModern([(1, "Passed"), (2, "Failed")], failures: ["attempt 2"])
        try assertModern([(1, "Failed"), (2, "Failed")], failures: ["attempt 2"])
    }

    /// Two runs merged into one bundle. Xcode numbers both 0 and lists them in
    /// an order that says nothing about which ran first.
    func testModernMergedRunsCountAFailureInEitherRun() throws {
        try assertModern([(0, "Passed"), (0, "Failed")], failures: ["attempt 2"])
        try assertModern([(0, "Failed"), (0, "Passed")], failures: ["attempt 1"])
        try assertModern([(0, "Failed"), (0, "Skipped")], failures: ["attempt 1"])
        try assertModern([(0, "Failed"), (0, "Failed")], failures: ["attempt 1", "attempt 2"])
        try assertModern([(0, "Passed"), (0, "Passed")], failures: [])
    }

    /// Every run ended in a pass, because a retry rescued the test wherever it
    /// failed: as many runs reached the next attempt as failed this one.
    func testModernMergedRunsRescuedByARetryDoNotCount() throws {
        // Two rescued runs.
        try assertModern([(1, "Failed"), (1, "Failed"), (2, "Passed"), (2, "Passed")], failures: [])
        // One rescued run and one that passed. Xcode calls this failed or
        // passed depending on which bundle is merged first.
        try assertModern(
            [(1, "Failed"), (0, "Passed"), (2, "Passed")],
            failures: [],
            xcode: "Passed"
        )
        try assertModern(
            [(0, "Passed"), (1, "Failed"), (2, "Passed")],
            failures: [],
            xcode: "Failed"
        )
    }

    /// Two runs with `-retry-tests-on-failure`. Fewer runs reached the next
    /// attempt than made this one, but Xcode names the later attempts "Retry",
    /// and it only retries what failed.
    func testModernMergedRunsUseTheRetryName() throws {
        // One run was rescued and the other passed first time.
        try assertModern(
            [(1, "Failed"), (1, "Passed"), (2, "Passed")], failures: [], retryName: "Retry"
        )
        // Rescued by the first retry in one run and the second in the other.
        try assertModern(
            [(1, "Failed"), (1, "Failed"), (2, "Passed"), (2, "Failed"), (3, "Passed")],
            failures: [], retryName: "Retry"
        )
        // Both runs failed and only one was retried. Nothing says which, so
        // both failures are written.
        try assertModern(
            [(1, "Failed"), (1, "Failed"), (2, "Passed")],
            failures: ["attempt 1", "attempt 2"], retryName: "Retry"
        )
    }

    /// Under any other name the numbers are all there is, and they do not say
    /// which run stopped after its first attempt: the failure is not hidden.
    func testModernMergedRunsWithoutTheRetryNameCountAFailureThatMayStand() throws {
        for name in ["Repetition", "Another go"] {
            try assertModern(
                [(1, "Failed"), (1, "Passed"), (2, "Passed")], failures: ["attempt 1"],
                retryName: name
            )
            try assertModern(
                [(1, "Failed"), (1, "Failed"), (2, "Passed"), (2, "Passed")], failures: [],
                retryName: name
            )
        }
    }

    /// One of the runs ended in a failure, whatever the others did.
    func testModernMergedRunsCountAFailureNoRetryRescued() throws {
        // A run that failed outright, which Xcode calls passed.
        try assertModern([(1, "Passed"), (0, "Failed")], failures: ["attempt 2"], xcode: "Passed")
        try assertModern(
            [(1, "Failed"), (0, "Failed"), (2, "Passed")], failures: ["attempt 2"],
            xcode: "Passed"
        )
        // Failed in the last attempt of a run.
        try assertModern([(1, "Passed"), (1, "Passed"), (2, "Failed")], failures: ["attempt 3"])
        try assertModern(
            [(1, "Failed"), (1, "Failed"), (2, "Failed"), (2, "Failed")],
            failures: ["attempt 3", "attempt 4"]
        )
    }

    // MARK: - Legacy reader

    /// The entries of all arguments are mixed together in the bundle.
    func testLegacyArgumentThatAlwaysFailsCountsWhereverItIsListed() throws {
        try assertLegacy([
            Entry("1", 1, false), Entry("1", 2, false), Entry("1", 3, false),
            Entry("3", 1), Entry("3", 2), Entry("3", 3),
            Entry("2", 1), Entry("2", 2), Entry("2", 3),
        ], failures: ["argument 1, attempt 3"])
        try assertLegacy([
            Entry("3", 1, false), Entry("1", 1), Entry("1", 2), Entry("1", 3),
            Entry("3", 2, false), Entry("2", 1), Entry("3", 3, false), Entry("2", 2),
            Entry("2", 3),
        ], failures: ["argument 3, attempt 3"])
    }

    func testLegacyArgumentRescuedByARetryDoesNotCount() throws {
        try assertLegacy([
            Entry("1", 1, false), Entry("2", 1), Entry("1", 2), Entry("3", 1),
            Entry("2", 2), Entry("3", 2),
        ], failures: [])
        // One argument is rescued and another is not.
        try assertLegacy([
            Entry("1", 1, false), Entry("2", 1), Entry("1", 2), Entry("2", 2, false),
        ], failures: ["argument 2, attempt 2"])
    }

    func testLegacyEveryArgumentThatEndsFailedIsWritten() throws {
        try assertLegacy([
            Entry("1", 1, false), Entry("2", 1, false), Entry("1", 2, false),
            Entry("2", 2, false),
        ], failures: ["argument 1, attempt 2", "argument 2, attempt 2"])
    }

    /// The same entries without arguments: one list, last attempt decides.
    func testLegacyRepetitionsWithoutArgumentsKeepTheLastAttemptRule() throws {
        try assertLegacy([Entry(nil, 1, false), Entry(nil, 2)], failures: [])
        try assertLegacy(
            [Entry(nil, 1), Entry(nil, 2, false)], failures: ["argument -, attempt 2"]
        )
    }
}

// MARK: - The written report

private extension JUnitAttemptOrderTests {
    /// Reads the XML as a CI tool does: the counts, and the elements that must
    /// come from the attempts that decided.
    func assertReport(
        of groups: [ParsedGroup], failures: [String], file: StaticString, line: UInt
    ) throws {
        let run = ParsedRun(
            destination: SyntheticResult.parsedRun.destination,
            logReference: nil,
            testables: [ParsedTestable(targetName: "T", groups: groups)]
        )
        let xml = Summary(
            parsedRuns: [run],
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        ).junit(includeRunDestinationInfo: false).xmlString
        let document = try SwiftSoup.parse(xml, "", Parser.xmlParser())
        let messages = try document.select("testcase > failure").array().map {
            // Only the location in front of the message differs by reader.
            try XCTUnwrap($0.attr("message").components(separatedBy: ":").last)
        }
        XCTAssertEqual(messages, failures, file: file, line: line)
        let count = failures.isEmpty ? "0" : "1"
        for element in ["testsuites", "testsuite"] {
            XCTAssertEqual(
                try document.select(element).attr("failures"), count, element,
                file: file, line: line
            )
        }
    }
}

// MARK: - Modern encoding

private extension JUnitAttemptOrderTests {
    struct CraftedClient: XCResultToolInvoking {
        let tests: Any
        let activities: Any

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

    /// `repetitions` in the order the bundle lists them; a failure's message
    /// names the position it was listed at. `result` is what Xcode says about
    /// the test as a whole, `retryName` what it calls every attempt after a
    /// run's first.
    func assertModern(
        _ repetitions: [(number: Int, result: String)],
        failures: [String],
        xcode result: String? = nil,
        retryName: String = "Repetition",
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        func node(
            _ type: String, _ name: String, _ children: [[String: Any]]
        ) -> [String: Any] {
            ["nodeType": type, "name": name, "children": children]
        }
        let attempts = repetitions.enumerated().map { index, repetition -> [String: Any] in
            var attempt = node(
                "Repetition", repetition.number > 1 ? "\(retryName) 1" : "First Run",
                repetition.result == "Failed"
                    ? [node("Failure Message", "attempt \(index + 1)", [])] : []
            )
            attempt["nodeIdentifier"] = String(repetition.number)
            attempt["result"] = repetition.result
            return attempt
        }
        var test = node("Test Case", "t()", attempts)
        test["nodeIdentifier"] = "S/t()"
        test["result"] = result
        let bundle = node("Unit test bundle", "T", [node("Test Suite", "S", [test])])
        let reader = ModernResultReader(
            client: CraftedClient(
                tests: [
                    "devices": [["deviceId": "D", "deviceName": "Mac"]],
                    "testNodes": [node("Test Plan", "P", [bundle])],
                ] as [String: Any],
                activities: [
                    "testRuns": repetitions.map { _ in ["activities": [Any]()] },
                ]
            ),
            payloadStore: nil,
            faultCollector: FaultCollector()
        )
        let groups = try XCTUnwrap(reader.read()).runs.flatMap(\.testables).flatMap(\.groups)
        try assertReport(of: groups, failures: failures, file: file, line: line)
    }
}

// MARK: - Legacy encoding

private extension JUnitAttemptOrderTests {
    /// One execution, as the legacy format lists it: a test entry of its own.
    struct Entry {
        let argument: String?
        let iteration: Int
        let passed: Bool

        init(_ argument: String?, _ iteration: Int, _ passed: Bool = true) {
            self.argument = argument
            self.iteration = iteration
            self.passed = passed
        }
    }

    func assertLegacy(
        _ entries: [Entry],
        failures: [String],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let summaries = try entries.map {
            try XCTUnwrap(ActionTestSummary(summaryObject($0) as [String: AnyObject]))
        }
        let metadata = entries.enumerated().map { index, entry -> [String: Any] in
            let reference = object("Reference", ["id": value("String", String(index))])
            return object(
                "ActionTestMetadata", common(entry).merging(["summaryRef": reference]) { $1 }
            )
        }
        let suite = try XCTUnwrap(ActionTestSummaryGroup(object("ActionTestSummaryGroup", [
            "identifier": value("String", "S"),
            "name": value("String", "S"),
            "subtests": array(metadata),
        ]) as [String: AnyObject]))
        XCTAssertEqual(suite.subtests.count, entries.count, "crafted wrong")

        let reader = LegacyResultReader(file: ResultFile(
            url: URL(fileURLWithPath: "/nonexistent.xcresult"), faultCollector: FaultCollector()
        ))
        let group = reader.parseGroup(suite) { entry in
            let summary = summaries[Int(entry.summaryRef?.id ?? "") ?? 0]
            return reader.iteration(
                from: summary, status: LegacyResultReader.status(entry.testStatus), duration: 1
            )
        }
        try assertReport(of: [group], failures: failures, file: file, line: line)
    }

    func summaryObject(_ entry: Entry) -> [String: Any] {
        let message = "argument \(entry.argument ?? "-"), attempt \(entry.iteration)"
        let failure = object("ActionTestFailureSummary", [
            "message": value("String", message),
            "uuid": value("String", message),
            "issueType": value("String", "Assertion Failure"),
        ])
        let policy = object("ActionTestRepetitionPolicySummary", [
            "iteration": value("Int", String(entry.iteration)),
            "totalIterations": value("Int", "3"),
        ])
        return object("ActionTestSummary", common(entry).merging([
            "failureSummaries": array(entry.passed ? [] : [failure]),
            "repetitionPolicySummary": policy,
        ]) { $1 })
    }

    /// What an entry and the summary it points to both state.
    func common(_ entry: Entry) -> [String: Any] {
        let query = entry.argument.map { "?args=\($0)" } ?? ""
        return [
            "identifier": value("String", "S/t(_:)"),
            "identifierURL": value("String", "test://com.apple.xcode/P/T/S/t(_:)" + query),
            "name": value("String", "t(_:)"),
            "testStatus": value("String", entry.passed ? "Success" : "Failure"),
        ]
    }

    func object(_ type: String, _ fields: [String: Any]) -> [String: Any] {
        fields.merging(["_type": ["_name": type]]) { field, _ in field }
    }

    func value(_ type: String, _ value: String) -> [String: Any] {
        object(type, ["_value": value])
    }

    func array(_ values: [[String: Any]]) -> [String: Any] {
        object("Array", ["_values": values])
    }
}
