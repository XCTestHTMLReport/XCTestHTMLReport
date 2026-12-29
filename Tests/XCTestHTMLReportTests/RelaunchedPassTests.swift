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

    /// Nothing shows that `FPP` went on after a pass, so these are the attempts of
    /// `FP` and `FFP`, and `a()` stays mixed although its second run failed. That is
    /// the price of the test below.
    func testAFailureStaysHiddenIfNoTestTells() throws {
        let relaunched = ["a()": "FPP", "b()": "FFP"]
        let failed = ["a()": "FF", "b()": "FP"]
        for runs in [[relaunched, failed], [failed, relaunched]] {
            XCTAssertEqual(try read(runs)["a()"]?.status, .mixed, "\(runs)")
        }
    }

    /// Merges without relaunch in which each test that was in both runs has three
    /// attempts: a rerun of the tests that failed at first, and two runs of a
    /// flaky test beside a broken one.
    func testARescuedTestStaysMixedInASmallMergeWithoutRelaunch() throws {
        let merges: [(runs: [[String: String]], broken: String?)] = [
            ([["a()": "FFP", "b()": "FFP", "c()": "P"], ["a()": "FP", "b()": "P"]], nil),
            ([["b()": "FFF", "a()": "FP"], ["b()": "FFF", "a()": "FFP"]], "b()"),
            ([
                ["t(v:)/1": "FFP", "u(v:)/1": "FFP", "c()": "P"],
                ["t(v:)/1": "FP", "u(v:)/1": "P"],
            ], nil),
            ([
                ["u(v:)/1": "FFF", "t(v:)/1": "FP"], ["u(v:)/1": "FFF", "t(v:)/1": "FFP"],
            ], "u(v:)"),
        ]
        for (runs, broken) in merges {
            for runs in [runs, runs.reversed()] {
                for (name, test) in try read(runs) where name != "c()" {
                    XCTAssertEqual(
                        test.status, name == broken ? .failure : .mixed, "\(name) \(runs)"
                    )
                }
            }
        }
    }

    /// Each target, configuration and device goes on until none of its own tests
    /// fails. A pass that was not repeated in another says nothing: `c()` tells.
    func testAnotherPlaceDoesNotHideAFailedRun() throws {
        let relaunched = ["A:a()": "FFP", "A:b()": "FPP", "A:c()": "PPP", "B:b()": "P"]
        let failed = ["A:a()": "P", "A:b()": "FF", "A:c()": "P", "B:b()": "P"]
        for place in Place.allCases {
            for runs in [[relaunched, failed], [failed, relaunched]] {
                let tests = try read(runs, in: place)
                let name = place == .configuration ? "b()" : "A:b()"
                XCTAssertEqual(tests[name]?.status, .failure, "\(place) \(runs)")
            }
        }
    }

    func testARelaunchChangesNoTestOfAnotherPlace() throws {
        let relaunched = ["A:a()": "FFP", "A:c()": "PPP", "B:b()": "FP"]
        let retried = ["A:a()": "P", "A:c()": "P", "B:b()": "FFP"]
        for place in Place.allCases {
            for runs in [[relaunched, retried], [retried, relaunched]] {
                let tests = try read(runs, in: place)
                let name = place == .configuration ? "b()" : "B:b()"
                XCTAssertEqual(tests[name]?.status, .mixed, "\(place) \(runs)")
            }
        }
    }

    /// Xcode 27.1 also retries a Swift Testing test that passed with a warning,
    /// without relaunch. `M` has several, which are one node.
    func testARetriedWarningIsNoRelaunch() throws {
        for warned in ["warns()", "w(v:)/1"] {
            for attempts in ["WWW", "MMM", "WP", "FWP"] {
                let first = [
                    warned: attempts, "flaky()": "FFP", "testFlaky()": "FFP", "t(v:)/1": "FFP",
                ]
                let second = [
                    warned: attempts, "flaky()": "FP", "testFlaky()": "FP", "t(v:)/1": "FP",
                ]
                let withoutWarning = second.filter { $0.key != warned }
                for runs in [[first, second], [second, first], [first, withoutWarning]] {
                    let tests = try read(runs)
                    for name in ["flaky()", "testFlaky()", "t(v:)"] {
                        XCTAssertEqual(tests[name]?.status, .mixed, "\(name) \(runs)")
                    }
                }
            }
        }
    }

    /// The passes of the warned test were repeated in one run, so they do not make
    /// up for its failure in the other. That says nothing about the other tests, nor
    /// about the other arguments.
    func testARetriedWarningHidesNoFailedRunOfTheSameTest() throws {
        for (warned, attempts) in [
            ("warns()", "WWW"), ("w(v:)/1", "WWW"), ("w(v:)/1", "MMM"), ("w(v:)/1", "FWWW"),
        ] {
            let name = warned.components(separatedBy: "/")[0]
            let first = [warned: attempts, "flaky()": "FFP", "w(v:)/2": "FFP"]
            let second = [warned: "FF", "flaky()": "FP", "w(v:)/2": "FP"]
            for runs in [[first, second], [second, first]] {
                let tests = try read(runs)
                let test = try XCTUnwrap(tests[name])
                XCTAssertEqual(test.status, .failure, "\(runs)")
                XCTAssertEqual(standing(in: test), [2], "\(runs)")
                let others = test.standingFailures.filter {
                    test.iterations[$0].argumentsID != test.iterations.first?.argumentsID
                }
                XCTAssertTrue(others.isEmpty, "\(runs)")
                XCTAssertEqual(tests["flaky()"]?.status, .mixed, "\(runs)")
            }
        }
    }

    /// `FWP` and `FF` are the attempts of `FW` and `FFP`, in which no pass was
    /// repeated, so the failed run stays hidden.
    func testARetriedWarningHidesAFailedRunIfItDoesNotShow() throws {
        for warned in ["warns()", "w(v:)/1"] {
            for runs in [[[warned: "FWP"], [warned: "FF"]], [[warned: "FF"], [warned: "FWP"]]] {
                XCTAssertEqual(try read(runs).values.map(\.status), [.mixed], "\(runs)")
            }
        }
    }

    /// Xcode 27.3 does not retry a warning, and nothing here shows that a pass was
    /// repeated.
    func testAWarnedTestThatWasRescuedStaysMixed() throws {
        for warned in ["warns()", "w(v:)/1"] {
            let runs = [[warned: "FFW"], [warned: "FW"], [warned: "W"]]
            for runs in [runs, runs.reversed(), [runs[0]]] {
                for (name, test) in try read(runs) {
                    XCTAssertEqual(test.status, .mixed, "\(name) \(runs)")
                }
            }
        }
    }

    /// Another test shows the relaunch.
    func testAWarningHidesNoRelaunch() throws {
        let relaunched = ["warns()": "WWW", "a()": "PPP", "b()": "FFP"]
        let failed = ["warns()": "W", "a()": "FF", "b()": "P"]
        for runs in [[relaunched, failed], [failed, relaunched]] {
            XCTAssertEqual(try read(runs)["a()"]?.status, .failure, "\(runs)")
        }
    }

    /// Xcode retries no test for a runtime issue of the system or an XCTest warning,
    /// which have the same kind of node. So a repeated pass with one is a relaunch.
    func testARuntimeIssueHidesNoRelaunch() throws {
        let relaunched = ["testA()": "FRR", "testB()": "RRR", "testC()": "FFR"]
        let failed = ["testA()": "FF", "testB()": "R", "testC()": "R"]
        for runs in [[relaunched, failed], [failed, relaunched]] {
            let tests = try read(runs)
            XCTAssertEqual(tests["testA()"]?.status, .failure, "\(runs)")
            XCTAssertEqual(tests["testB()"]?.status, .success, "\(runs)")
            XCTAssertEqual(tests["testC()"]?.status, .mixed, "\(runs)")
        }
    }

    /// In a run that is not merged, the order of the attempts is known.
    func testASingleRunCountsTheFailuresItAlwaysDid() throws {
        let expected = [
            "FFS": [1, 2], "FFK": [1, 2], "FFFS": [1, 2, 3], "PFF": [2, 3], "FFP": [],
        ]
        for (attempts, numbers) in expected {
            for name in ["a()", "t(v:)/1"] {
                let runs = [[name: attempts, "c()": "PPP"]]
                let test = try XCTUnwrap(
                    read(runs)[name.components(separatedBy: "/")[0]]
                )
                XCTAssertEqual(standing(in: test), numbers, "\(name) \(attempts)")

                // As the legacy reader has it, which knows of no relaunch.
                let same = ParsedTestCase(
                    name: test.name, identifier: test.identifier, arguments: [],
                    executionCount: attempts.count, iterations: test.iterations
                )
                XCTAssertEqual(standing(in: same), numbers, "\(name) \(attempts)")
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
    /// each test, or `test/argument`.
    ///
    /// With a `place` the names start with `A:` or `B:`, which is where the test
    /// ran. Those of the result do too, except for configurations, which share a test.
    private func read(
        _ runs: [[String: String]],
        in place: Place? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> [String: ParsedTestCase] {
        let document = MergedDocument(runs: runs, place: place)
        let client = try CraftedClient(
            tests: JSONSerialization.data(withJSONObject: document.json),
            activities: JSONSerialization.data(withJSONObject: ["testRuns": [JSON]()])
        )
        let parsed = try XCTUnwrap(ModernResultReader(
            client: client, payloadStore: nil, faultCollector: FaultCollector()
        ).read(), file: file, line: line)
        var tests: [String: ParsedTestCase] = [:]
        for run in parsed.runs {
            for testable in run.testables {
                for test in testable.groups.flatMap(\.allTestCases) {
                    switch place {
                    case .target: tests["\(testable.targetName):\(test.name)"] = test
                    case .device: tests["\(run.destination.deviceIdentifier):\(test.name)"] = test
                    case .configuration, nil: tests[test.name] = test
                    }
                }
            }
        }
        let expected = Set(runs.flatMap(\.keys).map { key in
            let test = key.components(separatedBy: "/")[0]
            return place == .configuration ? String(test.dropFirst(2)) : test
        })
        XCTAssertEqual(Set(tests.keys), expected, file: file, line: line)
        return tests
    }
}

private typealias JSON = [String: Any]

/// What a relaunch is limited to.
private enum Place: CaseIterable {
    case target, configuration, device
}

/// The tests document of a merged bundle. It lists the runs by name, those with one
/// name in the order of the merge.
private struct MergedDocument {
    // MARK: Internal

    let runs: [[String: String]]
    let place: Place?

    var json: JSON {
        let names = Set(runs.flatMap(\.keys))
        let places = place == nil ? [""] : ["A", "B"]
        let bundles = place == .target
            ? places.map { place in bundle(place, names.filter { $0.hasPrefix(place) }) }
            : [bundle("T", names)]
        return [
            "devices": (place == .device ? places : ["D"]).map { ["deviceId": $0] },
            "testNodes": [["nodeType": "Test Plan", "name": "P", "children": bundles]],
        ]
    }

    // MARK: Private

    private func bundle(_ name: String, _ names: Set<String>) -> JSON {
        let tests = Dictionary(grouping: names.sorted()) { name -> String in
            let test = name.components(separatedBy: "/")[0]
            return place == nil ? test : String(test.dropFirst(2))
        }
        let nodes = tests.sorted { $0.key < $1.key }.map { test, names -> JSON in
            [
                "nodeType": "Test Case", "name": test, "nodeIdentifier": "S/\(test)",
                "result": "Passed", "children": children(names),
            ]
        }
        let suite: JSON = ["nodeType": "Test Suite", "name": "S", "children": nodes]
        return ["nodeType": "Unit test bundle", "name": name, "children": [suite]]
    }

    /// What is under a test: its attempts, in each configuration or on each device.
    private func children(_ names: [String]) -> [JSON] {
        guard place == .configuration || place == .device else {
            return names.flatMap(attempts)
        }
        return names.map { name in
            [
                "nodeType": place == .device ? "Device" : "Test Plan Configuration",
                "name": String(name.prefix(1)), "nodeIdentifier": String(name.prefix(1)),
                "children": attempts(name),
            ]
        }
    }

    private func attempts(_ name: String) -> [JSON] {
        let isArgument = name.contains("/")
        let nodes = repetitions(of: runs.compactMap { $0[name] }, isArgument: isArgument)
        return isArgument ? [["nodeType": "Arguments", "name": name, "children": nodes]] : nodes
    }

    /// `F` is a failure, `X` a crash, whose message has no location, `S` a skip and
    /// `K` a known issue. `W` is a pass with a warning, `M` one with several,
    /// and `R` one with a runtime issue of the system.
    private func repetitions(of runs: [String], isArgument: Bool) -> [JSON] {
        let attempts = runs.enumerated().flatMap { position, run in
            run.enumerated().map { index, letter -> JSON in
                // A test that ran once is named by its position. An argument is not,
                // if another one was repeated.
                let isRepeated = isArgument || run.count > 1
                let name = index == 0 ? "First Run" : "Retry \(index)"
                let hasFailed = "FX".contains(letter)
                let warnings: [Character: String] = [
                    "W": "Issue recorded: soft", "M": "Multiple Runtime Warnings",
                    "R": "Publishing changes from background threads is not allowed",
                ]
                let results: [Character: String] = [
                    "P": "Passed", "W": "Passed", "M": "Passed", "R": "Passed",
                    "S": "Skipped", "K": "Expected Failure",
                ]
                let message: JSON = [
                    "nodeType": "Failure Message",
                    "name": letter == "X" ? "Crash: xctest" : "T.swift:1: boom",
                ]
                return [
                    "nodeType": "Repetition",
                    "name": isRepeated ? name : "Repetition \(position + 1)",
                    "nodeIdentifier": isRepeated ? "\(index + 1)" : "0",
                    "result": results[letter] ?? "Failed",
                    "children": hasFailed ? [message] : warnings[letter].map {
                        [["nodeType": "Runtime Warning", "name": $0]]
                    } ?? [],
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
