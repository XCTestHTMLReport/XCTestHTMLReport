//
//  SameNameInTwoTargetsTests.swift
//
//  A test identifier leaves the target out, so the same test in two targets
//  has the same one, and `xcresulttool` refuses it as ambiguous (#591).
//

import XCTest
@testable import XCTestHTMLReportCore

final class SameNameInTwoTargetsTests: XCTestCase {
    func testEachTestShowsTheStepsOfItsOwnTarget() throws {
        let client = TwoTargetClient()
        let (rows, faults) = try read(client)

        XCTAssertEqual(rows, [
            "Alpha S/same(): test://com.apple.xcode/P/Alpha/S/same()",
            "Alpha S/param(n:): test://com.apple.xcode/P/Alpha/S/param(n:)",
            "Alpha S/again(): test://com.apple.xcode/P/Alpha/S/again() run 1"
                + " | test://com.apple.xcode/P/Alpha/S/again() run 2",
            "Alpha S/onlyAlpha(): S/onlyAlpha()",
            "Beta S/same(): test://com.apple.xcode/P/Beta/S/same()",
            "Beta S/param(n:): test://com.apple.xcode/P/Beta/S/param(n:)",
            "Beta S/again(): test://com.apple.xcode/P/Beta/S/again() run 1"
                + " | test://com.apple.xcode/P/Beta/S/again() run 2",
            "Beta S/onlyBeta(): S/onlyBeta()",
        ])
        XCTAssertEqual(faults, [])
    }

    func testEachTestIsStillAskedForOnce() throws {
        let client = TwoTargetClient()
        _ = try read(client)

        XCTAssertEqual(client.queries.count, 8)
        XCTAssertEqual(Set(client.queries).count, 8)
    }

    /// The walk visits a test once per destination. That does not make its
    /// identifier ambiguous.
    func testSeveralDestinationsDoNotShareAnIdentifier() throws {
        let client = TwoTargetClient(devices: 2)
        _ = try read(client)

        XCTAssertEqual(
            client.queries.filter { $0.hasSuffix("S/onlyAlpha()") },
            ["S/onlyAlpha()", "S/onlyAlpha()"]
        )
    }

    /// Without a URL there is nothing better to ask by, and the fault says so.
    func testASharedIdentifierWithoutAURLIsStillAFault() throws {
        let (_, faults) = try read(TwoTargetClient(statesURLs: false))

        XCTAssertEqual(
            faults,
            ["S/same()", "S/param(n:)", "S/again()", "S/same()", "S/param(n:)", "S/again()"]
                .map { Fault(kind: .missingActivities, detail: $0) }
        )
    }

    /// The real tool, on every Xcode the suite runs on: a URL finds the same
    /// document as the identifier it stands in for.
    func testTheToolAnswersAURLLikeTheIdentifier() throws {
        let bundle = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "TestResults", withExtension: "xcresult")
        )
        let client = XCResultToolClient(bundleURL: bundle)
        let tests = try client.json(["get", "test-results", "tests"], as: TestResultsTests.self)
        func cases(_ node: TestNode) -> [TestNode] {
            node.nodeType == "Test Case" ? [node] : (node.children ?? []).flatMap(cases)
        }
        // One of each kind: XCTest, Swift Testing, parameterized, no suite.
        let identifiers = Dictionary(
            grouping: (tests.testNodes ?? []).flatMap(cases)
        ) { node in
            let identifier = node.nodeIdentifier ?? ""
            let url = node.nodeIdentifierURL ?? ""
            return [
                url.hasSuffix(")"), identifier.contains(":"), identifier.contains("/"),
            ]
        }.compactMap(\.value.first)
        XCTAssertGreaterThanOrEqual(identifiers.count, 4)

        for node in identifiers {
            let identifier = try XCTUnwrap(node.nodeIdentifier)
            let url = try XCTUnwrap(node.nodeIdentifierURL, identifier)
            let answers = try [identifier, url].map { testID in
                try JSONSerialization.jsonObject(with: client.run(
                    ["get", "test-results", "activities", "--test-id", testID]
                )) as? NSDictionary
            }
            XCTAssertNotNil(answers[0], identifier)
            XCTAssertEqual(answers[0], answers[1], identifier)
        }
    }

    // MARK: Private

    private struct Ambiguous: Error {}

    /// Two targets with three tests in common and one each of their own. Like
    /// the tool, it refuses an identifier that both have. Every step is titled
    /// with what it was asked for by.
    private final class TwoTargetClient: XCResultToolInvoking {
        init(devices: Int = 1, statesURLs: Bool = true) {
            self.devices = devices
            self.statesURLs = statesURLs
        }

        let bundleDescription = "TwoTargets.xcresult"

        var queries: [String] {
            lock.lock()
            defer { lock.unlock() }
            return asked
        }

        func run(_: [String]) throws -> Data {
            Data()
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            guard arguments.contains("activities") else {
                return try decode(testsDocument, as: type)
            }
            let testID = arguments.last ?? ""
            lock.lock()
            asked.append(testID)
            lock.unlock()
            if ["S/same()", "S/param(n:)", "S/again()"].contains(testID) {
                throw Ambiguous()
            }
            func run(_ title: String) -> [String: Any] {
                ["activities": [["title": title, "startTime": 1]]]
            }
            var runs = [run(testID)]
            if testID.hasSuffix("again()") {
                runs = [run(testID + " run 1"), run(testID + " run 2")]
            } else if testID.hasSuffix("param(n:)") {
                runs[0]["arguments"] = [["value": "1"]]
            }
            return try decode(["testRuns": runs], as: type)
        }

        private let devices: Int
        private let statesURLs: Bool
        private let lock = NSLock()
        private var asked: [String] = []

        private var testsDocument: [String: Any] {
            let bundles = ["Alpha", "Beta"].map { target -> [String: Any] in
                func test(_ name: String, _ children: [[String: Any]] = []) -> [String: Any] {
                    var node: [String: Any] = [
                        "nodeType": "Test Case", "name": name, "nodeIdentifier": "S/\(name)",
                        "result": "Passed", "children": children,
                    ]
                    if statesURLs {
                        node["nodeIdentifierURL"] = "test://com.apple.xcode/P/\(target)/S/\(name)"
                    }
                    return node
                }
                return ["nodeType": "Unit test bundle", "name": target, "children": [[
                    "nodeType": "Test Suite", "name": "S", "children": [
                        test("same()"),
                        test("param(n:)", [
                            ["nodeType": "Arguments", "name": "1", "result": "Passed"],
                        ]),
                        test("again()", (1 ... 2).map { [
                            "nodeType": "Repetition", "name": "Repetition \($0)",
                            "nodeIdentifier": "\($0)", "result": "Passed",
                        ] }),
                        test("only\(target)()"),
                    ],
                ] as [String: Any]]]
            }
            return [
                "devices": (0 ..< devices).map { ["deviceId": "D\($0)", "deviceName": "Mac"] },
                "testNodes": [["nodeType": "Test Plan", "name": "P", "children": bundles]],
            ]
        }

        private func decode<T: Decodable>(_ object: [String: Any], as type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object))
        }
    }

    /// One line per test: its target, its identifier and its steps.
    private func read(_ client: TwoTargetClient) throws -> (rows: [String], faults: [Fault]) {
        let collector = FaultCollector()
        let result = try XCTUnwrap(ModernResultReader(
            client: client, payloadStore: nil, faultCollector: collector
        ).read())
        let rows = result.runs.flatMap(\.testables).flatMap { testable in
            testable.groups.flatMap(\.allTestCases).map { test in
                let steps = test.iterations.flatMap(\.activities).map(\.title)
                return "\(testable.targetName) \(test.identifier): "
                    + steps.joined(separator: " | ")
            }
        }
        return (rows, collector.faults)
    }
}
