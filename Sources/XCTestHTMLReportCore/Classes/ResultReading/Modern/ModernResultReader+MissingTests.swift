//
//  ModernResultReader+MissingTests.swift
//  XCTestHTMLReportCore
//
//  Notices the tests that `get test-results tests` leaves out.
//

import Foundation

extension ModernResultReader {
    /// Records a fault if the bundle has more tests than the tests document
    /// lists (#609).
    ///
    /// That document holds one test plan. For a bundle merged from runs of
    /// different plans it lists the first and says nothing of the others, so a
    /// failed test could be missing from a report that exits 0. The summary
    /// counts the tests of every plan.
    ///
    /// Both count a test once per plan, however many repetitions, arguments,
    /// devices or configurations it ran with. The tree is therefore counted as
    /// it is, not as the walk visits it, which is once per device.
    ///
    /// - Returns: Whether the document surely lists all tests.
    func recordMissingTests(from tests: TestResultsTests) -> Bool {
        var total: Int?
        do {
            total = try client.json(
                ["get", "test-results", "summary"], as: TestResultsSummary.self
            ).totalTestCount
        } catch {
            Logger.warning(
                "Can't check \(client.bundleDescription) for missing tests: "
                    + error.localizedDescription
            )
        }
        guard let total else {
            faultCollector.record(
                .missingTests, "Can't tell whether \(client.bundleDescription) has more tests"
            )
            return false
        }
        let listed = (tests.testNodes ?? []).reduce(0) { $0 + Self.testCaseCount(in: $1) }
        guard listed < total else {
            return true
        }
        faultCollector.record(
            .missingTests,
            "\(total - listed) of \(total) tests in \(client.bundleDescription) are missing from "
                + "this report. xcresulttool lists the tests of only one test plan in a bundle "
                + "merged from several. While Xcode still has the legacy commands, "
                + "--result-reader legacy shows them all"
        )
        return false
    }

    private static func testCaseCount(in node: TestNode) -> Int {
        (node.nodeType == "Test Case" ? 1 : 0)
            + (node.children ?? []).reduce(0) { $0 + testCaseCount(in: $1) }
    }
}
