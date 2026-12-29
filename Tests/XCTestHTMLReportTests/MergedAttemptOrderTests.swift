//
//  MergedAttemptOrderTests.swift
//
//  Which steps each attempt of a test has in a merged bundle (#630). The tests
//  document sorts the attempts by name, the activities document does not. The
//  names, numbers and orders are those of bundles Xcode 27.1 merged.
//

import SwiftSoup
import XCTest
@testable import XCTestHTMLReportCore

final class MergedAttemptOrderTests: XCTestCase {
    /// The case of the issue: a plain run merged with a retried one. The name
    /// of the plain run is its position among the runs.
    func testAPlainRunAndARetriedOne() throws {
        try assertSteps(
            attempts: [.retry(1, line: 1), .plain(at: 1), .retry(2)],
            runs: [Run("plain"), Run("first", fails: true), Run("second")],
            ["first !1", "plain", "second"]
        )
        try assertSteps(
            attempts: [.retry(1, line: 1), .retry(2), .plain(at: 3)],
            runs: [Run("first", fails: true), Run("second"), Run("plain")],
            ["first !1", "second", "plain"]
        )
    }

    /// All failed alike, so only the names and numbers tell.
    func testAttemptsThatFailedAlike() throws {
        try assertSteps(
            attempts: [
                .plain(at: 1, line: 1), .fixed(1, line: 2), .plain(at: 2, line: 3),
                .fixed(2, line: 4), .fixed(3, line: 5),
            ],
            runs: ["plain", "other", "one", "two", "three"].map { Run($0, fails: true) },
            ["plain !1", "one !2", "other !3", "two !4", "three !5"]
        )
    }

    /// The runs of the two test runs can also alternate.
    func testTheTextsTellHowTwoRepeatedRunsAreMixed() throws {
        let attempts: [Attempt] = [
            .retry(1, line: 1), .fixed(1), .fixed(2), .retry(2, line: 2),
        ]
        try assertSteps(
            attempts: attempts,
            runs: [Run("r1", fails: true), Run("r2", fails: true), Run("f1"), Run("f2")],
            ["r1 !1", "f1", "f2", "r2 !2"]
        )
        try assertSteps(
            attempts: attempts,
            runs: [Run("f1"), Run("r1", fails: true), Run("f2"), Run("r2", fails: true)],
            ["r1 !1", "f1", "f2", "r2 !2"]
        )
    }

    /// Two test runs of one kind have the same names, which stay in the order of
    /// the runs.
    func testTwoRetriedRuns() throws {
        try assertSteps(
            attempts: [
                .retry(1, line: 1), .retry(1, line: 2), .retry(2, line: 3), .retry(2),
                .retry(3, line: 4),
            ],
            runs: [
                Run("a1", fails: true), Run("a2", fails: true), Run("a3", fails: true),
                Run("b1", fails: true), Run("b2"),
            ],
            numbers: ["a2": 2, "a3": 3],
            ["a1 !1", "b1 !2", "a2 !3", "b2", "a3 !4"]
        )
    }

    /// Nothing tells whether the retried test run or the other came first.
    func testTheNumbersOfTheAttachmentsTell() throws {
        let attempts: [Attempt] = [
            .retry(1, line: 1), .fixed(1, line: 2), .retry(2, line: 3),
        ]
        let runs = ["one", "two", "three"].map { Run($0, fails: true) }
        try assertSteps(
            attempts: attempts, runs: runs, numbers: ["two": 2],
            ["one !1", "three !2", "two !3"]
        )
    }

    /// Without any such sign no new order is made up.
    func testAttemptsThatNothingTellsApartStayAtTheirPosition() throws {
        try assertSteps(
            attempts: [.retry(1, line: 1), .fixed(1, line: 2), .retry(2, line: 3)],
            runs: ["one", "two", "three"].map { Run($0, fails: true) },
            ["one !1", "two !2", "three !3"]
        )
    }

    /// Those that are certain move even if others are not.
    func testOnlyCertainAttemptsMove() throws {
        try assertSteps(
            attempts: [
                .retry(1, line: 1), .plain(at: 1, line: 2), .fixed(1, line: 3),
                .retry(2, line: 4),
            ],
            runs: ["plain", "x", "y", "z"].map { Run($0, fails: true) },
            ["x !1", "plain !2", "y !3", "z !4"]
        )
    }

    /// The second run passed, so it is one of the second attempts, but nothing
    /// tells which. By position a first attempt had it, and the row of a failure
    /// was in an attempt that passed (#650).
    func testAnAttemptGetsNoRunItCannotBe() throws {
        try assertSteps(
            attempts: [.retry(1, line: 1), .fixed(1, line: 2), .fixed(2), .retry(2)],
            runs: [Run("a", fails: true), Run("b"), Run("c", fails: true), Run("d")],
            ["a !1", "c !2", "b", "d"]
        )
    }

    /// The same with a plain run that failed too. All three failed with the same
    /// text, and the JUnit file has a row for each, with its line. The rows without
    /// a line, of runs in the wrong attempt, are gone.
    func testTheJUnitFileHasEachFailureOnce() throws {
        let run = try read(
            attempts: [
                .retry(1, line: 1), .fixed(1, line: 2), .fixed(2), .plain(at: 5, line: 3),
                .retry(2),
            ],
            runs: [
                Run("a", fails: true), Run("b"), Run("c", fails: true), Run("d"),
                Run("e", fails: true),
            ],
            numbers: [:]
        )
        let xml = Summary(
            parsedRuns: [run], payloads: SyntheticResult.payloads, renderingMode: .linking,
            downsizeImagesEnabled: false, downsizeScaleFactor: 0.5, bundleNames: ["Crafted"]
        ).junit(includeRunDestinationInfo: false).xmlString
        let document = try SwiftSoup.parse(xml, "", Parser.xmlParser())
        XCTAssertEqual(
            try document.select("testcase > failure").array().map { try $0.attr("message") },
            ["F.swift:2: boom", "F.swift:3: boom"]
        )
        // A retry rescued this one.
        XCTAssertEqual(
            try document.select("testcase > system-err").array().map { try $0.text() },
            ["F.swift:1: boom"]
        )
        XCTAssertEqual(
            try document.select("testcase > system-out").array().map { try $0.text() },
            ["a", "c", "b", "e", "d"]
        )
    }

    /// Two test runs with so many attempts can be mixed in too many ways to look
    /// at. The name of the plain run still tells its position (#651).
    func testThePlainRunIsCertainAmongManyAttempts() throws {
        let count = 110
        let attempts: [Attempt] = [.retry(1, line: 1), .plain(at: 1, line: 2)]
            + (1 ... count).map { .fixed($0, line: $0 + 2) }
            + (2 ... count).map { .retry($0, line: $0 + count + 1) }
        let others = (3 ... attempts.count).map { "\($0)" }
        try assertSteps(
            attempts: attempts,
            runs: (["plain", "first"] + others).map { Run($0, fails: true) },
            ["first !1", "plain !2"] + others.map { "\($0) !\($0)" }
        )
    }

    /// Documents that contradict each other are read as before.
    func testAttemptsThatFitNoOrderStayAtTheirPosition() throws {
        for attempts: [Attempt] in [
            // No run failed.
            [.retry(1, line: 1), .fixed(1), .retry(2)],
            // There is no fourth run.
            [.retry(1), .plain(at: 4), .retry(2)],
            // The second attempt is missing.
            [.retry(1), .fixed(1), .retry(3)],
        ] {
            let steps = try steps(
                attempts: attempts, runs: [Run("one"), Run("two"), Run("three")], numbers: [:]
            )
            XCTAssertEqual(
                steps.map { $0.components(separatedBy: " ")[0] }, ["one", "two", "three"]
            )
        }
    }
}

// MARK: - Crafted documents

private extension MergedAttemptOrderTests {
    struct Attempt {
        let name: String
        let number: Int
        /// Of its failure, if it failed.
        let line: Int?

        static func retry(_ number: Int, line: Int? = nil) -> Attempt {
            Attempt(
                name: number == 1 ? "First Run" : "Retry \(number - 1)", number: number, line: line
            )
        }

        static func fixed(_ number: Int, line: Int? = nil) -> Attempt {
            Attempt(name: "Repetition \(number)", number: number, line: line)
        }

        static func plain(at position: Int, line: Int? = nil) -> Attempt {
            Attempt(name: "Repetition \(position)", number: 0, line: line)
        }
    }

    struct Run {
        let step: String
        let fails: Bool

        init(_ step: String, fails: Bool = false) {
            self.step = step
            self.fails = fails
        }
    }

    struct CraftedClient: XCResultToolInvoking {
        let tests: Data
        let activities: Data
        let manifest: Data

        var bundleDescription: String {
            "Crafted.xcresult"
        }

        func run(_ arguments: [String]) throws -> Data {
            let path = try XCTUnwrap(arguments.last)
            try manifest.write(to: URL(fileURLWithPath: path + "/manifest.json"))
            return Data()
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

    func assertSteps(
        attempts: [Attempt], runs: [Run], numbers: [String: Int] = [:], _ expected: [String],
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        XCTAssertEqual(
            try steps(attempts: attempts, runs: runs, numbers: numbers), expected,
            file: file, line: line
        )
    }

    typealias JSON = [String: Any]

    /// The step of each attempt, and the line of its failure.
    ///
    /// - Parameter numbers: Which attempt made the attachment of a run, by the
    ///   step of the run. The others have no attachment.
    func steps(
        attempts: [Attempt], runs: [Run], numbers: [String: Int]
    ) throws -> [String] {
        let testCase = try XCTUnwrap(
            read(attempts: attempts, runs: runs, numbers: numbers)
                .testables.first?.groups.first?.allTestCases.first
        )
        XCTAssertEqual(testCase.iterations.map(\.iterationNumber), attempts.map(\.number))
        return testCase.iterations.map { iteration in
            iteration.activities.map {
                $0.title.replacingOccurrences(
                    of: #"^F\.swift:(\d+): boom$"#, with: "!$1", options: .regularExpression
                )
            }.joined(separator: " ")
        }
    }

    func read(
        attempts: [Attempt], runs: [Run], numbers: [String: Int]
    ) throws -> ParsedRun {
        let repetitions = attempts.map { attempt -> JSON in
            let messages: [JSON] = attempt.line.map { line in
                [[
                    "nodeType": "Failure Message", "name": "boom",
                    "sourceLocation": ["filePath": "/src/F.swift", "lineNumber": line],
                ]]
            } ?? []
            return [
                "nodeType": "Repetition", "name": attempt.name,
                "nodeIdentifier": "\(attempt.number)",
                "result": attempt.line == nil ? "Passed" : "Failed", "children": messages,
            ]
        }
        let test: JSON = [
            "nodeType": "Test Case", "name": "t()", "nodeIdentifier": "S/t()",
            "result": "Failed", "children": repetitions,
        ]
        let bundle: JSON = [
            "nodeType": "Unit test bundle", "name": "B",
            "children": [["nodeType": "Test Suite", "name": "S", "children": [test]]],
        ]
        let testRuns = runs.map { run -> JSON in
            var step: JSON = ["title": run.step, "startTime": 1]
            if numbers[run.step] != nil {
                step["attachments"] = [["uuid": run.step, "name": "a.txt", "timestamp": 1]]
            }
            let failure: JSON = ["title": "boom", "startTime": 2, "isAssociatedWithFailure": true]
            return ["activities": run.fails ? [step, failure] : [step]]
        }
        let client = try CraftedClient(
            tests: JSONSerialization.data(withJSONObject: [
                "devices": [["deviceId": "D"]],
                "testNodes": [["nodeType": "Test Plan", "name": "P", "children": [bundle]]],
            ]),
            activities: JSONSerialization.data(withJSONObject: ["testRuns": testRuns]),
            manifest: JSONSerialization.data(withJSONObject: [["attachments": numbers.map {
                ["exportedFileName": "\($0.key).txt", "repetitionNumber": $0.value]
            }]])
        )
        let faults = FaultCollector()
        let store = ModernPayloadStore(
            client: client, bundleURL: URL(fileURLWithPath: "/Crafted.xcresult"),
            faultCollector: faults
        )
        defer { store.removeTemporaryFiles() }
        let parsed = ModernResultReader(
            client: client, payloadStore: store, faultCollector: faults
        ).read()
        XCTAssertFalse(faults.faults.contains { $0.kind == .missingActivities })
        return try XCTUnwrap(parsed?.runs.first)
    }
}
