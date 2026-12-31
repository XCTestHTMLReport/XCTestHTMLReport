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

    /// One run with `-retry-tests-on-failure`: a later pass makes up for a
    /// failure, and nothing else does.
    func testModernRetryRun() throws {
        try assertModern([.retry(1, "Failed"), .retry(2, "Passed")], failures: [])
        try assertModern(
            [.retry(1, "Failed"), .retry(2, "Failed"), .retry(3, "Passed")], failures: []
        )
        try assertModern(
            [.retry(1, "Failed"), .retry(2, "Failed")], failures: ["attempt 2"]
        )
        // Xcode calls both of these failed.
        try assertModern(
            [.retry(1, "Failed"), .retry(2, "Skipped")], failures: ["attempt 1"]
        )
        try assertModern(
            [.retry(1, "Failed"), .retry(2, "Expected Failure")], failures: ["attempt 1"]
        )
        // Swift Testing retried a known issue too, before Xcode 27.3.
        try assertModern(
            [.retry(1, "Expected Failure"), .retry(2, "Failed"), .retry(3, "Failed")],
            failures: ["attempt 3"]
        )
        try assertModern(
            [.retry(1, "Expected Failure"), .retry(2, "Passed")], failures: []
        )
    }

    /// One run with `-test-iterations` or `-run-tests-until-failure`: every
    /// failure stands (#592).
    func testModernFixedRun() throws {
        try assertModern([.fixed(1, "Passed"), .fixed(2, "Failed")], failures: ["attempt 2"])
        try assertModern([.fixed(1, "Failed"), .fixed(2, "Passed")], failures: ["attempt 1"])
        try assertModern(
            [.fixed(1, "Passed"), .fixed(2, "Failed"), .fixed(3, "Passed")],
            failures: ["attempt 2"]
        )
        try assertModern(
            [.fixed(1, "Failed"), .fixed(2, "Failed")], failures: ["attempt 1", "attempt 2"]
        )
        try assertModern([.fixed(1, "Passed"), .fixed(2, "Skipped")], failures: [])
    }

    /// Two runs merged into one bundle. Xcode numbers both 0 and lists them in
    /// an order that says nothing about which ran first.
    func testModernMergedRunsCountAFailureInEitherRun() throws {
        try assertModern([.plain("Passed"), .plain("Failed")], failures: ["attempt 2"])
        try assertModern([.plain("Failed"), .plain("Passed")], failures: ["attempt 1"])
        try assertModern([.plain("Failed"), .plain("Skipped")], failures: ["attempt 1"])
        try assertModern(
            [.plain("Failed"), .plain("Failed")], failures: ["attempt 1", "attempt 2"]
        )
        try assertModern([.plain("Passed"), .plain("Passed")], failures: [])
    }

    /// Every run ended in a pass, because a retry rescued the test wherever it
    /// failed.
    func testModernMergedRunsRescuedByARetryDoNotCount() throws {
        // Two rescued runs.
        try assertModern([
            .retry(1, "Failed"), .retry(1, "Failed"), .retry(2, "Passed"), .retry(2, "Passed"),
        ], failures: [])
        // One rescued run and one that passed. Xcode calls this failed or
        // passed depending on which bundle is merged first.
        for result in ["Passed", "Failed"] {
            try assertModern(
                [.retry(1, "Failed"), .plain("Passed"), .retry(2, "Passed")],
                failures: [], xcode: result
            )
        }
        // One run was rescued and the other passed first time.
        try assertModern(
            [.retry(1, "Failed"), .retry(1, "Passed"), .retry(2, "Passed")], failures: []
        )
        // One run was rescued and the other skipped the test.
        try assertModern(
            [.retry(1, "Failed"), .retry(1, "Skipped"), .retry(2, "Passed")], failures: []
        )
        // Rescued by the first retry in one run and the second in the other.
        try assertModern([
            .retry(1, "Failed"), .retry(1, "Failed"), .retry(2, "Passed"),
            .retry(2, "Failed"), .retry(3, "Passed"),
        ], failures: [])
    }

    /// Both runs failed and only one was rescued. Nothing says which, so both
    /// failures are written.
    func testModernMergedRetryRunsCountAFailureThatMayStand() throws {
        try assertModern(
            [.retry(1, "Failed"), .retry(1, "Failed"), .retry(2, "Passed")],
            failures: ["attempt 1", "attempt 2"]
        )
        try assertModern([
            .retry(1, "Failed"), .retry(1, "Failed"), .retry(2, "Passed"), .retry(2, "Skipped"),
        ], failures: ["attempt 1", "attempt 2"])
    }

    /// Two pairs of runs give this list: one run rescued and one with a known
    /// issue every time, or one that failed and then had a known issue, which
    /// Xcode calls failed, and one that passed after a known issue. The failure
    /// is not hidden.
    func testModernMergedRetryRunsWithARepeatedKnownIssueCountTheFailure() throws {
        try assertModern([
            .retry(1, "Failed"), .retry(1, "Expected Failure"), .retry(2, "Passed"),
            .retry(2, "Expected Failure"), .retry(3, "Expected Failure"),
        ], failures: ["attempt 1"], xcode: "Passed")
    }

    /// The same with a skip after the known issue: one run rescued and one that
    /// never failed, or one that failed and was then skipped, which Xcode calls
    /// failed, and one that passed after a known issue.
    func testModernMergedRetryRunsWithAKnownIssueThenASkipCountTheFailure() throws {
        try assertModern([
            .retry(1, "Failed"), .retry(1, "Expected Failure"), .retry(2, "Passed"),
            .retry(2, "Skipped"),
        ], failures: ["attempt 1"], xcode: "Passed")
    }

    /// A retry run merged with a fixed one: each is judged by its own rule.
    func testModernMergedRunsOfDifferentKinds() throws {
        // The retry run passed first time, the fixed one failed and passed.
        try assertModern(
            [.retry(1, "Passed"), .fixed(1, "Failed"), .fixed(2, "Passed")],
            failures: ["attempt 2"], xcode: "Passed"
        )
        // The retry run was rescued, the fixed one passed throughout.
        try assertModern([
            .retry(1, "Failed"), .fixed(1, "Passed"), .fixed(2, "Passed"), .retry(2, "Passed"),
        ], failures: [])
        // A pass in the fixed run rescues nothing in the retry run.
        try assertModern([
            .retry(1, "Failed"), .fixed(1, "Passed"), .fixed(2, "Passed"), .retry(2, "Failed"),
        ], failures: ["attempt 4"])
    }

    /// Under any other name nothing says a retry was made, and the failure is
    /// not hidden.
    func testModernAttemptsWithAnUnknownNameCountEveryFailure() throws {
        try assertModern(
            [Attempt(1, "Failed", "Another go"), Attempt(2, "Passed", "Another go")],
            failures: ["attempt 1"]
        )
        // Only one of the two names is unknown.
        try assertModern(
            [Attempt(1, "Failed", "Another go"), .retry(2, "Failed"), .retry(3, "Failed")],
            failures: ["attempt 1", "attempt 3"]
        )
    }

    /// One of the runs ended in a failure, whatever the others did.
    func testModernMergedRunsCountAFailureNoRetryRescued() throws {
        // A run that failed outright, which Xcode calls passed.
        try assertModern(
            [.fixed(1, "Passed"), .plain("Failed")], failures: ["attempt 2"], xcode: "Passed"
        )
        try assertModern(
            [.retry(1, "Failed"), .plain("Failed"), .retry(2, "Passed")],
            failures: ["attempt 2"], xcode: "Passed"
        )
        // Failed in the last attempt of a run.
        try assertModern(
            [.fixed(1, "Passed"), .fixed(1, "Passed"), .fixed(2, "Failed")],
            failures: ["attempt 3"]
        )
        try assertModern([
            .retry(1, "Failed"), .retry(1, "Failed"), .retry(2, "Failed"), .retry(2, "Failed"),
        ], failures: ["attempt 3", "attempt 4"])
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

    /// The same entries without arguments: the mode decides (#592).
    func testLegacyRepetitionsWithoutArguments() throws {
        let rescued = [Entry(nil, 1, false), Entry(nil, 2)]
        try assertLegacy(rescued, failures: [])
        for mode in ["FixedIterations", "RunUntilFailure", nil] {
            try assertLegacy(rescued, mode: mode, failures: ["argument -, attempt 1"])
        }
        try assertLegacy(
            [Entry(nil, 1), Entry(nil, 2, false), Entry(nil, 3)], mode: "FixedIterations",
            failures: ["argument -, attempt 2"]
        )
    }

    /// No argument is retried, so a later pass of the same one does not help.
    func testLegacyArgumentsOfAFixedRunCountEveryFailure() throws {
        try assertLegacy([
            Entry("1", 1, false), Entry("2", 1), Entry("1", 2), Entry("2", 2),
        ], mode: "FixedIterations", failures: ["argument 1, attempt 1"])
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
        let summary = Summary(
            parsedRuns: [run],
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        )
        let xml = summary.junit(includeRunDestinationInfo: false).xmlString
        let document = try SwiftSoup.parse(xml, "", Parser.xmlParser())
        let messages = try document.select("testcase > failure").array().map {
            // Only the location in front of the message differs by reader.
            try XCTUnwrap($0.attr("message").components(separatedBy: ":").last)
        }
        XCTAssertEqual(messages, failures, file: file, line: line)
        // The failure list has room for one, and quotes the first of these (#718).
        XCTAssertEqual(
            summary.runs.flatMap(\.failureRows).map {
                $0.message.components(separatedBy: ":").last
            },
            failures.prefix(1).map { $0 },
            "the failure list",
            file: file,
            line: line
        )
        XCTAssertEqual(
            summary.runs.map(\.numberOfFailedTests),
            [failures.isEmpty ? 0 : 1],
            "the HTML count",
            file: file,
            line: line
        )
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

    /// One `Repetition` node, named and numbered as Xcode 27.1 does it.
    struct Attempt {
        let number: Int
        let result: String
        let name: String

        init(_ number: Int, _ result: String, _ name: String) {
            self.number = number
            self.result = result
            self.name = name
        }

        /// From a run with `-retry-tests-on-failure`.
        static func retry(_ number: Int, _ result: String) -> Self {
            Self(number, result, number == 1 ? "First Run" : "Retry \(number - 1)")
        }

        /// From a run with `-test-iterations` or `-run-tests-until-failure`.
        static func fixed(_ number: Int, _ result: String) -> Self {
            Self(number, result, "Repetition \(number)")
        }

        /// From an unrepeated run, in a merged bundle.
        static func plain(_ result: String) -> Self {
            Self(0, result, "Repetition 1")
        }
    }

    /// `repetitions` in the order the bundle lists them; a failure's message
    /// names the position it was listed at. `result` is what Xcode says about
    /// the test as a whole.
    func assertModern(
        _ repetitions: [Attempt],
        failures: [String],
        xcode result: String? = nil,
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
                "Repetition", repetition.name,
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
        /// What its URL ends in.
        var query: String

        init(_ argument: String?, _ iteration: Int, _ passed: Bool = true) {
            self.argument = argument
            self.iteration = iteration
            self.passed = passed
            query = argument.map { "?args=\($0)" } ?? ""
        }
    }

    /// `mode` is what the format calls the option the run used.
    func assertLegacy(
        _ entries: [Entry],
        mode: String? = "RunRetryOnFailure",
        failures: [String],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        for attemptInURL in AttemptInURL.allCases {
            let entries = entries.enumerated().map { position, entry -> Entry in
                var entry = entry
                entry.query = attemptInURL.adding(entry.iteration, to: entry.query, at: position)
                return entry
            }
            try assertLegacy(entries, mode, failures: failures, file: file, line: line)
        }
    }

    func assertLegacy(
        _ entries: [Entry], _ mode: String?, failures: [String], file: StaticString, line: UInt
    ) throws {
        let summaries = try entries.map {
            try XCTUnwrap(ActionTestSummary(summaryObject($0, mode: mode) as [String: AnyObject]))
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
        let group = reader.parseGroup(suite) { entry, _ in
            let summary = summaries[Int(entry.summaryRef?.id ?? "") ?? 0]
            return reader.iteration(
                from: summary, status: LegacyResultReader.status(entry.testStatus), duration: 1
            )
        }
        try assertReport(of: [group], failures: failures, file: file, line: line)
    }

    func summaryObject(_ entry: Entry, mode: String?) -> [String: Any] {
        let message = "argument \(entry.argument ?? "-"), attempt \(entry.iteration)"
        let failure = object("ActionTestFailureSummary", [
            "message": value("String", message),
            "fileName": value("String", "/x/F.swift"),
            "lineNumber": value("Int", "1"),
            "uuid": value("String", message),
            "issueType": value("String", "Assertion Failure"),
        ])
        var fields = [
            "iteration": value("Int", String(entry.iteration)),
            "totalIterations": value("Int", "3"),
        ]
        fields["repetitionMode"] = mode.map { value("String", $0) }
        let policy = object("ActionTestRepetitionPolicySummary", fields)
        return object("ActionTestSummary", common(entry).merging([
            "failureSummaries": array(entry.passed ? [] : [failure]),
            "repetitionPolicySummary": policy,
        ]) { $1 })
    }

    /// What an entry and the summary it points to both state.
    func common(_ entry: Entry) -> [String: Any] {
        [
            "identifier": value("String", "S/t(_:)"),
            "identifierURL": value("String", "test://com.apple.xcode/P/T/S/t(_:)" + entry.query),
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
