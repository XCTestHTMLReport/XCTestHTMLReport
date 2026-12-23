//
//  SuiteDurationTests.swift
//
//  A suite row's duration (#537). The modern format records none, so the
//  modern reader adds up the suite's tests — which is the number legacy has
//  always shown. Pinned on a crafted document for the shapes no fixture has,
//  and against the legacy reader on the real ones.
//

import XCTest
@testable import XCTestHTMLReportCore

final class SuiteDurationTests: XCTestCase {
    private struct CraftedClient: XCResultToolInvoking {
        let testsJSON: String

        var bundleDescription: String {
            "Crafted.xcresult"
        }

        func run(_: [String]) throws -> Data {
            Data()
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            let payload = arguments.contains("activities") ? #"{"testRuns":[{},{}]}"# : testsJSON
            return try JSONDecoder().decode(type, from: Data(payload.utf8))
        }
    }

    /// `Outer` holds a plain test (0.5s), a test with no recorded duration, a
    /// repeated test and a nested suite. The repeated test's own node says 9s
    /// so that reading it, rather than adding its repetitions (0.25s + 0.75s),
    /// gives a different answer.
    private static let nestedSuites = #"""
    {"devices":[{"deviceId":"D","deviceName":"iPhone","modelName":"iPhone","osVersion":"1.0"}],
     "testNodes":[{"nodeType":"Test Plan","name":"P","children":[
       {"nodeType":"Unit test bundle","name":"B","children":[
         {"nodeType":"Test Suite","name":"Outer","children":[
           {"nodeType":"Test Case","name":"plain()","nodeIdentifier":"Outer/plain()",
            "result":"Passed","durationInSeconds":0.5},
           {"nodeType":"Test Case","name":"untimed()","nodeIdentifier":"Outer/untimed()",
            "result":"Passed"},
           {"nodeType":"Test Case","name":"repeated()","nodeIdentifier":"Outer/repeated()",
            "result":"Passed","durationInSeconds":9,"children":[
              {"nodeType":"Repetition","nodeIdentifier":"1","result":"Failed",
               "durationInSeconds":0.25},
              {"nodeType":"Repetition","nodeIdentifier":"2","result":"Passed",
               "durationInSeconds":0.75}]},
           {"nodeType":"Test Suite","name":"Inner","children":[
             {"nodeType":"Test Case","name":"deep()","nodeIdentifier":"Inner/deep()",
              "result":"Passed","durationInSeconds":2}]}]}]}]}]}
    """#

    func testASuiteLastsAsLongAsTheTestsInIt() throws {
        let reader = ModernResultReader(
            client: CraftedClient(testsJSON: Self.nestedSuites),
            payloadStore: nil,
            faultCollector: FaultCollector()
        )
        let parsed = try XCTUnwrap(reader.read())
        let outer = try XCTUnwrap(parsed.runs.first?.testables.first?.groups.first)
        let inner = try XCTUnwrap(outer.children.compactMap { node -> ParsedGroup? in
            guard case let .group(group) = node else {
                return nil
            }
            return group
        }.first)

        XCTAssertEqual(inner.duration, 2, accuracy: 0.0001)
        XCTAssertEqual(outer.duration, 3.5, accuracy: 0.0001)
    }
}

extension DifferentialTests {
    /// Every suite's duration, compared across the two readers on the model:
    /// tighter than the rendered comparison, which allows one display step.
    ///
    /// The one suite holding #477's test is left out: its total inherits that
    /// test's divergence. The rest are bounded per execution for the reason
    /// `repetitionDurationTolerancePerIteration` gives — a suite's total is a
    /// sum of the same independently measured repetitions.
    func testSuiteDurationsAgreeAcrossBackends() throws {
        try requireBothBackends()
        for fixture in Self.fixtures {
            let legacy = try suites(in: summary(fixture, .legacy), fixture)
            let modern = try suites(in: summary(fixture, .modern), fixture)
            XCTAssertFalse(modern.isEmpty, "\(fixture): no suites to compare")

            for (identifier, modernSuite) in modern {
                let legacySuite = try XCTUnwrap(
                    legacy[identifier], "\(fixture): legacy has no suite \(identifier)"
                )
                XCTAssertGreaterThan(
                    legacySuite.duration, 0, "\(fixture): \(identifier) compares nothing"
                )
                XCTAssertEqual(
                    legacySuite.duration, modernSuite.duration,
                    accuracy: Self.repetitionDurationTolerancePerIteration
                        * Double(modernSuite.executionCount),
                    "\(fixture): \(identifier)'s duration differs between backends"
                )
            }
        }
    }

    /// Fails, rather than comparing only one of them, if two suites share an
    /// identifier: a fixture with several runs needs the run in the key.
    private func suites(in summary: Summary, _ fixture: String) -> [String: TestGroup] {
        func walk(_ test: Test) -> [TestGroup] {
            guard let group = test as? TestGroup else {
                return []
            }
            return [group] + group.subTests.flatMap(walk)
        }
        let comparable = summary.runs
            .flatMap(\.testSummaries)
            .flatMap(\.tests)
            .flatMap(walk)
            .filter { group in
                !group.descendantSubTests.contains {
                    $0.identifier.hasPrefix(Self.divergentDurationIdentifier)
                }
            }
        let keyed = Dictionary(
            comparable.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first }
        )
        XCTAssertEqual(
            keyed.count, comparable.count, "\(fixture): two suites share an identifier"
        )
        return keyed
    }
}
