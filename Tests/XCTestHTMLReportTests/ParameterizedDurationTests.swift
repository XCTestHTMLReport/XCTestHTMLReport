//
//  ParameterizedDurationTests.swift
//
//  How long a parameterized Swift Testing test took (#477): all its argument
//  runs together, as the legacy reader has always counted them. The modern
//  format states the average on the test's own node, so every document here
//  gives its arguments clearly different durations and the node their average,
//  and reading the node gives a clearly different answer.
//

import XCTest
@testable import XCTestHTMLReportCore

final class ParameterizedDurationTests: XCTestCase {
    private struct CraftedClient: XCResultToolInvoking {
        let testsJSON: String

        var bundleDescription: String {
            "Crafted.xcresult"
        }

        func run(_: [String]) throws -> Data {
            Data()
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            let payload = arguments.contains("activities") ? #"{"testRuns":[{}]}"# : testsJSON
            return try JSONDecoder().decode(type, from: Data(payload.utf8))
        }
    }

    /// One suite holding one test, whose node says `average` and holds
    /// `children`. Answers the suite, and the duration of the test in it.
    private func read(
        average: Double, children: String
    ) throws -> (suite: ParsedGroup, test: TimeInterval) {
        let document = #"""
        {"devices":[{"deviceId":"D","deviceName":"iPhone","modelName":"iPhone","osVersion":"1.0"}],
         "testNodes":[{"nodeType":"Test Plan","name":"P","children":[
           {"nodeType":"Unit test bundle","name":"B","children":[
             {"nodeType":"Test Suite","name":"S","children":[
               {"nodeType":"Test Case","name":"t(ms:)","nodeIdentifier":"S/t(ms:)",
                "result":"Passed","durationInSeconds":\#(average),
                "children":[\#(children)]}]}]}]}]}
        """#
        let reader = ModernResultReader(
            client: CraftedClient(testsJSON: document),
            payloadStore: nil,
            faultCollector: FaultCollector()
        )
        let parsed = try XCTUnwrap(reader.read())
        let suite = try XCTUnwrap(parsed.runs.first?.testables.first?.groups.first)
        let testCase = try XCTUnwrap(suite.children.compactMap { node -> ParsedTestCase? in
            guard case let .testCase(testCase) = node else {
                return nil
            }
            return testCase
        }.first)
        return (suite, testCase.iterations.reduce(0) { $0 + $1.duration })
    }

    func testArgumentRunsAddUp() throws {
        let (suite, test) = try read(average: 0.375, children: #"""
        {"nodeType":"Arguments","name":"100","result":"Passed","durationInSeconds":0.125},
        {"nodeType":"Arguments","name":"300","result":"Passed","durationInSeconds":0.25},
        {"nodeType":"Arguments","name":"700","result":"Passed","durationInSeconds":0.75}
        """#)
        XCTAssertEqual(test, 1.125, accuracy: 0.0001)
        XCTAssertEqual(suite.duration, 1.125, accuracy: 0.0001, "the suite adds up its tests")
    }

    /// `-retry-tests-on-failure`: an argument that ran again holds its runs as
    /// `Repetition` children and states no duration of its own; one that did
    /// not still states its own. `-test-iterations` and merged bundles have
    /// the first shape throughout.
    func testRepeatedArgumentRunsAddUpToo() throws {
        let (suite, test) = try read(average: 0.5, children: #"""
        {"nodeType":"Arguments","name":"100","result":"Passed","durationInSeconds":0.125},
        {"nodeType":"Arguments","name":"300","result":"Passed","children":[
          {"nodeType":"Repetition","nodeIdentifier":"1","result":"Failed",
           "durationInSeconds":0.25},
          {"nodeType":"Repetition","nodeIdentifier":"2","result":"Passed",
           "durationInSeconds":1.125}]}
        """#)
        XCTAssertEqual(test, 1.5, accuracy: 0.0001)
        XCTAssertEqual(suite.duration, 1.5, accuracy: 0.0001)
    }

    /// Nothing to add up is not zero seconds: the test's own node still says
    /// something.
    func testArgumentsWithoutDurationsLeaveTheTestsOwn() throws {
        let (_, test) = try read(average: 0.375, children: #"""
        {"nodeType":"Arguments","name":"100","result":"Passed"},
        {"nodeType":"Arguments","name":"300","result":"Passed"}
        """#)
        XCTAssertEqual(test, 0.375, accuracy: 0.0001)
    }
}
