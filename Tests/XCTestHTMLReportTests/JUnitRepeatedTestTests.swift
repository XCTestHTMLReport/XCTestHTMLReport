//
//  JUnitRepeatedTestTests.swift
//
//  What JUnit says about a repeated test, and that the `failures` counts are
//  the number of tests holding a `<failure>` (#571, #592). Built from the
//  port: no generated fixture holds a test that passes and then fails.
//

import SwiftSoup
import XCTest
@testable import XCTestHTMLReportCore

final class JUnitRepeatedTestTests: XCTestCase {
    // MARK: Internal

    /// What `-run-tests-until-failure` records.
    func testPassThenFailCountsAsAFailure() throws {
        try assertFailures(1, [.passed, .failed])
        try assertFailures(1, [.passed, .passed, .failed])
    }

    /// What `-retry-tests-on-failure` records: the retry rescued the test.
    func testFailThenPassOnRetryDoesNotCount() throws {
        try assertFailures(0, [.failed, .passed], isFromRetryRun: true)
        try assertFailures(0, [.failed, .failed, .passed], isFromRetryRun: true)
    }

    /// What `-test-iterations` records: the later pass was not a retry (#592).
    func testAnyFailureOfAFixedRunCounts() throws {
        try assertFailures(1, [.failed, .passed])
        try assertFailures(1, [.passed, .failed, .passed])
    }

    /// However many attempts failed, it is one failing test.
    func testFailThenFailCountsOnce() throws {
        try assertFailures(1, [.failed, .failed])
    }

    func testALastAttemptThatFailedDecidesWhateverCameBefore() throws {
        try assertFailures(1, [.skipped, .failed])
        try assertFailures(1, [.expectedFailure, .failed])
        try assertFailures(1, [.failed, .passed, .failed])
    }

    /// A failed attempt with no failure row still gets a `<failure>`, so it
    /// has to be counted too.
    func testALastAttemptThatFailedWithoutAMessageCounts() throws {
        try assertFailures(1, [.passed, .failed], messages: 0)
    }

    /// The count is of tests, not of assertions.
    func testSeveralFailuresInTheLastAttemptCountOnce() throws {
        try assertFailures(1, [.passed, .failed], messages: 2)
    }

    // MARK: Private

    /// Reads the written XML, as a CI tool does: both counts and the elements.
    private func assertFailures(
        _ expected: Int,
        _ statuses: [ParsedStatus],
        messages: Int = 1,
        isFromRetryRun: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let xml = report(statuses, messages: messages, isFromRetryRun: isFromRetryRun).xmlString
        let document = try SwiftSoup.parse(xml, "", Parser.xmlParser())
        let counts = try ["testsuites", "testsuite"].map {
            try document.select($0).attr("failures")
        }
        XCTAssertEqual(
            counts, [String(expected), String(expected)], "counts, \(statuses)",
            file: file, line: line
        )
        XCTAssertEqual(
            try document.select("testcase:has(> failure)").count, expected, "elements, \(statuses)",
            file: file, line: line
        )
    }

    private func report(
        _ statuses: [ParsedStatus], messages: Int, isFromRetryRun: Bool
    ) -> JUnitReport {
        let failures = (0 ..< messages).map { index in
            ParsedActivity(
                title: "boom \(index)", isFailure: true, start: nil, attachments: [],
                subActivities: []
            )
        }
        let testCase = SyntheticResult.testCase(
            name: "testRepeats()",
            iterations: statuses.enumerated().map { index, status in
                SyntheticResult.iteration(
                    number: index + 1,
                    status: status,
                    activities: status == .failed ? failures : [],
                    isFromRetryRun: isFromRetryRun
                )
            }
        )
        let run = ParsedRun(
            destination: SyntheticResult.parsedRun.destination,
            logReference: SyntheticResult.logReference,
            testables: [ParsedTestable(targetName: "SyntheticTests", groups: [ParsedGroup(
                name: "Synthetic", identifier: "Synthetic", duration: 0,
                children: [.testCase(testCase)]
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
}
