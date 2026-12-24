//
//  RepeatedTestOutcomeTests.swift
//
//  What the page says about a repeated test (#592): the test, its suite and
//  the run in one voice, and never a failure out of sight.
//

import SwiftSoup
import XCTest
@testable import XCTestHTMLReportCore

final class RepeatedTestOutcomeTests: XCTestCase {
    // MARK: Internal

    /// `-test-iterations 3`, which Xcode calls failed.
    func testAFailureNoRetryRescuedFailsTheTestTheSuiteAndTheRun() throws {
        for statuses: [ParsedStatus] in [
            [.passed, .failed], [.passed, .failed, .passed], [.failed, .passed],
        ] {
            let summary = summary(of: statuses, isFromRetryRun: false)
            let run = try XCTUnwrap(summary.runs.first)
            XCTAssertEqual(run.status, .failure)
            XCTAssertEqual(run.testSummaries.map(\.status), [.failure])
            XCTAssertEqual(run.numberOfFailedTests, 1)
            XCTAssertEqual(run.numberOfMixedTests, 0)
            XCTAssertEqual(run.failureRows.map(\.message), ["boom"])

            let page = try SwiftSoup.parse(summary.generatedHtmlReport())
            XCTAssertEqual(try page.select(".test-summary-group.failed").count, 1)
            XCTAssertEqual(try page.select(".test-summary.failed").count, 1)
            XCTAssertEqual(try page.select(".test-summary.mixed").count, 0)
            // The row still says how the attempts were split.
            let passes = statuses.filter { $0 == .passed }.count
            XCTAssertEqual(
                try page.select(".test-summary > p > .row-note").text(),
                "1 failed, \(passes) succeeded"
            )
            XCTAssertEqual(try page.select(".iteration.failed").count, 1)
            XCTAssertEqual(try page.select(".iteration.succeeded").count, passes)
        }
    }

    func testARetryThatPassedKeepsTheTestMixedAndTheRunGreen() throws {
        let summary = summary(of: [.failed, .passed], isFromRetryRun: true)
        let run = try XCTUnwrap(summary.runs.first)
        XCTAssertEqual(run.status, .success)
        XCTAssertEqual(run.numberOfFailedTests, 0)
        XCTAssertEqual(run.numberOfMixedTests, 1)
        let page = try SwiftSoup.parse(summary.generatedHtmlReport())
        XCTAssertEqual(try page.select(".test-summary.mixed").count, 1)
        XCTAssertEqual(try page.select(".iteration.failed").count, 1)
    }

    /// Attempts that differ with no failure among them are as they were.
    func testAttemptsThatDifferWithoutAFailureStayMixed() throws {
        for statuses: [ParsedStatus] in [[.passed, .skipped], [.expectedFailure, .passed]] {
            let run = try XCTUnwrap(summary(of: statuses, isFromRetryRun: false).runs.first)
            XCTAssertEqual(run.status, .success)
            XCTAssertEqual(run.numberOfMixedTests, 1)
        }
    }

    // MARK: Private

    private func summary(of statuses: [ParsedStatus], isFromRetryRun: Bool) -> Summary {
        let failure = ParsedActivity(
            title: "boom", isFailure: true, start: nil, attachments: [], subActivities: []
        )
        let testCase = SyntheticResult.testCase(
            name: "testRepeats()",
            iterations: statuses.enumerated().map { index, status in
                SyntheticResult.iteration(
                    number: index + 1,
                    status: status,
                    activities: status == .failed ? [failure] : [],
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
        )
    }
}
