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

    /// The failure list quotes an attempt that JUnit counts too (#718), but a test
    /// never loses its message: an attempt that counts can have none, after a crash.
    func testTheFailureListQuotesAnAttemptThatCountsIfItHasAMessage() throws {
        try assertFailureList(quotes: "two", of: ["one", "two"], isFromRetryRun: true)
        try assertFailureList(quotes: "three", of: ["one", "two", "three"], isFromRetryRun: true)
        try assertFailureList(quotes: "one", of: ["one", "two"], isFromRetryRun: false)
        try assertFailureList(quotes: "two", of: [nil, "two"], isFromRetryRun: false)
        try assertFailureList(quotes: "one", of: ["one", nil], isFromRetryRun: true)
        try assertFailureList(quotes: "", of: [nil, nil], isFromRetryRun: true)
        try assertFailureList(quotes: "", of: [nil], isFromRetryRun: false)
    }

    /// A failure can be recorded with an empty text. Its row is then blank or only
    /// says where it was, as each reader writes it, which is no message.
    func testTheFailureListLooksOnAfterAFailureWithoutAText() throws {
        for empty in [
            "", " \n", "X.swift:0: ", "Assertion Failure at X.swift:0:", "Assertion Failure: ",
            "<compiler-generated>:0: ", "Assertion Failure at <compiler-generated>:0:", "Made:3: ",
            "Uncaught Exception: ", "System Error: ",
        ] {
            try assertFailureList(quotes: "one", of: ["one", empty], isFromRetryRun: true)
            try assertFailureList(quotes: "two", of: [empty, "two"], isFromRetryRun: false)
            // Where it was still says more than nothing.
            let place = empty.trimmingCharacters(in: .whitespacesAndNewlines)
            try assertFailureList(quotes: place, of: [empty], isFromRetryRun: false)
            try assertFailureList(quotes: place, of: ["", empty], isFromRetryRun: true)
        }
        // With a text it is a message, however short.
        for message in ["X.swift:7: a", "Assertion Failure at X.swift:7:a", "Issue recorded: "] {
            try assertFailureList(
                quotes: message.trimmingCharacters(in: .whitespaces),
                of: ["one", message], isFromRetryRun: true
            )
        }
    }

    // MARK: Private

    /// `messages` has one per failed attempt.
    private func assertFailureList(
        quotes quoted: String, of messages: [String?], isFromRetryRun: Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let summary = summary(
            of: messages.map { _ in .failed }, messages: messages, isFromRetryRun: isFromRetryRun
        )
        let rows = try SwiftSoup.parse(summary.generatedHtmlReport())
            .select("ul.failure-digest li").array()
        XCTAssertEqual(rows.count, 1, file: file, line: line)
        XCTAssertEqual(
            try rows.map { try $0.select(".digest-message").text() }, [quoted],
            file: file, line: line
        )
    }

    /// `messages` has one per attempt, `nil` for a failure without any.
    private func summary(
        of statuses: [ParsedStatus], messages: [String?]? = nil, isFromRetryRun: Bool
    ) -> Summary {
        func failures(at index: Int) -> [ParsedActivity] {
            let message = messages.map { $0[index] } ?? "boom"
            return message.map {
                [ParsedActivity(
                    title: $0, isFailure: true, start: nil, attachments: [], subActivities: []
                )]
            } ?? []
        }
        let testCase = SyntheticResult.testCase(
            name: "testRepeats()",
            iterations: statuses.enumerated().map { index, status in
                SyntheticResult.iteration(
                    number: index + 1,
                    status: status,
                    activities: status == .failed ? failures(at: index) : [],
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
