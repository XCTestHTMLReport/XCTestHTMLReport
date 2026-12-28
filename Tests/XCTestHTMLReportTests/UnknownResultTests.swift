//
//  UnknownResultTests.swift
//
//  A test result the modern reader does not know is no failure in the report,
//  so it must not pass without a word (#648).
//

import XCTest
@testable import XCTestHTMLReportCore

final class UnknownResultTests: XCTestCase {
    func testAnUnknownResultIsAFault() throws {
        let faults = try read([
            test("a()", "Passed"), test("b()", "Failurx"), test("c()", "Failurx"),
        ])
        XCTAssertEqual(faults, [Fault(
            kind: .undecodableData,
            detail: "status of a test (2) of unexpected value Failurx: S/b() and 1 more. "
                + "A newer Xcode may have written it"
        )])
    }

    /// `unknown` is in the published schema, and Xcode 27.1 has the word
    /// `Unknown` too. Neither says that Xcode is newer than the reader.
    func testTheResultUnknownIsAFault() throws {
        for result in ["unknown", "Unknown"] {
            XCTAssertEqual(try read([test("a()", result)]), [Fault(
                kind: .undecodableData,
                detail: "status of a test of unexpected value \(result): S/a()"
            )])
        }
    }

    func testAMissingResultIsAFault() throws {
        for result in [nil, ""] {
            XCTAssertEqual(try read([test("a()", result)]), [
                Fault(kind: .undecodableData, detail: "status of a test: S/a()"),
            ])
        }
    }

    /// The test's own result can be known while that of a run is not.
    func testAnUnknownResultOfARunIsAFault() throws {
        for type in ["Device", "Test Plan Configuration", "Arguments", "Repetition"] {
            var run = node(type, "1", "unknown", [node("Repetition", "1", "unknown")])
            run["nodeIdentifier"] = type == "Device" ? "D0" : "1"
            let faults = try read([test("a()", "Passed", [run])])
            XCTAssertEqual(
                faults.filter { $0.kind == .undecodableData }.map(\.detail),
                ["status of a test of unexpected value unknown: S/a()"], type
            )
        }
    }

    func testAnUnknownResultOfOneAttemptOfAnArgumentIsAFault() throws {
        let attempts = ["Passed", "unknown"].map { node("Repetition", "1", $0) }
        let argument = node("Arguments", "1", "Passed", attempts)
        XCTAssertEqual(
            try read([test("a()", "Passed", [argument])])
                .filter { $0.kind == .undecodableData }.map(\.detail),
            ["status of a test of unexpected value unknown: S/a()"]
        )
    }

    /// The walk visits a test once per device.
    func testATestCountsOnceOnSeveralDevices() throws {
        XCTAssertEqual(
            try read([test("a()", "unknown")], devices: 2).map(\.detail),
            ["status of a test of unexpected value unknown: S/a()"]
        )
    }

    func testEveryResultXcodeWritesIsKnown() throws {
        for result in ["Passed", "Failed", "Skipped", "Expected Failure"] {
            // A message has no result.
            let children = [node("Failure Message", "boom", nil)]
            XCTAssertEqual(try read([test("a()", result, children)]), [], result)
        }
    }

    /// Xcode says `unknown` of a plan in which nothing ran, in a healthy bundle.
    func testThePlanItselfIsNotATest() throws {
        XCTAssertEqual(try read([], plan: "unknown"), [])
        XCTAssertEqual(try read([test("a()", "Passed")], plan: "unknown"), [])
    }

    /// Repeated, parameterized, skipped and crashed tests, and expected failures.
    func testRealBundlesHaveNoUnknownResult() throws {
        for name in ["TestResults", "SanityResults", "RetryResults", "CrashResults"] {
            let bundle = try XCTUnwrap(
                Bundle.testBundle.url(forResource: name, withExtension: "xcresult")
            )
            let client = XCResultToolClient(bundleURL: bundle)
            let collector = FaultCollector()
            try ModernResultReader(
                client: client, payloadStore: nil, faultCollector: collector
            ).recordUnknownResults(in: client.json(
                ["get", "test-results", "tests"], as: TestResultsTests.self
            ))
            XCTAssertEqual(collector.faults, [], name)
        }
    }

    // MARK: Private

    private typealias JSON = [String: Any]

    private struct Client: XCResultToolInvoking {
        let tests: JSON
        let count: Int
        let bundleDescription = "Crafted.xcresult"

        func run(_: [String]) throws -> Data {
            Data()
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            let document = arguments.contains("summary") ? ["totalTestCount": count]
                : arguments.contains("tests") ? tests : [:]
            return try JSONDecoder().decode(
                type, from: JSONSerialization.data(withJSONObject: document)
            )
        }
    }

    private func node(
        _ type: String, _ name: String, _ result: String?, _ children: [JSON] = []
    ) -> JSON {
        var node: JSON = ["nodeType": type, "name": name, "children": children]
        node["result"] = result
        return node
    }

    private func test(_ name: String, _ result: String?, _ children: [JSON] = []) -> JSON {
        var test = node("Test Case", name, result, children)
        test["nodeIdentifier"] = "S/\(name)"
        return test
    }

    private func read(
        _ tests: [JSON], plan: String = "Passed", devices: Int = 1
    ) throws -> [Fault] {
        let suite = node("Test Suite", "S", "Passed", tests)
        let bundle = node("Unit test bundle", "B", "Passed", [suite])
        let client = Client(tests: [
            "devices": (0 ..< devices).map { ["deviceId": "D\($0)", "deviceName": "Mac"] },
            "testNodes": [node("Test Plan", "P", plan, tests.isEmpty ? [] : [bundle])],
        ], count: tests.count)
        let collector = FaultCollector()
        _ = try XCTUnwrap(ModernResultReader(
            client: client, payloadStore: nil, faultCollector: collector
        ).read())
        return collector.faults
    }
}
