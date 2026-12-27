//
//  WhitespaceArgumentTests.swift
//
//  Arguments of one test whose descriptions differ only in white space (#660).
//  Xcode 27.1 writes a line feed as a space in the name of an `Arguments` node,
//  and all other white space as it is. Nodes that get the same name so are in the
//  order in which their arguments first ran.
//
//  All runs fail with the same text, unless a test says otherwise. The number of
//  a run stands for the line it really failed on.
//

import XCTest
@testable import XCTestHTMLReportCore

final class WhitespaceArgumentTests: XCTestCase {
    /// The nodes are in another order than the runs, so nothing but the name
    /// tells whose line is whose.
    func testEachDescriptionHasItsOwnLine() throws {
        let descriptions = [
            "a b", "a  b", "a\tb", "a\rb", "a\u{A0}b", "a\u{2003}b", "a\u{2028}b", "a\u{3000}b",
            " a b", "a b ", " ", "  ", "\t", "",
        ]
        let numbered = Array(descriptions.enumerated())
        try assertLines(
            nodes: numbered.reversed().map { Node($1, [$0 + 1]) },
            runs: numbered.map { Run($1, $0 + 1) }
        )
    }

    /// `\r\n` is one character to Swift, but only the `\n` is written as a space.
    func testALineFeedIsASpaceInTheNameOfTheNode() throws {
        try assertLines(
            nodes: [Node("a  b", [3]), Node("a\r b", [2]), Node("a b", [1])],
            runs: [Run("a\nb", 1), Run("a\r\nb", 2), Run("a\n\nb", 3)]
        )
    }

    func testNodesWithTheSameNameAreInTheOrderOfTheFirstRuns() throws {
        try assertLines(
            nodes: [Node("a b", [1, 3]), Node("a b", [2, 4]), Node("a\tb", [5])],
            runs: [Run("a\nb", 1), Run("a b", 2), Run("a b", 4), Run("a\nb", 3), Run("a\tb", 5)]
        )
    }

    /// What happened in the runs contradicts the order of the nodes.
    func testTheTextsCountMoreThanTheOrderOfTheNodes() throws {
        try assertLines(
            nodes: [Node("a b", [2], text: "two"), Node("a b", [1], text: "one")],
            runs: [Run("a\nb", 1, text: "one"), Run("a b", 2, text: "two")]
        )
    }

    /// The message of a crash has no row, so its run fits no node in full.
    func testTheTextsCountMoreThanTheOrderIfARunCrashed() throws {
        let titles = try titles(
            nodes: [
                Node("a b", [2], text: "two", hasCrashed: true), Node("a b", [1], text: "one"),
            ],
            runs: [Run("a\nb", 1, text: "one"), Run("a b", 2, text: "two")]
        )
        XCTAssertEqual(titles.filter { !$0.contains("Crash") }, [
            "1", "F.swift:1: one", "2", "F.swift:2: two",
        ])
        XCTAssertEqual(titles.filter { $0.contains("Crash") }.count, 1)
    }

    /// Names that are written in some other way are compared as before.
    func testNamesWithCollapsedWhiteSpaceStillMatch() throws {
        try assertLines(
            nodes: [Node("a b", [1]), Node("a b", [2]), Node("c d", [3])],
            runs: [Run("a  b", 1), Run("a\tb", 2), Run(" c\n\nd ", 3)]
        )
    }

    /// The other arguments keep their own lines, and no failure gets lost.
    func testARunThatIsMissing() throws {
        let titles = try titles(
            nodes: [Node("a  b", [3]), Node("a\tb", [2]), Node("a b", [1])],
            runs: [Run("a b", 1), Run("a\tb", 2)]
        )
        XCTAssertEqual(
            titles, ["1", "F.swift:1: boom", "2", "F.swift:2: boom", "F.swift:3: boom"]
        )
    }

    // MARK: Crafted documents

    private typealias JSON = [String: Any]

    private struct Node {
        let name: String
        let lines: [Int]
        let text: String
        let hasCrashed: Bool

        init(_ name: String, _ lines: [Int], text: String = "boom", hasCrashed: Bool = false) {
            self.name = name
            self.lines = lines
            self.text = text
            self.hasCrashed = hasCrashed
        }

        var json: JSON {
            let messages = lines.map { line -> JSON in
                [
                    "nodeType": "Failure Message", "name": text,
                    "sourceLocation": ["filePath": "/src/F.swift", "lineNumber": line],
                ]
            }
            let repetitions = messages.enumerated().map { index, message -> JSON in
                [
                    "nodeType": "Repetition", "name": "Repetition \(index + 1)",
                    "nodeIdentifier": "\(index + 1)", "result": "Failed", "children": [message],
                ]
            }
            let crash: [JSON] = hasCrashed
                ? [["nodeType": "Failure Message", "name": "Crash: xctest at f()"]] : []
            return [
                "nodeType": "Arguments", "name": name, "result": "Failed",
                "children": (lines.count == 1 ? messages : repetitions) + crash,
            ]
        }
    }

    private struct Run {
        let description: String
        let line: Int
        let text: String

        init(_ description: String, _ line: Int, text: String = "boom") {
            self.description = description
            self.line = line
            self.text = text
        }

        var json: JSON {
            [
                "arguments": [["value": description]],
                "activities": [
                    ["title": "\(line)", "startTime": 1],
                    ["title": text, "startTime": 2, "isAssociatedWithFailure": true],
                ],
            ]
        }
    }

    private struct CraftedClient: XCResultToolInvoking {
        let tests: Data
        let activities: Data

        var bundleDescription: String {
            "Crafted.xcresult"
        }

        func run(_: [String]) throws -> Data {
            Data()
        }

        func run(_: [String], schemaVersion _: String) throws -> Data {
            Data()
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try JSONDecoder().decode(
                type, from: arguments.contains("activities") ? activities : tests
            )
        }
    }

    private func assertLines(
        nodes: [Node], runs: [Run], file: StaticString = #filePath, line: UInt = #line
    ) throws {
        try XCTAssertEqual(
            titles(nodes: nodes, runs: runs),
            runs.flatMap { ["\($0.line)", "F.swift:\($0.line): \($0.text)"] },
            file: file, line: line
        )
    }

    /// The titles of all rows of the test, in order.
    private func titles(nodes: [Node], runs: [Run]) throws -> [String] {
        let test: JSON = [
            "nodeType": "Test Case", "name": "t(s:)", "nodeIdentifier": "S/t(s:)",
            "result": "Failed", "children": nodes.map(\.json),
        ]
        let bundle: JSON = [
            "nodeType": "Unit test bundle", "name": "B",
            "children": [["nodeType": "Test Suite", "name": "S", "children": [test]]],
        ]
        let client = try CraftedClient(
            tests: JSONSerialization.data(withJSONObject: [
                "devices": [["deviceId": "D"]],
                "testNodes": [["nodeType": "Test Plan", "name": "P", "children": [bundle]]],
            ]),
            activities: JSONSerialization.data(withJSONObject: ["testRuns": runs.map(\.json)])
        )
        let parsed = ModernResultReader(
            client: client, payloadStore: nil, faultCollector: FaultCollector()
        ).read()
        let testCase = try XCTUnwrap(
            parsed?.runs.first?.testables.first?.groups.first?.allTestCases.first
        )
        return testCase.iterations.flatMap(\.activities).map(\.title)
    }
}
