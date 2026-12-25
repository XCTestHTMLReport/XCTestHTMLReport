//
//  LegacyFailureLocationTests.swift
//
//  Where a failure's file and line come from on the legacy reader.
//
//  When a test crashes, the bundle holds a failure with an empty file name and
//  line 1. The empty name used to be resolved as a path, so the title named the
//  directory the tool was run from (#607).
//

import Foundation
import XCResultKit
import XCTest
@testable import XCTestHTMLReportCore

final class LegacyFailureLocationTests: XCTestCase {
    /// The title of the only row of a test with one failure.
    private func title(fileName: String?, lineNumber: Int, message: String) throws -> String {
        func value(_ type: String, _ raw: String) -> AnyObject {
            ["_type": ["_name": type], "_value": raw] as AnyObject
        }
        var failure: [String: AnyObject] = [
            "_type": ["_name": "ActionTestFailureSummary"] as AnyObject,
            "message": value("String", message),
            "lineNumber": value("Int", String(lineNumber)),
            "uuid": value("String", "failure"),
            "issueType": value("String", "Assertion Failure"),
        ]
        failure["fileName"] = fileName.map { value("String", $0) }
        let summary = try XCTUnwrap(ActionTestSummary([
            "testStatus": value("String", "Failure"),
            "failureSummaries": [
                "_type": ["_name": "Array"], "_values": [failure],
            ] as AnyObject,
        ]))
        let reader = LegacyResultReader(
            file: ResultFile(
                url: URL(fileURLWithPath: "/nonexistent.xcresult"),
                faultCollector: FaultCollector()
            )
        )
        let rows = reader.iteration(from: summary, status: .failed, duration: 1).activities
        XCTAssertEqual(rows.count, 1)
        return try XCTUnwrap(rows.first).title
    }

    /// The values Xcode 27.1 writes for a crash. The line means nothing
    /// without a file, so neither is shown.
    func testACrashWithoutAFileNameHasNoLocation() throws {
        XCTAssertEqual(
            try title(fileName: "", lineNumber: 1, message: "Crash: xctest"),
            "Assertion Failure: Crash: xctest"
        )
    }

    func testAFailureWithNoFileNameAtAllHasNoLocation() throws {
        XCTAssertEqual(
            try title(fileName: nil, lineNumber: 0, message: "boom"),
            "Assertion Failure: boom"
        )
    }

    /// A file the bundle does name is reported as it always was, line 0
    /// included: the modern reader shows that line too.
    func testAFailureWithAFileNameKeepsItsLocation() throws {
        XCTAssertEqual(
            try title(fileName: "/src/F.swift", lineNumber: 12, message: "boom"),
            "Assertion Failure at F.swift:12:boom"
        )
        XCTAssertEqual(
            try title(fileName: "/src/F.swift", lineNumber: 0, message: "boom"),
            "Assertion Failure at F.swift:0:boom"
        )
    }

    func testTheLastComponentOfAnEmptyPathIsEmpty() {
        XCTAssertEqual("".lastPathComponent(), "")
        XCTAssertEqual("F.swift".lastPathComponent(), "F.swift")
        XCTAssertEqual("/src/F.swift".lastPathComponent(), "F.swift")
    }
}
