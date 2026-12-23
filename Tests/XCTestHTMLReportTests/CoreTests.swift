//
//  CoreTests.swift
//
//
//  Created by Guillermo Ignacio Enriquez Gutierrez on 2020/10/11.
//

import Foundation
import SwiftSoup
import XCTest
@testable import XCTestHTMLReportCore

final class CoreTests: XCTestCase {
    var testResultsUrl: URL? {
        Bundle.testBundle
            .url(forResource: "TestResults", withExtension: "xcresult")
    }

    func testMixedStatusFromTestRetries() throws {
        let retryResultsUrl = try getRetryResultsUrl()

        let summary = Summary(
            resultPaths: [retryResultsUrl.path],
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5
        )

        let document = try SwiftSoup.parse(summary.html)

        try XCTContext.runActivity(named: "Reports \"Mixed\" status", block: { _ in
            let elements = try XCTUnwrap(
                document
                    .select("div.view-toolbar .filter-pills > button[role=radio]")
            )
            let texts = try elements.eachText()
            // A3b renders the pills from the run's own tally, so the row holds
            // one pill per outcome the run produced rather than a fixed five
            // (#439, A3b). Two consequences here, both asserted as the whole
            // list because a count alone would not catch either: `RetryResults`
            // skips nothing, so the "Skipped (0)" this used to assert is not
            // offered; and `RetryTests` records an expected failure, which had
            // no pill at all before #460.
            XCTAssertEqual(
                texts,
                ["All (4)", "Passed (1)", "Failed (1)", "Mixed (1)", "Expected failures (1)"]
            )
        })
    }

    /// The summary header's counts, on the real fixture rather than the
    /// synthetic one `RunSummaryTests` pins exactly.
    ///
    /// The split cannot be asserted — the bundles are regenerated on every run
    /// — but two properties can: the buckets partition the tests, and the two
    /// deliberate `Expected Failure` cases land in a bucket rather than
    /// nowhere. Before #439 they landed nowhere, which is the gap this
    /// header closes.
    func testSummaryHeaderAccountsForExpectedFailures() throws {
        let testResultsUrl = try XCTUnwrap(testResultsUrl)
        let summary = Summary(
            resultPaths: [testResultsUrl.path],
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5
        )

        let document = try SwiftSoup.parse(summary.html)
        let legend = try document.select("ul.summary-legend li").array()
        var counted = 0
        var expected = 0
        for row in legend {
            let count = try Int(row.select(".legend-count").text()) ?? 0
            counted += count
            if try row.text().hasPrefix("Expected failures") {
                expected = count
            }
        }

        let total = try Int(document.select(".donut-center strong").text())
        XCTAssertEqual(
            counted, total,
            "the legend's buckets must add up to the run's test count"
        )
        XCTAssertEqual(
            expected, 2,
            "testExpectedFailure and knownIssue are the sample sources' two "
                + "deliberate expected failures; before #439 they were counted "
                + "in no bucket at all"
        )
    }

    /// Swift Testing (`import Testing`, `@Test`) results are recorded
    /// differently inside an `.xcresult` than plain XCTest results. This
    /// asserts they still make it through the HTML pipeline: rendered at
    /// all, with the right pass/fail status, and with the failure message
    /// attached. See #393.
    func testSwiftTestingResultsRendered() throws {
        let testResultsUrl = try XCTUnwrap(testResultsUrl)
        let summary = Summary(
            resultPaths: [testResultsUrl.path],
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5
        )

        let document = try SwiftSoup.parse(summary.html)

        try XCTContext.runActivity(named: "Swift Testing results render like XCTest results") { _ in
            let testCases = try document.select("div.test-summary")

            func testCase(named name: String) throws -> Element {
                try XCTUnwrap(
                    testCases.first {
                        let label = try? $0.select("p.list-item").first()?.text()
                        return label?.hasPrefix(name) == true
                    },
                    "No rendered test case found for Swift Testing test '\(name)'"
                )
            }

            let passing = try testCase(named: "additionWorks()")
            XCTAssertTrue(
                passing.hasClass("succeeded"),
                "additionWorks() is an unconditional #expect(true)"
            )

            let tagged = try testCase(named: "taggedMultiplication()")
            XCTAssertTrue(
                tagged.hasClass("succeeded"),
                "taggedMultiplication() carries a .tags() trait but still passes"
            )

            let failing = try testCase(named: "intentionalFailure()")
            XCTAssertTrue(failing.hasClass("failed"), "intentionalFailure() calls #expect(false)")

            let failureText = try failing.select("div.activity-assertion-failure").text()
            try XCTAssertContains(failureText, "This Swift Testing test intentionally fails")
        }
    }

    func testRetryFunctionalityJunit() throws {
        let retryResultsUrl = try getRetryResultsUrl()

        let summary = Summary(
            resultPaths: [retryResultsUrl.path],
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5
        )
        let junit = summary.junit(includeRunDestinationInfo: false)

        XCTAssertEqual(junit.tests, 4)
        XCTAssertEqual(junit.failures, 1)
        XCTAssertEqual(junit.suites.count, 1)

        let suite = try XCTUnwrap(junit.suites.first)
        XCTAssertEqual(suite.cases.count, 4)

        let testRetryOnFailure = try XCTUnwrap(
            suite.cases
                .first { $0.name == "testRetryOnFailure()" }
        )
        XCTAssertEqual(testRetryOnFailure.state, .mixed)
        assertJunitResults(testRetryOnFailure.results, failed: 0, systemErr: 1, skipped: 0)
        // The one activity the sample source itself opens, once per iteration,
        // so its count is ours to assert where Xcode's own lines are not.
        XCTAssertEqual(
            testRetryOnFailure.results.filter {
                $0.title.trimmingCharacters(in: .whitespaces) == "Retryable Activity"
            }.count,
            2,
            "testRetryOnFailure runs twice and opens its activity both times"
        )

        let testJustFail = try XCTUnwrap(suite.cases.first { $0.name == "testJustFail()" })
        XCTAssertEqual(testJustFail.state, .failed)
        assertJunitResults(testJustFail.results, failed: 1, systemErr: 1, skipped: 0)

        let testJustPass = try XCTUnwrap(suite.cases.first { $0.name == "testJustPass()" })
        XCTAssertEqual(testJustPass.state, .passed)
        assertJunitResults(testJustPass.results, failed: 0, systemErr: 0, skipped: 0)

        let testInUnknownState = try XCTUnwrap(
            suite.cases
                .first { $0.name == "testInUnknownState()" }
        )
        XCTAssertEqual(testInUnknownState.state, .unknown)
        assertJunitResults(testInUnknownState.results, failed: 0, systemErr: 0, skipped: 0)
    }

    func testWithDeviceInformation() throws {
        let retryResultsUrl = try getRetryResultsUrl()

        let summary = Summary(
            resultPaths: [retryResultsUrl.path],
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5
        )
        let junit = summary.junit(includeRunDestinationInfo: true).xmlString
            .components(separatedBy: .newlines)

        let suiteString = try XCTUnwrap(
            junit
                .first { $0.contains("<testsuite name='SampleAppUITests") }
        )
        let testCaseString = try XCTUnwrap(
            junit
                .first { $0.contains("<testcase classname='RetryTests") }
        )

        // The device name is whatever simulator `prepareTestResults.sh` picked,
        // so it cannot be assumed to be a bare "iPhone <number>" — on current
        // Xcode it is "iPhone 17 Pro Max". Match any model name.
        let suiteRegex = #"name='SampleAppUITests - iPhone [\w ]+ - \d+\.\d"#
        let testCaseRegex = #"classname='RetryTests - iPhone [\w ]+ - \d+\.\d"#
        XCTAssertNotNil(suiteString.range(of: suiteRegex, options: .regularExpression))
        XCTAssertNotNil(testCaseString.range(of: testCaseRegex, options: .regularExpression))
    }

    func testWithoutDeviceInformation() throws {
        let retryResultsUrl = try getRetryResultsUrl()

        let summary = Summary(
            resultPaths: [retryResultsUrl.path],
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5
        )
        let junit = summary.junit(includeRunDestinationInfo: false).xmlString
            .components(separatedBy: .newlines)

        let suiteString = try XCTUnwrap(
            junit
                .first { $0.contains("<testsuite name='SampleAppUITests") }
        )
        let testCaseString = try XCTUnwrap(
            junit
                .first { $0.contains("<testcase classname='RetryTests") }
        )

        try XCTAssertContains(suiteString, "name='SampleAppUITests'")
        try XCTAssertContains(testCaseString, "name='RetryTests'")
    }
}

private extension CoreTests {
    /// Checks the results that carry an outcome, exactly. The remaining ones are
    /// activity lines ("Start Test at …", "Set Up", "Tear Down"): how many of
    /// those a test records is up to the Xcode that ran it, and has changed
    /// between versions, so they are deliberately not counted (#378). Every
    /// version records some, though, so no results at all means they were lost.
    func assertJunitResults(
        _ results: [JUnitReport.TestResult],
        failed: Int,
        systemErr: Int,
        skipped: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        func count(_ state: JUnitReport.TestResult.State) -> Int {
            results.filter { $0.state == state }.count
        }
        XCTAssertFalse(results.isEmpty, "no results", file: file, line: line)
        XCTAssertEqual(count(.failed), failed, "failed", file: file, line: line)
        XCTAssertEqual(count(.systemErr), systemErr, "systemErr", file: file, line: line)
        XCTAssertEqual(count(.skipped), skipped, "skipped", file: file, line: line)
    }

    func getRetryResultsUrl() throws -> URL {
        if let retryResultsUrl = Bundle.testBundle.url(
            forResource: "RetryResults",
            withExtension: "xcresult"
        ) {
            return retryResultsUrl
        }

        throw XCTSkip("RetryResults.xcresult not found, this likely means Xcode < 13.0")
    }
}
