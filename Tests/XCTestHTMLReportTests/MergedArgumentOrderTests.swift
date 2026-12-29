//
//  MergedArgumentOrderTests.swift
//
//  Which failure line each run of a test with arguments has in a merged bundle
//  (#649). As in `MergedAttemptOrderTests`, the tests document sorts the runs of
//  an argument by name, and the activities document does not. The names, numbers
//  and orders are those of bundles Xcode 27.1 merged.
//
//  All runs fail with the same text. The number of a run stands for the line it
//  really failed on.
//

import XCTest
@testable import XCTestHTMLReportCore

final class MergedArgumentOrderTests: XCTestCase {
    /// The name of a run that was not repeated is its position among the runs of
    /// its argument, not of the test.
    func testAPlainRunAndARetriedOneOfTwoArguments() throws {
        try assertLines(
            of: [
                "0": [.retry(1, line: 1), .plain(at: 1, line: 9), .retry(2, line: 2)],
                "1": [.retry(1, line: 11), .plain(at: 1, line: 19), .retry(2, line: 12)],
            ],
            runs: [Run("0", 9), Run("0", 1), Run("1", 19), Run("0", 2), Run("1", 11), Run("1", 12)],
            [9: 9, 1: 1, 19: 19, 2: 2, 11: 11, 12: 12]
        )
    }

    /// The URL tells that the retry is the second argument's, so that one's first
    /// run was before it. Else the second and third run could be swapped.
    func testArgumentsWithTheSameDescription() throws {
        try assertLines(
            of: ["same": [
                .retry(1, line: 1), .retry(1, of: 1, line: 11), .plain(at: 4, line: 9),
                .retry(2, of: 1, line: 12),
            ]],
            runs: [1, 11, 12, 9].map { Run("same", $0) },
            [1: 1, 11: 11, 12: 12, 9: 9]
        )
    }

    /// Two retried test runs, the arguments in parallel. Runs with the same name
    /// keep their order, whatever their argument.
    func testTheNumbersOfTheAttachmentsTell() throws {
        try assertLines(
            of: ["same": [
                .retry(1, line: 1), .retry(1, of: 1, line: 11),
                .retry(1, of: 1, line: 31), .retry(1, line: 21),
                .retry(2, of: 1, line: 12), .retry(2, line: 2),
                .retry(2, line: 22), .retry(2, of: 1, line: 32),
            ]],
            runs: [
                Run("same", 1, number: 1), Run("same", 11, number: 1),
                Run("same", 12, number: 2), Run("same", 2, number: 2),
                Run("same", 31, number: 1), Run("same", 21, number: 1),
                Run("same", 22, number: 2), Run("same", 32, number: 2),
            ],
            [1: 1, 11: 11, 12: 12, 2: 2, 31: 31, 21: 21, 22: 22, 32: 32]
        )
    }

    /// The retried test run can have begun before or after the other, so no new
    /// order is made up.
    func testRunsThatNothingTellsApartKeepTheLinesTheyHad() throws {
        try assertLines(
            of: ["0": [.retry(1, line: 1), .fixed(1, line: 5), .retry(2, line: 2)]],
            runs: [Run("0", 1), Run("0", 2), Run("0", 5)],
            [1: 1, 2: 5, 5: 2]
        )
    }

    /// Only the plain run is certain. The run that had its line takes one that is
    /// left. No failure is lost or listed twice.
    func testOnlyCertainRunsMove() throws {
        try assertLines(
            of: ["0": [
                .retry(1, line: 1), .plain(at: 1, line: 9), .fixed(1, line: 5), .retry(2, line: 2),
            ]],
            runs: [Run("0", 9), Run("0", 1), Run("0", 5), Run("0", 2)],
            [9: 9, 1: 1, 5: 5, 2: 2]
        )
    }

    /// Two fixed test runs and a plain one. The third run is the plain one, so the
    /// fourth and fifth are the second attempts, in their order. By the texts alone
    /// they could be either (#650).
    func testRunsThatCannotBeTheirAttemptsAreExchanged() throws {
        try assertLines(
            of: ["0": [
                .fixed(1, line: 1), .fixed(1, line: 11), .fixed(2, line: 2), .fixed(2, line: 12),
                .plain(at: 3, line: 9), .fixed(3, line: 3),
            ]],
            runs: [1, 11, 9, 2, 12, 3].map { Run("0", $0) },
            [1: 1, 11: 11, 9: 9, 2: 2, 12: 12, 3: 3]
        )
    }

    /// Two test runs with so many attempts can be mixed in too many ways to look
    /// at. The name of the plain run still tells its position (#651).
    func testThePlainRunIsCertainAmongManyAttempts() throws {
        let count = 110
        let attempts: [Attempt] = [.retry(1, line: 1), .plain(at: 1, line: 2)]
            + (1 ... count).map { .fixed($0, line: $0 + 2) }
            + (2 ... count).map { .retry($0, line: $0 + count + 1) }
        let lines = Array(1 ... attempts.count)
        try assertLines(
            of: ["0": attempts],
            runs: ([2, 1] + lines.dropFirst(2)).map { Run("0", $0) },
            Dictionary(uniqueKeysWithValues: zip(lines, lines))
        )
    }

    /// Documents that contradict each other are read as before.
    func testRunsThatFitNoOrderKeepTheLinesTheyHad() throws {
        for attempts: [Attempt] in [
            // There is no fourth run.
            [.retry(1, line: 1), .plain(at: 4, line: 2), .retry(2, line: 3)],
            // The second attempt is missing.
            [.retry(1, line: 1), .fixed(1, line: 2), .retry(3, line: 3)],
        ] {
            try assertLines(
                of: ["0": attempts], runs: [1, 2, 3].map { Run("0", $0) }, [1: 1, 2: 2, 3: 3]
            )
        }
    }

    // MARK: Crafted documents

    private struct Attempt {
        let name: String
        let number: Int
        /// Which of the arguments with the same description it is of.
        let duplicate: Int
        let line: Int

        static func retry(_ number: Int, of duplicate: Int = 0, line: Int) -> Attempt {
            Attempt(
                name: number == 1 ? "First Run" : "Retry \(number - 1)", number: number,
                duplicate: duplicate, line: line
            )
        }

        static func fixed(_ number: Int, line: Int) -> Attempt {
            Attempt(name: "Repetition \(number)", number: number, duplicate: 0, line: line)
        }

        static func plain(at position: Int, line: Int) -> Attempt {
            Attempt(name: "Repetition \(position)", number: 0, duplicate: 0, line: line)
        }
    }

    private struct Run {
        let argument: String
        let line: Int
        /// Which attempt made its attachment. Without it, it has none.
        let number: Int?

        init(_ argument: String, _ line: Int, number: Int? = nil) {
            self.argument = argument
            self.line = line
            self.number = number
        }
    }

    private struct CraftedClient: XCResultToolInvoking {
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

    private typealias JSON = [String: Any]

    /// Which of the crafted URLs have the number of the attempt.
    private var attemptInURL = AttemptInURL.never

    private func node(_ argument: String, _ attempts: [Attempt]) -> JSON {
        let repetitions = attempts.enumerated().map { position, attempt -> JSON in
            let query = "?args=\(argument)"
                + (attempt.duplicate == 0 ? "" : "&disc=\(attempt.duplicate)")
            return [
                "nodeType": "Repetition", "name": attempt.name,
                "nodeIdentifier": "\(attempt.number)",
                "nodeIdentifierURL": "test://com.apple.xcode/P/T/S/t(n:)"
                    + attemptInURL.adding(max(1, attempt.number), to: query, at: position),
                "result": "Failed",
                "children": [[
                    "nodeType": "Failure Message", "name": "boom",
                    "sourceLocation": ["filePath": "/src/F.swift", "lineNumber": attempt.line],
                ]],
            ]
        }
        return [
            "nodeType": "Arguments", "name": argument, "result": "Failed", "children": repetitions,
        ]
    }

    /// - Parameter expected: The line the report gives each run, by the one it
    ///   really failed on.
    private func assertLines(
        of attempts: [String: [Attempt]], runs: [Run], _ expected: [Int: Int],
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        for attemptInURL in AttemptInURL.allCases {
            self.attemptInURL = attemptInURL
            try assertLinesOnce(of: attempts, runs: runs, expected, file: file, line: line)
        }
    }

    private func assertLinesOnce(
        of attempts: [String: [Attempt]], runs: [Run], _ expected: [Int: Int],
        file: StaticString, line: UInt
    ) throws {
        let test: JSON = [
            "nodeType": "Test Case", "name": "t(n:)", "nodeIdentifier": "S/t(n:)",
            "result": "Failed",
            "children": attempts.sorted { $0.key < $1.key }.map { node($0.key, $0.value) },
        ]
        let bundle: JSON = [
            "nodeType": "Unit test bundle", "name": "B",
            "children": [["nodeType": "Test Suite", "name": "S", "children": [test]]],
        ]
        let testRuns = runs.map { run -> JSON in
            var step: JSON = ["title": "\(run.line)", "startTime": 1]
            if run.number != nil {
                step["attachments"] = [["uuid": "\(run.line)", "name": "a.txt", "timestamp": 1]]
            }
            let failure: JSON = ["title": "boom", "startTime": 2, "isAssociatedWithFailure": true]
            return ["arguments": [["value": run.argument]], "activities": [step, failure]]
        }
        let client = try CraftedClient(
            tests: JSONSerialization.data(withJSONObject: [
                "devices": [["deviceId": "D"]],
                "testNodes": [["nodeType": "Test Plan", "name": "P", "children": [bundle]]],
            ]),
            activities: JSONSerialization.data(withJSONObject: ["testRuns": testRuns]),
            manifest: JSONSerialization
                .data(withJSONObject: [["attachments": runs.compactMap { run in
                    run.number
                        .map { ["exportedFileName": "\(run.line).txt", "repetitionNumber": $0] }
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
        let testCase = try XCTUnwrap(
            parsed?.runs.first?.testables.first?.groups.first?.allTestCases.first,
            file: file, line: line
        )
        XCTAssertFalse(
            faults.faults.contains { $0.kind == .missingActivities }, file: file, line: line
        )
        // Each run is an iteration, and those are sorted by number.
        XCTAssertEqual(
            testCase.iterations.map { $0.activities.map(\.title).joined(separator: " ") }.sorted(),
            runs.map { "\($0.line) F.swift:\(expected[$0.line] ?? 0): boom" }.sorted(),
            "attempt in URL: \(attemptInURL)", file: file, line: line
        )
    }
}
