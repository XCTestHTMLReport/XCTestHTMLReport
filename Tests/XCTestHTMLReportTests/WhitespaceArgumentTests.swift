//
//  WhitespaceArgumentTests.swift
//
//  Arguments of one test whose descriptions differ only in white space (#660).
//  Xcode 27.1 writes a line feed as a space in the name of an `Arguments` node,
//  and all other white space as it is. Nodes that get the same name so are in the
//  order in which their arguments first ran.
//
//  It also cuts a name after 256 characters, so longer descriptions that begin
//  alike share one too (#670).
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

    /// A space and a combining mark are one character, a line feed and a mark two.
    func testARunThatIsMissingWithAMarkAfterALineFeed() throws {
        let titles = try titles(
            nodes: [Node("a \u{301}b", [1]), Node("a \u{301}b", [2]), Node("q", [3])],
            runs: [Run("a\n\u{301}b", 1), Run("q", 3)]
        )
        XCTAssertEqual(
            titles, ["1", "F.swift:1: boom", "3", "F.swift:3: boom", "F.swift:2: boom"]
        )
    }

    // MARK: Names that are cut

    /// The nodes with the same name are in the order of the first runs.
    func testLongDescriptionsThatBeginAlike() throws {
        let start = String(repeating: "x", count: 256)
        try assertLines(
            nodes: [Node("q", [4]), Node(start, [1]), Node(start, [2]), Node(start, [3])],
            runs: [Run(start + "a", 1), Run(start + "b", 2), Run(start, 3), Run("q", 4)]
        )
    }

    /// The name alone tells these apart.
    func testLongDescriptionsThatBeginDifferently() throws {
        try assertLines(
            nodes: ["r", "q", "p"].enumerated().map {
                Node(String(repeating: $1, count: 256), [3 - $0])
            },
            runs: ["p", "q", "r"].enumerated().map {
                Run(String(repeating: $1, count: 300), $0 + 1)
            }
        )
    }

    /// The descriptions of all values are joined before the name is cut.
    func testSeveralValuesThatAreLongTogether() throws {
        let first = String(repeating: "x", count: 200)
        let second = String(repeating: "y", count: 54)
        try assertLines(
            nodes: [
                Node("b\(first), \(second.dropLast())", [3]),
                Node("\(first), \(second)", [1]), Node("\(first), \(second)", [2]),
            ],
            runs: [
                Run([first, second + "1"], 1), Run([first, second + "2"], 2),
                Run(["b" + first, second + "1"], 3),
            ]
        )
    }

    /// The name is cut before a line feed becomes a space, and `\r\n` is one of
    /// the 256 characters, as is an emoji of several scalars.
    func testTheNameIsCutByCharacters() throws {
        let start = String(repeating: "x", count: 255)
        try assertLines(
            nodes: [
                Node(start + "👨‍👩‍👧", [4]), Node(start + "e\u{301}", [3]), Node(start + " ", [2]),
                Node(start + "\r ", [1]),
            ],
            runs: [
                Run(start + "\r\nyy", 1), Run(start + "\nyy", 2), Run(start + "e\u{301}yy", 3),
                Run(start + "👨‍👩‍👧yy", 4),
            ]
        )
    }

    /// Another version of the tool may not cut them.
    func testLongNamesThatAreNotCutStillMatch() throws {
        let start = String(repeating: "x", count: 256)
        try assertLines(
            nodes: [Node(start + "  b", [2]), Node(start + " a", [1])],
            runs: [Run(start + "\na", 1), Run(start + "  b", 2)]
        )
        // Nor write them as they are.
        try assertLines(
            nodes: [Node(start + " b", [2]), Node(start + " a", [1])],
            runs: [Run(start + "  a", 1), Run(start + "  b", 2)]
        )
    }

    /// The first 256 characters of the one run are the name of the node whose run
    /// is missing.
    func testARunThatIsMissingWithLongNamesThatAreNotCut() throws {
        let start = String(repeating: "x", count: 256)
        let titles = try titles(
            nodes: [Node(start, [1]), Node(start + " b", [2])], runs: [Run(start + "  b", 2)]
        )
        XCTAssertEqual(titles, ["2", "F.swift:2: boom", "F.swift:1: boom"])
    }

    /// Whose lines are whose is not certain then, so none of them is placed. The
    /// other arguments keep their own, and no failure gets lost.
    func testARunWithALongDescriptionThatIsMissing() throws {
        let start = String(repeating: "x", count: 256)
        let other = String(repeating: "y", count: 256)
        let titles = try titles(
            nodes: [
                Node(start, [1]), Node(start, [2]), Node(start, [3]), Node(other, [4]),
                Node("q", [5]),
            ],
            runs: [Run(start + "a", 1), Run(start + "b", 2), Run(other + "a", 4), Run("q", 5)]
        )
        XCTAssertEqual(titles, [
            "4", "F.swift:4: boom", "5", "F.swift:5: boom", "1", "2",
            "F.swift:1: boom", "F.swift:2: boom", "F.swift:3: boom",
        ])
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
        let descriptions: [String]
        let line: Int
        let text: String

        init(_ descriptions: [String], _ line: Int, text: String = "boom") {
            self.descriptions = descriptions
            self.line = line
            self.text = text
        }

        init(_ description: String, _ line: Int, text: String = "boom") {
            self.init([description], line, text: text)
        }

        var json: JSON {
            [
                "arguments": descriptions.map { ["value": $0] },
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

    /// The titles of all rows of the test, in the order of the runs. Each attempt
    /// of a repeated argument is an iteration, sorted by number.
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
        let order = Dictionary(uniqueKeysWithValues: runs.enumerated().map { ("\($1.line)", $0) })
        let rows = testCase.iterations.map { $0.activities.map(\.title) }
        // One that belongs to no run comes last, and must not be missed.
        return rows.sorted { order[$0[0]] ?? .max < order[$1[0]] ?? .max }.flatMap { $0 }
    }
}
