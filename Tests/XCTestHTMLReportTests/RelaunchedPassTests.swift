//
//  RelaunchedPassTests.swift
//
//  `-test-repetition-relaunch-enabled YES` runs every test again until none
//  fails, those that passed too. In a merged bundle those passes must not make
//  up for a failure of another run (#685).
//

import XCTest
@testable import XCTestHTMLReportCore

final class RelaunchedPassTests: XCTestCase {
    // MARK: Internal

    func testARepeatedPassOfAnArgumentHidesNoFailedRun() throws {
        let relaunched = ["t(v:)/1": "PPP", "t(v:)/2": "FFP"]
        for failed in [["t(v:)/1": "FF", "t(v:)/2": "P"], ["t(v:)/1": "FF", "t(v:)/2": "PP"]] {
            for runs in [[relaunched, failed], [failed, relaunched]] {
                let test = try XCTUnwrap(read(runs)["t(v:)"])
                XCTAssertEqual(test.status, .failure, "\(runs)")
                XCTAssertEqual(standing(in: test), [2], "\(runs)")
            }
        }
    }

    /// Nothing is retried after a crash. In the second attempt it can also take the
    /// first from the bundle, which then has the crash alone.
    func testARepeatedPassOfAnArgumentHidesNoCrash() throws {
        let relaunched = ["t(v:)/1": "PPP", "t(v:)/2": "FFP"]
        let crashed = ["t(v:)/1": "X"]
        for runs in [[relaunched, crashed], [crashed, relaunched]] {
            let test = try XCTUnwrap(read(runs)["t(v:)"])
            XCTAssertEqual(test.status, .failure, "\(runs)")
            XCTAssertEqual(standing(in: test), [1], "\(runs)")
        }
    }

    func testARepeatedPassOfATestWithoutArgumentsHidesNoFailedRun() throws {
        let relaunched = ["a()": "PPP", "b()": "FFP"]
        let failed = ["a()": "FF", "b()": "P"]
        for runs in [[relaunched, failed], [failed, relaunched]] {
            let tests = try read(runs)
            XCTAssertEqual(tests["a()"]?.status, .failure)
            XCTAssertEqual(try standing(in: XCTUnwrap(tests["a()"])), [2])
            XCTAssertEqual(tests["b()"]?.status, .mixed, "rescued in its only repeated run")
        }
    }

    /// `FPP` and `FF` list the same attempts as `FP` and `FFP`. The other tests of
    /// the bundle say which it is.
    func testTheOtherTestsTellWhetherPassesWereRepeated() throws {
        let relaunched = ["a()": "FPP", "b()": "FFP", "c()": "PPP"]
        let failed = ["a()": "FF", "b()": "P", "c()": "P"]
        for runs in [[relaunched, failed], [failed, relaunched]] {
            XCTAssertEqual(try read(runs)["a()"]?.status, .failure)
        }
        let retried = [
            ["a()": "FP", "b()": "FFP", "c()": "P"], ["a()": "FFP", "b()": "P", "c()": "P"],
        ]
        for runs in [retried, retried.reversed()] {
            let tests = try read(runs)
            XCTAssertEqual(tests["a()"]?.status, .mixed)
            XCTAssertEqual(tests["b()"]?.status, .mixed)
            XCTAssertEqual(tests["c()"]?.status, .success)
        }
    }

    /// Every test of the bundle was run three times, so the run that passed can
    /// have gone on. A test that only one of the runs had proves nothing.
    func testAFailureCountsIfNoTestTells() throws {
        let relaunched = ["a()": "FPP", "b()": "FFP"]
        for others in [[:], ["c()": "P"]] {
            let failed = ["a()": "FF", "b()": "FP"].merging(others) { $1 }
            for runs in [[relaunched, failed], [failed, relaunched]] {
                XCTAssertEqual(try read(runs)["a()"]?.status, .failure, "\(runs)")
            }
        }
    }

    /// All tests were retried in one of the runs, and each passed at once in the
    /// other.
    func testAPlainRetryStaysMixedIfNoTestTells() throws {
        for runs in [[["a()": "FP", "b()": "P"], ["a()": "P", "b()": "FP"]]] {
            for (name, test) in try read(runs) {
                XCTAssertEqual(test.status, .mixed, name)
            }
        }
    }

    func testARescuedTestStaysMixed() throws {
        let relaunched = [
            "a()": "FPP", "b()": "FFP", "c()": "PPP", "t(v:)/1": "PPP", "t(v:)/2": "FPP",
        ]
        let retried = ["a()": "FP", "b()": "FFP", "c()": "P", "t(v:)/1": "P", "t(v:)/2": "FP"]
        // Every first failure was retried, so the pass is that of another run.
        let passed = relaunched.mapValues { _ in "P" }
        for runs in [
            [relaunched], [retried], [relaunched, relaunched], [retried, retried],
            [relaunched, passed], [passed, relaunched], [retried, passed],
        ] {
            let tests = try read(runs)
            for name in ["a()", "b()", "t(v:)"] {
                XCTAssertEqual(tests[name]?.status, .mixed, "\(name) \(runs)")
            }
            XCTAssertEqual(tests["c()"]?.status, .success, "\(runs)")
        }
    }

    // MARK: Private

    private typealias JSON = [String: Any]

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

    /// The numbers of the attempts that count as failures, of the first argument.
    private func standing(in test: ParsedTestCase) -> [Int?] {
        test.standingFailures.sorted().map { test.iterations[$0] }
            .filter { $0.argumentsID == test.iterations.first?.argumentsID }
            .map(\.iterationNumber)
    }

    /// Reads a bundle of these runs with `-retry-tests-on-failure`: the attempts of
    /// each test, or `test/argument`. The document lists the runs of a merged
    /// bundle by name, those with one name in the order of the merge.
    private func read(_ runs: [[String: String]]) throws -> [String: ParsedTestCase] {
        let names = Set(runs.flatMap(\.keys)).sorted()
        let tests = Dictionary(grouping: names) { $0.components(separatedBy: "/")[0] }
        let nodes = tests.sorted { $0.key < $1.key }.map { name, parts -> JSON in
            let hasArguments = parts != [name]
            let children = parts.flatMap { part -> [JSON] in
                let nodes = repetitions(of: runs.compactMap { $0[part] }, isArgument: hasArguments)
                return hasArguments
                    ? [["nodeType": "Arguments", "name": part, "children": nodes]] : nodes
            }
            return [
                "nodeType": "Test Case", "name": name, "nodeIdentifier": "S/\(name)",
                "result": "Passed", "children": children,
            ]
        }
        let suite: JSON = ["nodeType": "Test Suite", "name": "S", "children": nodes]
        let bundle: JSON = ["nodeType": "Unit test bundle", "name": "B", "children": [suite]]
        let client = try CraftedClient(
            tests: JSONSerialization.data(withJSONObject: [
                "devices": [["deviceId": "D"]],
                "testNodes": [["nodeType": "Test Plan", "name": "P", "children": [bundle]]],
            ]),
            activities: JSONSerialization.data(withJSONObject: ["testRuns": [JSON]()])
        )
        let parsed = ModernResultReader(
            client: client, payloadStore: nil, faultCollector: FaultCollector()
        ).read()
        let group = try XCTUnwrap(parsed?.runs.first?.testables.first?.groups.first)
        return Dictionary(uniqueKeysWithValues: group.allTestCases.map { ($0.name, $0) })
    }

    /// `F` is a failure, `X` a crash, whose message has no location.
    private func repetitions(of runs: [String], isArgument: Bool) -> [JSON] {
        let attempts = runs.enumerated().flatMap { position, run in
            run.enumerated().map { index, letter -> JSON in
                // A test that ran once is named by its position. An argument is not,
                // if another one was repeated.
                let isRepeated = isArgument || run.count > 1
                let name = index == 0 ? "First Run" : "Retry \(index)"
                let hasFailed = letter != "P"
                let message: JSON = [
                    "nodeType": "Failure Message",
                    "name": letter == "X" ? "Crash: xctest" : "T.swift:1: boom",
                ]
                return [
                    "nodeType": "Repetition",
                    "name": isRepeated ? name : "Repetition \(position + 1)",
                    "nodeIdentifier": isRepeated ? "\(index + 1)" : "0",
                    "result": hasFailed ? "Failed" : "Passed",
                    "children": hasFailed ? [message] : [],
                ]
            }
        }
        // The names are single digits, so this order is that of the document.
        return attempts.enumerated().sorted {
            let names = [$0, $1].map { $0.element["name"] as? String ?? "" }
            return (names[0], $0.offset) < (names[1], $1.offset)
        }
        .map(\.element)
    }
}
