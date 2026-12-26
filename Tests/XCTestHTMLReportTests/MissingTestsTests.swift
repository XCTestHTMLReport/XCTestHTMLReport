//
//  MissingTestsTests.swift
//
//  `xcresulttool get test-results tests` lists one test plan. The tests of the
//  others in a merged bundle must not go missing without a word (#609).
//

import XCTest
@testable import XCTestHTMLReportCore

final class MissingTestsTests: XCTestCase {
    func testTestsLeftOutOfTheTreeAreAFault() throws {
        let faults = try read(listing: 2, total: 5)

        XCTAssertEqual(faults.map(\.kind), [.missingTests])
        let detail = try XCTUnwrap(faults.first?.detail)
        XCTAssertTrue(detail.hasPrefix("3 of 5 tests in Merged.xcresult are missing"), detail)
        XCTAssertTrue(detail.contains("--result-reader legacy"), detail)
    }

    func testACompleteTreeIsNoFault() throws {
        XCTAssertEqual(try read(listing: 2, total: 2), [])
    }

    /// The walk visits every test once per device; the summary counts it once.
    /// Counting visits would let the second device hide the missing plan.
    func testDevicesDoNotMakeUpForMissingTests() throws {
        XCTAssertEqual(try read(listing: 2, total: 2, devices: 2), [])
        XCTAssertEqual(
            try read(listing: 2, total: 4, devices: 2).map(\.kind), [.missingTests]
        )
    }

    func testAnUnreadableCountIsAFault() throws {
        XCTAssertEqual(try read(listing: 2, total: nil).map(\.kind), [.missingTests])
        XCTAssertEqual(
            try read(listing: 2, total: nil, answersSummary: true).map(\.kind), [.missingTests],
            "A summary without a count says as little as none"
        )
    }

    /// Real bundles, on every Xcode the suite runs on: repeated, parameterized,
    /// skipped and crashed tests, and a merge of runs of one test plan, whose
    /// tests are all in the tree.
    func testHealthyBundlesHaveNoMissingTests() throws {
        let names = ["TestResults", "SanityResults", "RetryResults", "CrashResults"]
        var bundles = try names.map {
            try XCTUnwrap(Bundle.testBundle.url(forResource: $0, withExtension: "xcresult"))
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let merged = directory.appendingPathComponent("SamePlan.xcresult")
        let merge = Process()
        merge.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        merge.arguments = ["xcresulttool", "merge", bundles[0].path, bundles[2].path]
            + ["--output-path", merged.path]
        merge.standardOutput = FileHandle.nullDevice
        merge.standardError = FileHandle.nullDevice
        try merge.run()
        merge.waitUntilExit()
        XCTAssertEqual(merge.terminationStatus, 0)
        bundles.append(merged)

        for bundle in bundles {
            let client = XCResultToolClient(bundleURL: bundle)
            let collector = FaultCollector()
            let tests = try client.json(
                ["get", "test-results", "tests"], as: TestResultsTests.self
            )
            let summary = try client.json(
                ["get", "test-results", "summary"], as: TestResultsSummary.self
            )
            ModernResultReader(
                client: client, payloadStore: nil, faultCollector: collector
            ).recordMissingTests(from: tests)
            XCTAssertGreaterThan(
                try XCTUnwrap(summary.totalTestCount), 0, bundle.lastPathComponent
            )
            XCTAssertEqual(collector.faults, [], bundle.lastPathComponent)
        }
    }

    // MARK: Private

    private struct Unreadable: Error {}

    private struct Client: XCResultToolInvoking {
        let listed: Int
        let total: Int?
        let devices: Int
        let answersSummary: Bool
        let bundleDescription = "Merged.xcresult"

        func run(_: [String]) throws -> Data {
            Data()
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            var document: [String: Any] = [:]
            if arguments.contains("summary") {
                guard answersSummary || total != nil else {
                    throw Unreadable()
                }
                document["totalTestCount"] = total
            } else if arguments.contains("tests") {
                let tests = (0 ..< listed).map { [
                    "nodeType": "Test Case", "name": "t\($0)()", "nodeIdentifier": "S/t\($0)()",
                    "result": "Passed",
                ] }
                document = [
                    "devices": (0 ..< devices).map { ["deviceId": "D\($0)", "deviceName": "Mac"] },
                    "testNodes": [["nodeType": "Test Plan", "name": "P", "children": [[
                        "nodeType": "Unit test bundle", "name": "B", "children": [[
                            "nodeType": "Test Suite", "name": "S", "children": tests,
                        ] as [String: Any]],
                    ] as [String: Any]]] as [String: Any]],
                ]
            }
            return try JSONDecoder().decode(
                type, from: JSONSerialization.data(withJSONObject: document)
            )
        }
    }

    private func read(
        listing listed: Int, total: Int?, devices: Int = 1, answersSummary: Bool = false
    ) throws -> [Fault] {
        let collector = FaultCollector()
        let client = Client(
            listed: listed, total: total, devices: devices, answersSummary: answersSummary
        )
        _ = try XCTUnwrap(ModernResultReader(
            client: client, payloadStore: nil, faultCollector: collector
        ).read())
        return collector.faults
    }
}
