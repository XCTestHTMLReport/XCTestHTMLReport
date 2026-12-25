//
//  JUnitSuitePerTargetTests.swift
//
//  One `<testsuite>` per test target, each named after its own (#539). Runs
//  are built from the port, so each shape here is exact and needs no bundle;
//  `DifferentialJUnitTests` holds the two readers to the same suites on the
//  generated ones.
//

import XCTest
@testable import XCTestHTMLReportCore

final class JUnitSuitePerTargetTests: XCTestCase {
    // MARK: Internal

    func testEachTargetGetsASuiteNamedAfterItself() {
        // Bundle order is not report order: `Run` sorts targets by name.
        let run = run(testables: [
            target("BetaTests", [testCase("Beta/testOne()"), testCase("Beta/testTwo()")]),
            target("AlphaTests", [testCase("Alpha/testOne()")]),
        ])

        let named = junit([run], includeRunDestinationInfo: true)
        XCTAssertEqual(
            named.suites.map(\.name),
            ["AlphaTests - Phone - 1.0", "BetaTests - Phone - 1.0"]
        )
        XCTAssertEqual(named.suites.map(\.tests), [1, 2])
        XCTAssertEqual(caseNames(named), [["testOne()"], ["testOne()", "testTwo()"]])

        let bare = junit([run], includeRunDestinationInfo: false)
        XCTAssertEqual(bare.suites.map(\.name), ["AlphaTests", "BetaTests"])
    }

    func testEachDeviceGetsItsOwnSuitePerTarget() {
        let testables = [
            target("AlphaTests", [testCase("Alpha/testOne()")]),
            target("BetaTests", [testCase("Beta/testOne()")]),
        ]
        let report = junit(
            [run(device: "Phone", testables: testables), run(device: "Pad", testables: testables)],
            includeRunDestinationInfo: true
        )

        XCTAssertEqual(report.suites.map(\.name), [
            "AlphaTests - Phone - 1.0", "BetaTests - Phone - 1.0",
            "AlphaTests - Pad - 1.0", "BetaTests - Pad - 1.0",
        ])
        XCTAssertEqual(report.tests, 4)
    }

    /// Failures, skips, retries and expected failures each count in the target
    /// they ran in, and the suites add up to the run.
    func testSuiteFiguresAddUpToTheRun() throws {
        let run = run(testables: [
            target("AlphaTests", [
                testCase("Alpha/testFails()", [.failed]),
                testCase("Alpha/testRetries()", [.failed, .passed]),
                testCase("Alpha/testFailsEveryTime()", [.failed, .failed]),
            ]),
            target("BetaTests", [
                testCase("Beta/testSkips()", [.skipped]),
                testCase("Beta/testExpectedlyFails()", [.expectedFailure]),
                testCase("topLevelSwiftTest()", [.passed]),
            ]),
        ])
        let summary = summary([run])
        let report = summary.junit(includeRunDestinationInfo: true)

        XCTAssertEqual(report.suites.map(\.tests), [3, 3])
        XCTAssertEqual(report.suites.map(\.failures), [2, 0])
        XCTAssertEqual(report.suites.map(\.skipped), [0, 1])
        // Every iteration takes 1.5s, and a retried test is one case whose
        // time is the sum of its attempts.
        XCTAssertEqual(report.suites.map(time), [7.5, 4.5])

        let modelRun = try XCTUnwrap(summary.runs.first)
        XCTAssertEqual(report.tests, modelRun.numberOfTests)
        XCTAssertEqual(report.failures, modelRun.numberOfFailedTests)
        XCTAssertEqual(report.skipped, modelRun.numberOfSkippedTests)
        XCTAssertEqual(
            report.suites.map(time).reduce(0, +),
            modelRun.allTests.reduce(0) { $0 + $1.duration }
        )
    }

    /// A test plan with several configurations lists a target once per
    /// configuration. That is still one target, so still one suite.
    func testATargetRunInSeveralConfigurationsIsOneSuite() {
        let alpha = target("AlphaTests", [testCase("Alpha/testOne()")])
        let beta = target("BetaTests", [testCase("Beta/testOne()")])
        let report = junit(
            [run(testables: [alpha, beta, alpha, beta])], includeRunDestinationInfo: false
        )

        XCTAssertEqual(report.suites.map(\.name), ["AlphaTests", "BetaTests"])
        XCTAssertEqual(report.suites.map(\.tests), [2, 2])
    }

    func testATargetWithNoTestsIsAnEmptySuite() {
        let report = junit([run(testables: [
            ParsedTestable(targetName: "AlphaTests", groups: []),
            target("BetaTests", [testCase("Beta/testOne()")]),
        ])], includeRunDestinationInfo: false)

        XCTAssertEqual(report.suites.map(\.name), ["AlphaTests", "BetaTests"])
        XCTAssertEqual(report.suites.map(\.tests), [0, 1])
        XCTAssertEqual(report.tests, 1)
    }

    /// The bytes reports had before targets were split, which a single-target
    /// run must keep.
    func testASingleTargetReportIsUnchanged() {
        let report = junit([run(testables: [
            target("AlphaTests", [
                testCase("Alpha/testPasses()"),
                testCase("Alpha/testSkips()", [.skipped]),
            ]),
        ])], includeRunDestinationInfo: true)

        XCTAssertEqual(report.xmlString, """
        <?xml version='1.0' encoding='UTF-8'?>
        <testsuites name='All' tests='2' failures='0' skipped='1'>
          <testsuite name='AlphaTests - Phone - 1.0' tests='2' failures='0' skipped='1'>
          <testcase classname='Alpha - Phone - 1.0' name='testPasses()' time='1.50'/>
          <testcase classname='Alpha - Phone - 1.0' name='testSkips()' time='1.50'>
            <skipped/>
          </testcase>
          </testsuite>
        </testsuites>

        """)
    }

    func testARunWithNoTargetsKeepsItsOneUnnamedSuite() {
        let report = junit([run(testables: [])], includeRunDestinationInfo: true)

        XCTAssertEqual(report.suites.map(\.name), [" - Phone - 1.0"])
        XCTAssertEqual(report.tests, 0)
    }

    // MARK: Private

    private func testCase(
        _ identifier: String, _ statuses: [ParsedStatus] = [.passed]
    ) -> ParsedTestCase {
        ParsedTestCase(
            name: identifier.components(separatedBy: "/").last ?? identifier,
            identifier: identifier,
            arguments: [],
            executionCount: statuses.count,
            iterations: statuses.enumerated().map { index, status in
                SyntheticResult.iteration(
                    number: statuses.count > 1 ? index + 1 : nil, status: status, activities: [],
                    isFromRetryRun: statuses.count > 1
                )
            }
        )
    }

    private func target(_ name: String, _ cases: [ParsedTestCase]) -> ParsedTestable {
        ParsedTestable(targetName: name, groups: [ParsedGroup(
            name: "All tests",
            identifier: "All tests",
            duration: 0,
            children: cases.map { .testCase($0) }
        )])
    }

    private func run(device: String = "Phone", testables: [ParsedTestable]) -> ParsedRun {
        ParsedRun(
            destination: ParsedDestination(
                displayName: device,
                deviceIdentifier: device,
                modelName: device,
                operatingSystemVersion: "1.0"
            ),
            logReference: SyntheticResult.logReference,
            testables: testables
        )
    }

    private func summary(_ runs: [ParsedRun]) -> Summary {
        Summary(
            parsedRuns: runs,
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        )
    }

    private func junit(_ runs: [ParsedRun], includeRunDestinationInfo: Bool) -> JUnitReport {
        summary(runs).junit(includeRunDestinationInfo: includeRunDestinationInfo)
    }

    private func caseNames(_ report: JUnitReport) -> [[String]] {
        report.suites.map { $0.cases.map(\.name) }
    }

    private func time(_ suite: JUnitReport.TestSuite) -> TimeInterval {
        suite.cases.reduce(0) { $0 + $1.time }
    }
}
