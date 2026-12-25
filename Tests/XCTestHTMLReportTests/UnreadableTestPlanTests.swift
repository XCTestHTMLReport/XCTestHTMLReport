//
//  UnreadableTestPlanTests.swift
//
//  What the legacy reader does with a run whose stored test plan cannot be
//  read (#606): it says that the run is missing, and says nothing about an
//  action that never had tests.
//

import XCResultKit
import XCTest
@testable import XCTestHTMLReportCore

final class UnreadableTestPlanTests: XCTestCase {
    // MARK: - Real bundles

    func testARunWithAnUnreadablePlanIsReported() throws {
        for lost in [0, 1] {
            let bundle = try mergedBundle(withoutPlansOf: [lost])
            let summary = summary(of: bundle)

            XCTAssertEqual(summary.faults.map(\.kind), [.missingTestPlan])
            let detail = try XCTUnwrap(summary.faults.first?.detail)
            XCTAssertTrue(detail.hasPrefix("MainScheme on "), detail)
            XCTAssertTrue(
                detail.hasSuffix(", action \(lost + 1) of 2 in \(bundle.path)"), detail
            )
            XCTAssertEqual(summary.runs.count, 1, "the other run is still reported")
            XCTAssertNil(summary.actionSpans, "the missing run's time is not in the report")
        }
    }

    func testAnUnreadablePlanExitsThree() throws {
        let bundle = try mergedBundle(withoutPlansOf: [1])

        let (status, _, stderr) = try xchtmlreportCmd(
            args: ["--result-reader", "legacy", bundle.path]
        )
        XCTAssertEqual(status, 3)
        try XCTAssertContains(XCTUnwrap(stderr), "missingTestPlan: MainScheme on ")
    }

    /// The path in the fault is the one given, not an absolute one.
    func testTheFaultNamesTheBundleAsGiven() throws {
        let bundle = try mergedBundle(withoutPlansOf: [1])
        let file = ResultFile(
            url: URL(
                fileURLWithPath: bundle.lastPathComponent,
                relativeTo: bundle.deletingLastPathComponent()
            ),
            faultCollector: FaultCollector()
        )
        XCTAssertNotNil(LegacyResultReader(file: file).read())
        let detail = try XCTUnwrap(file.faultCollector.faults.first?.detail)
        XCTAssertTrue(detail.hasSuffix(", action 2 of 2 in Merged.xcresult"), detail)
    }

    /// XCResultKit reads any stored object as a plan, here the action's log,
    /// and finds no tests in it.
    func testAnEmptyPlanOfARunThatCountsTestsIsReported() throws {
        let bundle = try mergedBundle(withoutPlansOf: [])
        let file = ResultFile(url: bundle, faultCollector: FaultCollector())
        let result = try XCTUnwrap(file.getInvocationRecord()?.actions.first?.actionResult)
        let data = bundle.appendingPathComponent("Data")
        let plan = try data.appendingPathComponent("data.\(XCTUnwrap(result.testsRef?.id))")
        let log = try data.appendingPathComponent("data.\(XCTUnwrap(result.logRef?.id))")
        try Data(contentsOf: log).write(to: plan)
        let read = try XCTUnwrap(file.getTestPlanRunSummaries(id: XCTUnwrap(result.testsRef?.id)))
        XCTAssertTrue(read.summaries.isEmpty)

        let summary = summary(of: bundle)
        XCTAssertEqual(summary.faults.map(\.kind), [.missingTestPlan])
        XCTAssertEqual(summary.runs.count, 1, "the other run is still reported")
    }

    func testAReadableMergedBundleHasNoFault() throws {
        let summary = try summary(of: mergedBundle(withoutPlansOf: []))
        XCTAssertEqual(summary.faults, [])
        XCTAssertEqual(summary.runs.count, 2)
        XCTAssertEqual(summary.actionSpans?.count, 2)
    }

    /// The bundle as a whole is unreadable then, which is one fault, not three.
    func testABundleWithNoReadablePlanIsReportedOnce() throws {
        let summary = try summary(of: mergedBundle(withoutPlansOf: [0, 1]))
        XCTAssertEqual(summary.faults.map(\.kind), [.missingInvocationRecord])
    }

    // MARK: - No tests, or unreadable tests

    /// The fields are those Xcode 27.1 writes for each kind of action.
    func testOnlyAnActionThatHadTestsLosesItsPlan() throws {
        // A build, an analyze, an archive, or tests that could not start.
        XCTAssertFalse(try LegacyResultReader.lostItsPlan(result(testsCount: "0")))
        XCTAssertFalse(try LegacyResultReader.lostItsPlan(result(testsCount: nil)))
        // A test action counts no tests when none matched or the host app
        // crashed at launch, and has a plan all the same.
        XCTAssertTrue(try LegacyResultReader.lostItsPlan(result(testsCount: "0", plan: "gone")))
        // Not seen in a bundle: tests were counted, and nothing points to them.
        XCTAssertTrue(try LegacyResultReader.lostItsPlan(result(testsCount: "1")))
    }

    /// Xcode writes an empty plan when building the tests failed.
    func testAnEmptyPlanIsCompleteWhenNoTestsAreCounted() throws {
        let empty = try XCTUnwrap(ActionTestPlanRunSummaries([:]))
        XCTAssertFalse(try LegacyResultReader.lacksItsTests(empty, of: result(testsCount: "0")))
        XCTAssertFalse(try LegacyResultReader.lacksItsTests(empty, of: result(testsCount: nil)))
        XCTAssertTrue(try LegacyResultReader.lacksItsTests(empty, of: result(testsCount: "1")))
    }
}

private extension UnreadableTestPlanTests {
    /// `RetryResults` and `SanityResults` merged, in that order, in which some
    /// actions, by position, have lost their stored test plan.
    func mergedBundle(withoutPlansOf positions: [Int]) throws -> URL {
        let inputs = try ["RetryResults", "SanityResults"].map {
            try XCTUnwrap(Bundle.testBundle.url(forResource: $0, withExtension: "xcresult"))
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("UnreadableTestPlanTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let bundle = directory.appendingPathComponent("Merged.xcresult")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["xcresulttool", "merge"] + inputs.map(\.path)
            + ["--output-path", bundle.path]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "xcresulttool merge failed")

        let file = ResultFile(url: bundle, faultCollector: FaultCollector())
        let actions = try XCTUnwrap(file.getInvocationRecord()).actions
        XCTAssertEqual(actions.count, 2)
        for position in positions {
            let id = try XCTUnwrap(actions[position].actionResult.testsRef?.id)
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

    func result(testsCount: String?, plan: String? = nil) throws -> ActionResult {
        var metrics: [String: Any] = ["_type": ["_name": "ResultMetrics"]]
        metrics["testsCount"] = testsCount.map { typed("Int", $0) }
        var fields: [String: Any] = [
            "_type": ["_name": "ActionResult"],
            "resultName": typed("String", "action"),
            "status": typed("String", "succeeded"),
            "metrics": metrics,
            "issues": ["_type": ["_name": "ResultIssueSummaries"]],
            "coverage": ["_type": ["_name": "CodeCoverageInfo"]],
        ]
        fields["testsRef"] = plan.map {
            ["_type": ["_name": "Reference"], "id": typed("String", $0)]
        }
        return try XCTUnwrap(ActionResult(fields as [String: AnyObject]))
    }

    func typed(_ type: String, _ value: String) -> [String: Any] {
        ["_type": ["_name": type], "_value": value]
    }
}
