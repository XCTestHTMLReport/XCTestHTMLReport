//
//  TestArgumentURLTests.swift
//
//  Whose run a URL names (#684). Xcode 27.3 added the number of the attempt, and
//  another version may add more.
//

import XCTest
@testable import XCTestHTMLReportCore

final class TestArgumentURLTests: XCTestCase {
    private let test = "test://com.apple.xcode/P/T/S/t(_:)"

    func testAllAttemptsOfAnArgumentAreOneArgument() {
        let queries = [
            "?args=6b86", "?args=6b86&i=1", "?args=6b86&i=2", "?i=2&args=6b86",
            "?args=6b86&i=2&new=3", "?args=6b86&new", "?new=a=b&args=6b86",
            "?config=A&args=6b86", "?config=A&args=6b86&i=1", "?config=Conf%20B&args=6b86&i=2",
        ]
        XCTAssertEqual(Set(queries.map { TestArgumentURL(test + $0) }).count, 1)
        for query in queries {
            XCTAssertEqual(TestArgumentURL(test + query).argumentsID, "6b86", query)
            XCTAssertEqual(TestArgumentURL(test + query).duplicateNumber, 0, query)
        }
    }

    func testEqualArgumentsStayApart() {
        let first = TestArgumentURL(test + "?args=6b86&i=2")
        for query in ["?args=6b86&disc=1", "?args=6b86&disc=1&i=2", "?args=6b86&i=1&disc=1",
                      "?config=A&args=6b86&disc=1&i=2"]
        {
            let second = TestArgumentURL(test + query)
            XCTAssertEqual(second.argumentsID, "6b86&disc=1", query)
            XCTAssertEqual(second.duplicateNumber, 1, query)
            XCTAssertNotEqual(first, second, query)
        }
        XCTAssertEqual(TestArgumentURL(test + "?args=6b86&disc=12&i=3").duplicateNumber, 12)
        XCTAssertNotEqual(first, TestArgumentURL(test + "?args=d473&i=2"))
    }

    func testATestWithoutArguments() {
        for query in ["", "?", "?i=1", "?i=2", "?config=A", "?config=A&i=1"] {
            XCTAssertNil(TestArgumentURL(test + query).argumentsID, query)
            XCTAssertEqual(TestArgumentURL(test + query), TestArgumentURL(test), query)
        }
        XCTAssertNotEqual(TestArgumentURL(test), TestArgumentURL(test + "?args=6b86"))
    }
}
