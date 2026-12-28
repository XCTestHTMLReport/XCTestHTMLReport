//
//  UnreadableAttemptTests.swift
//
//  What the legacy reader does with a test attempt whose stored summary cannot
//  be read (#594): it says so, and works out which attempt it was from the
//  test's other attempts, where they settle it.
//

import XCResultKit
import XCTest
@testable import XCTestHTMLReportCore

final class UnreadableAttemptTests: XCTestCase {
    // MARK: - A real bundle

    func testUnreadableFailedAttemptIsReportedAndStillRescued() throws {
        let bundle = try retryBundle(withoutSummariesOf: [0])

        let summary = summary(of: bundle)
        XCTAssertEqual(summary.faults, [Fault(
            kind: .missingActivities, detail: "RetryTests/testRetryOnFailure()"
        )])

        let retried = try retriedTest(in: bundle)
        XCTAssertEqual(retried.iterations.map(\.iterationNumber), [1, 2])
        XCTAssertEqual(retried.iterations.map(\.status), [.failed, .passed])
        XCTAssertEqual(retried.standingFailures, [], "the retry passed")
    }

    /// With no attempt left to read, nothing says the test was retried.
    func testFailureCountsWhenNoAttemptCanBeRead() throws {
        let bundle = try retryBundle(withoutSummariesOf: [0, 1])

        XCTAssertEqual(summary(of: bundle).faults.map(\.kind), [
            .missingActivities, .missingActivities,
        ])
        XCTAssertEqual(try retriedTest(in: bundle).status, .failure)
    }

    func testUnreadableAttemptExitsThree() throws {
        let bundle = try retryBundle(withoutSummariesOf: [0])

        let (status, _, stderr) = try xchtmlreportCmd(
            args: ["--result-reader", "legacy", bundle.path]
        )
        XCTAssertEqual(status, 3)
        try XCTAssertContains(
            XCTUnwrap(stderr), "missingActivities: RetryTests/testRetryOnFailure()"
        )
    }

    // MARK: - Which attempt it was

    func testTheGapInTheNumbersIsTheUnreadableAttempt() throws {
        let first = try attempts([.unread(.failed), .read(2, .failed), .read(3, .passed)])
        XCTAssertEqual(first.iterations.map(\.iterationNumber), [1, 2, 3])
        XCTAssertEqual(first.standingFailures, [])

        let last = try attempts([.read(1, .failed), .read(2, .failed), .unread(.passed)])
        XCTAssertEqual(last.iterations.map(\.iterationNumber), [1, 2, 3])
        XCTAssertEqual(last.standingFailures, [])

        let several = try attempts([.unread(.failed), .read(2, .failed), .unread(.passed)])
        XCTAssertEqual(several.iterations.map(\.status), [.failed, .failed, .passed])
        XCTAssertEqual(several.standingFailures, [])
    }

    func testAnUnreadableLastFailureStillCounts() throws {
        let test = try attempts([.read(1, .failed), .unread(.failed)])
        XCTAssertEqual(test.standingFailures, [1])
    }

    /// Without `-retry-tests-on-failure` every failure stands, so the number
    /// is restored and the outcome is not touched.
    func testAFixedRunKeepsItsFailure() throws {
        let test = try attempts([.unread(.failed), .read(2, .passed)], isFromRetryRun: false)
        XCTAssertEqual(test.iterations.map(\.iterationNumber), [1, 2])
        XCTAssertEqual(test.standingFailures, [0])
    }

    /// The entry itself says which argument it ran, so one argument's gap is
    /// never filled with another's attempt.
    func testArgumentsAreNumberedApart() throws {
        for attemptInURL in AttemptInURL.allCases {
            let test = try attempts([
                .unread(.failed, argument: "a"), .read(1, .failed, argument: "b"),
                .read(2, .passed, argument: "a"), .unread(.failed, argument: "b"),
            ], attemptInURL: attemptInURL)
            XCTAssertEqual(test.iterations.map(\.argumentsID), ["a", "b", "a", "b"])
            XCTAssertEqual(test.iterations.map(\.iterationNumber), [1, 1, 2, 2])
            XCTAssertEqual(test.standingFailures, [3], "only b's last attempt")
        }
    }

    func testAFailureCountsWhenTheOtherAttemptsDoNotSettleIt() throws {
        // The numbers leave no single gap for the entry.
        let twice = try attempts([.unread(.failed), .read(2, .failed), .read(2, .passed)])
        XCTAssertNil(twice.iterations.first?.iterationNumber)
        XCTAssertTrue(twice.standingFailures.contains(0))

        // The entry does not say which argument it ran, and the others do.
        let unnamed = try attempts([
            .unread(.failed), .read(1, .failed, argument: "a"), .read(2, .passed, argument: "a"),
        ])
        XCTAssertNil(unnamed.iterations.first?.iterationNumber)
        XCTAssertEqual(unnamed.standingFailures, [0])
    }

    /// Argument executions of a run without repetitions have no numbers to
    /// restore, and stay one attempt.
    func testUnrepeatedArgumentsStillMerge() throws {
        let test = try attempts([
            .unread(.failed, argument: "a"), .read(nil, .passed, argument: "b"),
        ], isFromRetryRun: false)
        XCTAssertEqual(test.iterations.map(\.status), [.failed])
        XCTAssertNil(test.iterations.first?.iterationNumber)
    }

    // MARK: - An entry that points to no summary

    func testAnEntryWithoutASummaryIsAFaultOnlyIfItHadSomethingToShow() throws {
        XCTAssertFalse(try LegacyResultReader.lostItsSummary(metadata([:])))
        XCTAssertFalse(try LegacyResultReader.lostItsSummary(metadata([
            "activitySummariesCount": typed("Int", "0"),
            "failureSummariesCount": typed("Int", "0"),
        ])))
        for count in ["activitySummariesCount", "failureSummariesCount"] {
            XCTAssertTrue(
                try LegacyResultReader.lostItsSummary(metadata([count: typed("Int", "1")])), count
            )
        }
        XCTAssertTrue(try LegacyResultReader.lostItsSummary(metadata([
            "summaryRef": ["_type": ["_name": "Reference"], "id": typed("String", "gone")],
        ])))
    }
}

// MARK: - Real bundles with summaries removed

private extension UnreadableAttemptTests {
    /// A copy of the retry fixture in which some attempts of
    /// `testRetryOnFailure()`, by position, have lost their stored summary.
    func retryBundle(withoutSummariesOf positions: [Int]) throws -> URL {
        let fixture = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "RetryResults", withExtension: "xcresult")
        )
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("UnreadableAttemptTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let bundle = directory.appendingPathComponent("RetryResults.xcresult")
        try copyFixture(at: fixture, to: bundle)

        let file = ResultFile(url: bundle, faultCollector: FaultCollector())
        let record = try XCTUnwrap(file.getInvocationRecord())
        let plan = try XCTUnwrap(file.getTestPlanRunSummaries(
            id: XCTUnwrap(record.actions.first?.actionResult.testsRef?.id)
        ))
        func entries(in group: ActionTestSummaryGroup) -> [ActionTestMetadata] {
            group.subtests + group.subtestGroups.flatMap(entries)
        }
        let attempts = plan.summaries.flatMap(\.testableSummaries).flatMap(\.tests)
            .flatMap(entries)
            .filter { $0.identifier == "RetryTests/testRetryOnFailure()" }
        XCTAssertEqual(attempts.map(\.testStatus), ["Failure", "Success"])
        for position in positions {
            let id = try XCTUnwrap(attempts[position].summaryRef?.id)
            try FileManager.default.removeItem(
                at: bundle.appendingPathComponent("Data/data.\(id)")
            )
        }
        return bundle
    }

    func summary(of bundle: URL) -> Summary {
        Summary(
            resultPaths: [bundle.path],
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            backend: .legacy
        )
    }

    func retriedTest(in bundle: URL) throws -> ParsedTestCase {
        let file = ResultFile(url: bundle, faultCollector: FaultCollector())
        let result = try XCTUnwrap(LegacyResultReader(file: file).read())
        return try XCTUnwrap(
            result.runs.flatMap(\.testables).flatMap(\.groups).flatMap(\.allTestCases)
                .first { $0.identifier == "RetryTests/testRetryOnFailure()" }
        )
    }
}

// MARK: - Entries written as the legacy format writes them

private extension UnreadableAttemptTests {
    struct Attempt {
        let isRead: Bool
        let number: Int?
        let status: ParsedStatus
        let argument: String?

        static func read(
            _ number: Int?, _ status: ParsedStatus, argument: String? = nil
        ) -> Attempt {
            Attempt(isRead: true, number: number, status: status, argument: argument)
        }

        static func unread(_ status: ParsedStatus, argument: String? = nil) -> Attempt {
            Attempt(isRead: false, number: nil, status: status, argument: argument)
        }
    }

    /// The one test the reader makes of these attempts, listed in this order.
    func attempts(
        _ attempts: [Attempt], isFromRetryRun: Bool = true, attemptInURL: AttemptInURL = .never
    ) throws -> ParsedTestCase {
        let entries = attempts.enumerated().map { position, attempt -> [String: Any] in
            let query = attemptInURL.adding(
                attempt.number ?? position + 1,
                to: attempt.argument.map { "?args=\($0)" } ?? "", at: position
            )
            return entry([
                "identifierURL": typed("String", "test://com.apple.xcode/P/T/S/t" + query),
                "testStatus": typed("String", attempt.status == .failed ? "Failure" : "Success"),
            ])
        }
        let suite = try XCTUnwrap(ActionTestSummaryGroup([
            "_type": ["_name": "ActionTestSummaryGroup"],
            "subtests": ["_type": ["_name": "Array"], "_values": entries],
        ] as [String: AnyObject]))
        XCTAssertEqual(suite.subtests.count, attempts.count, "crafted wrong")

        let reader = LegacyResultReader(file: ResultFile(
            url: URL(fileURLWithPath: "/nonexistent.xcresult"), faultCollector: FaultCollector()
        ))
        var remaining = attempts.makeIterator()
        let group = reader.parseGroup(suite) { _, _ in
            guard let attempt = remaining.next(), attempt.isRead else {
                return nil
            }
            return ParsedIteration(
                iterationNumber: attempt.number,
                status: attempt.status,
                duration: 1,
                activities: [],
                argumentsID: attempt.argument,
                isFromRetryRun: isFromRetryRun
            )
        }
        XCTAssertEqual(group.allTestCases.count, 1)
        return try XCTUnwrap(group.allTestCases.first)
    }

    func metadata(_ fields: [String: Any]) throws -> ActionTestMetadata {
        try XCTUnwrap(ActionTestMetadata(entry(fields) as [String: AnyObject]))
    }

    func entry(_ fields: [String: Any]) -> [String: Any] {
        [
            "_type": ["_name": "ActionTestMetadata"],
            "identifier": typed("String", "S/t"),
            "name": typed("String", "t"),
            "testStatus": typed("String", "Success"),
        ].merging(fields) { $1 }
    }

    func typed(_ type: String, _ value: String) -> [String: Any] {
        ["_type": ["_name": type], "_value": value]
    }
}
