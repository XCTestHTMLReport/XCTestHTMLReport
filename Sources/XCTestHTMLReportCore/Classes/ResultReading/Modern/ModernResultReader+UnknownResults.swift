//
//  ModernResultReader+UnknownResults.swift
//  XCTestHTMLReportCore
//
//  Notices the tests whose result the reader does not know.
//

import Foundation

extension ModernResultReader {
    /// The nodes that state how a test, or a part of its runs, went. All of
    /// them do in every bundle seen, with one of the four results that
    /// `status(_:)` knows.
    ///
    /// A `Test Plan` does not belong here: it is `unknown` in a healthy bundle
    /// in which no test ran.
    private static let nodeTypesWithResult: Set<String> = [
        "Test Case", "Device", "Test Plan Configuration", "Arguments", "Repetition",
    ]

    /// Records a fault for each result that the reader does not know (#648).
    /// Such a test is shown, but it is no failure in the report, whatever the
    /// result stands for.
    ///
    /// Read from the tree as it is, not as the walk visits it, which is once
    /// per device. A test counts once for each such result, at whatever level
    /// and however often it has it.
    func recordUnknownResults(in tests: TestResultsTests) {
        var order: [String] = []
        var places: [String: [String]] = [:]
        for test in (tests.testNodes ?? []).flatMap(Self.testCases) {
            for result in Set(Self.unknownResults(in: test)).sorted() {
                if places[result] == nil {
                    order.append(result)
                }
                places[result, default: []]
                    .append(test.nodeIdentifier ?? test.name ?? "unnamed test")
            }
        }
        for result in order {
            let names = places[result] ?? []
            var line = "status of a test"
            if names.count > 1 {
                line += " (\(names.count))"
            }
            if !result.isEmpty {
                line += " of unexpected value \(result)"
            }
            line += ": \(names.first ?? "")"
            if names.count > 1 {
                line += " and \(names.count - 1) more"
            }
            // `unknown` is in the published schema, so it is nothing new.
            if !result.isEmpty, result.lowercased() != "unknown" {
                line += ". A newer Xcode may have written it"
            }
            faultCollector.record(.undecodableData, line)
        }
    }

    private static func testCases(in node: TestNode) -> [TestNode] {
        node.nodeType == "Test Case" ? [node] : (node.children ?? []).flatMap(testCases)
    }

    /// The results of a test and its runs that are not known, "" for one that
    /// is not stated.
    private static func unknownResults(in node: TestNode) -> [String] {
        guard nodeTypesWithResult.contains(node.nodeType ?? "") else {
            return []
        }
        return (status(node.result) == .unknown ? [node.result ?? ""] : [])
            + (node.children ?? []).flatMap(unknownResults)
    }
}
