//
//  ParallelPlaceholderTests.swift
//
//  With parallel testing Xcode puts an XCTest class right under its target. An
//  empty one was filtered out, or its `setUp` raised an exception, and the test
//  plan has the same for both. The action's log counts the exception (#631).
//
//  The counts are the ones Xcode 27.1 stored for a package whose classes were
//  filtered out, raised, crashed and ran, on macOS and on simulator clones.
//

import XCTest
@testable import XCTestHTMLReportCore

final class ParallelPlaceholderTests: XCTestCase {
    func testOnlyAClassThatWasFilteredOutIsTakenOut() throws {
        let read = try read(
            target([group("Filtered"), group("Raised"), group("Ran", [test("Ran/testOne()")])]),
            log: [section("App", [
                suite("Filtered", Self.nothing),
                suite("Raised", Self.raised),
                suite("Ran", "1 test total, 1 passed", [testCase("Ran", "testOne()")]),
            ])]
        )
        XCTAssertEqual(read.groups, ["Raised", "Ran"])
        XCTAssertEqual(read.faults, [])
        XCTAssertEqual(read.summary.runs.map(\.numberOfTests), [3], "SanityResults has one test")
        XCTAssertFalse(read.summary.generatedHtmlReport().contains("Filtered"))
        XCTAssertFalse(read.summary.generatedJsonReport().contains("Filtered"))
        let suites = read.summary.junit(includeRunDestinationInfo: false).suites
        XCTAssertEqual(suites.first { $0.name == "App" }?.tests, 2)
    }

    func testATargetWithEveryClassFilteredOutHasNoTests() throws {
        let read = try read(
            target([group("One"), group("Two")]),
            log: [section("App", [suite("One", Self.nothing), suite("Two", Self.nothing)])]
        )
        XCTAssertEqual(read.groups, [])
        XCTAssertEqual(read.faults, [])
        XCTAssertEqual(read.summary.runs.map(\.numberOfTests), [1])
    }

    /// Only this one count says that nothing ran and nothing went wrong.
    func testAClassWithAnyOtherCountStays() throws {
        for count in [
            Self.raised, "0 tests total, 0 passed, 2 uncaught exceptions",
            "1 test total, 1 passed", "0 tests", "", nil,
        ] {
            let log = [section("App", [suite("Case", count)])]
            XCTAssertEqual(
                try read(target([group("Case")]), log: log).groups, ["Case"], count ?? "none"
            )
        }
    }

    func testAClassTheLogDoesNotListStays() throws {
        for log in [
            [],
            [section("App", [suite("Other", Self.nothing)])],
            // Two targets can have a class of the same name.
            [section("Other", [suite("Case", Self.nothing)])],
            // A test's own section names its class as well.
            [section("App", [testCase("Case", "testOne()", Self.nothing)])],
        ] {
            XCTAssertEqual(try read(target([group("Case")]), log: log).groups, ["Case"])
        }
    }

    /// Each configuration, and each launch of a repeated run, has a section of
    /// its own. The class may have raised in only one of them.
    func testEverySectionOfAClassCounts() throws {
        for (second, expected) in [(Self.nothing, []), (Self.raised, ["Case"])] {
            let log = [
                section("App", [suite("Case", Self.nothing)]),
                section("App", [suite("Case", second)]),
            ]
            XCTAssertEqual(try read(target([group("Case")]), log: log).groups, expected)
        }
    }

    /// The count of a class whose `setUp` crashed is the one of a class that was
    /// filtered out. The target's failure is what tells.
    func testAClassOfATargetThatFailedStays() throws {
        let read = try read(
            target([group("Crashed")], failures: 1),
            log: [section("App", [suite("Crashed", Self.nothing)])]
        )
        XCTAssertEqual(read.groups, ["Crashed"])
    }

    func testAClassStaysWhenTheLogCannotBeRead() throws {
        XCTAssertEqual(try read(target([group("Case")]), log: nil).groups, ["Case"])
    }

    // MARK: Private

    private typealias Object = [String: Any]

    private static let nothing = "0 tests total, 0 passed"
    private static let raised = "0 tests total, 0 passed, 1 uncaught exception"

    /// Answers from a real bundle, with one more target in the test plan and
    /// more sections in the log. With no sections to add, it refuses the log.
    private struct AddingTarget: XCResultToolInvoking {
        let client: XCResultToolClient
        let target: Object
        let log: [Object]?

        var bundleDescription: String {
            client.bundleDescription
        }

        func run(_ arguments: [String]) throws -> Data {
            try client.run(arguments)
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try client.json(arguments, as: type)
        }

        func runUnversioned(_ arguments: [String]) throws -> Data {
            let data = try client.runUnversioned(arguments)
            guard var object = try JSONSerialization.jsonObject(with: data) as? Object else {
                return data
            }
            if var summary = values("summaries", of: object).first {
                summary["testableSummaries"] =
                    array(values("testableSummaries", of: summary) + [target])
                object["summaries"] = array([summary])
            } else if object["domainType"] != nil {
                guard let log else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                object["subsections"] = array(values("subsections", of: object) + log)
            }
            return try JSONSerialization.data(withJSONObject: object)
        }

        private func values(_ key: String, of object: Object) -> [Object] {
            (object[key] as? Object)?["_values"] as? [Object] ?? []
        }
    }

    private struct Read {
        let groups: [String]
        let faults: [Fault]
        let summary: Summary
    }

    private func read(_ target: Object, log: [Object]?) throws -> Read {
        guard case .use(.legacy) = ResultBackend.legacy.resolve() else {
            throw XCTSkip("This toolchain no longer provides the legacy xcresulttool commands")
        }
        let url = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "SanityResults", withExtension: "xcresult")
        )
        let client = AddingTarget(
            client: XCResultToolClient(bundleURL: url), target: target, log: log
        )
        let file = ResultFile(url: url, faultCollector: FaultCollector(), toolClient: client)
        let runs = try XCTUnwrap(LegacyResultReader(file: file).read()).runs
        let added = try XCTUnwrap(runs.first?.testables.first { $0.targetName == "App" })
        return Read(
            groups: added.nodes.map { node in
                guard case let .group(group) = node else {
                    return "a test case"
                }
                return group.identifier
            },
            faults: file.faultCollector.faults,
            summary: Summary(
                parsedRuns: runs,
                payloads: SyntheticResult.payloads,
                renderingMode: .linking,
                downsizeImagesEnabled: false,
                downsizeScaleFactor: 0.5,
                bundleNames: ["Parallel"]
            )
        )
    }

    // MARK: The test plan

    private func target(_ tests: [Object], failures: Int = 0) -> Object {
        object("ActionTestableSummary", [
            "targetName": string("App"),
            "tests": array(tests),
            "failureSummaries": array(
                Array(repeating: object("ActionTestFailureSummary", [:]), count: failures)
            ),
        ])
    }

    private func group(_ name: String, _ subtests: [Object] = []) -> Object {
        object("ActionTestSummaryGroup", [
            "name": string(name), "identifier": string(name),
            "duration": object("Double", ["_value": "0.0"]), "subtests": array(subtests),
        ])
    }

    private func test(_ identifier: String) -> Object {
        object("ActionTestMetadata", [
            "identifier": string(identifier), "testStatus": string("Success"),
        ])
    }

    // MARK: The log

    private func section(_ target: String, _ suites: [Object]) -> Object {
        object("ActivityLogMajorSection", ["subsections": array([
            object("ActivityLogUnitTestSection", [
                "title": string("Test target \(target)"),
                "subsections": array([
                    object("ActivityLogUnitTestSection", [
                        "title": string("xctest (1)"), "subsections": array(suites),
                    ]),
                ]),
            ]),
        ])])
    }

    private func suite(_ name: String, _ count: String?, _ tests: [Object] = []) -> Object {
        var fields: Object = [
            "title": string("Run test suite \(name)"), "suiteName": string(name),
            "subsections": array(tests),
        ]
        fields["testsPassedString"] = count.map(string)
        return object("ActivityLogUnitTestSection", fields)
    }

    private func testCase(_ suite: String, _ name: String, _ count: String? = nil) -> Object {
        var fields: Object = [
            "title": string("Run test case \(name)"), "suiteName": string(suite),
            "testName": string(name),
        ]
        fields["testsPassedString"] = count.map(string)
        return object("ActivityLogUnitTestSection", fields)
    }
}

private func object(_ type: String, _ fields: [String: Any]) -> [String: Any] {
    fields.merging(["_type": ["_name": type]]) { $1 }
}

private func string(_ value: String) -> [String: Any] {
    object("String", ["_value": value])
}

/// Xcode leaves `_values` out of an empty array.
private func array(_ values: [[String: Any]]) -> [String: Any] {
    object("Array", values.isEmpty ? [:] : ["_values": values])
}
