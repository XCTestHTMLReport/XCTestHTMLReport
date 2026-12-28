//
//  ParallelPlaceholderTests.swift
//
//  With parallel testing Xcode puts an XCTest class right under its target. An
//  empty one was filtered out, or its `setUp` raised an exception, and the test
//  plan has the same for both. The action's log tells: it counts the exception,
//  and has the line XCTest printed for any failure of the class (#631).
//
//  The counts are the ones Xcode 27.1 stored for a package whose classes were
//  filtered out, raised, crashed and ran, on macOS and on simulator clones.
//

import XCTest
@testable import XCTestHTMLReportCore

private typealias Object = [String: Any]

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

    /// `+setUp` and `+tearDown` run for a class without tests too. Xcode stores
    /// a failure recorded there nowhere but in the output.
    func testAClassThatRecordedAFailureStays() throws {
        let failure = "Test Suite 'Case' started at 2026-12-27 21:30:58.209.\n"
            + "/tmp/T.swift:3: error: Case : failed - in class setUp\n"
        XCTAssertEqual(
            try read(target([group("Case")]), log: [section("App", [
                suite("Case", Self.nothing, output: failure),
            ])]).groups,
            ["Case"]
        )
    }

    /// Not seen in a bundle: an Xcode that does not count exceptions.
    func testAClassThatRaisedStaysWithOnlyTheBareCount() throws {
        let raise = "Test Suite 'Case' started at 2026-12-27 19:20:59.676.\n"
            + "<unknown>:0: error: Case : class setUp raised\n(\n\t0   CoreFoundation"
        XCTAssertEqual(
            try read(target([group("Case")]), log: [section("App", [
                suite("Case", Self.nothing, output: raise),
            ])]).groups,
            ["Case"]
        )
    }

    /// The output is cut into sections loosely: a line is often in the section
    /// of a class before or after its own. The name in it is what counts.
    func testAFailureBelongsToTheClassItNames() throws {
        let clean = [
            "Test Suite 'Failed' started at 2026-12-27 22:13:17.972.\n"
                + "Test Suite 'Clean' started at 2026-12-27 22:13:17.994.\n",
            // Printed without a line feed before XCTest's own line.
            "error: an app may print this/tmp/T.swift:3: error: Failed : failed - in tearDown\n"
                + "/tmp/T.swift:9: error: -[App.Ran testOne] : failed\nerror: and this\n",
        ]
        for outputs in [clean, clean.reversed()] {
            let log = [section("App", [
                suite("Failed", Self.nothing, output: outputs[0]),
                suite("Clean", Self.nothing, output: outputs[1]),
            ])]
            XCTAssertEqual(
                try read(target([group("Failed"), group("Clean")]), log: log).groups, ["Failed"]
            )
        }
    }

    /// Each worker has a process, and so an output, of its own.
    func testAFailureInTheOutputOfAWorkerCounts() throws {
        let output = "Test Suite 'Case' started at 2026-12-27 22:13:17.972.\n"
            + "/tmp/T.swift:3: error: Case : failed\n"
        let log = [section("App", [suite("Case", Self.nothing)], output: output)]
        XCTAssertEqual(try read(target([group("Case")]), log: log).groups, ["Case"])
        let other = [
            section("App", [suite("Case", Self.nothing)]), section("Other", [], output: output),
        ]
        XCTAssertEqual(try read(target([group("Case")]), log: other).groups, [])
    }

    /// On a busy Mac the stored output can end before the last classes, and
    /// then does not say whether they failed.
    func testAClassWhoseOutputIsNotStoredStays() throws {
        for output in [nil, "", "Test Suite 'Case2' started at 2026-12-27 22:13:17.972.\n"] {
            let log = [section("App", [suite("Case", Self.nothing, output: .some(output))])]
            XCTAssertEqual(try read(target([group("Case")]), log: log).groups, ["Case"])
        }
    }

    /// Only the last class of a process never has its closing line. For another
    /// it means that the output ends there, maybe before a failure.
    func testAClassWhoseOutputIsCutStays() throws {
        let started = "Test Suite 'Case' started at 2026-12-27 22:14:57.682.\n"
        let closed = started + "Test Suite 'Case' passed at 2026-12-27 22:14:57.683.\n"
        for (output, expected) in [(started, ["Case"]), (closed, [])] {
            let log = [section("App", [
                suite("Case", Self.nothing, output: output), suite("Next", Self.nothing),
            ])]
            XCTAssertEqual(try read(target([group("Case")]), log: log).groups, expected)
        }
    }

    /// The output of one launch says nothing about another.
    func testEveryLaunchHasToShowTheClass() throws {
        let log = [
            section("App", [suite("Case", Self.nothing)]),
            section("App", [suite("Case", Self.nothing, output: .some(nil))]),
        ]
        XCTAssertEqual(try read(target([group("Case")]), log: log).groups, ["Case"])
    }

    /// Swift Testing prints the display name, which the plan has as `summary`.
    func testAnEmptySwiftTestingSuiteIsTakenOut() throws {
        var named = group("Named")
        named["summary"] = string("A name")
        for (group, line) in [
            (group("Named"), "\u{1007C8} Suite Named started.\n"),
            (named, "\u{1007C8} Suite \"A name\" started.\n"),
        ] {
            let log = [section("App", [suite("Named", Self.nothing, output: line)])]
            XCTAssertEqual(try read(target([group]), log: log).groups, [])
        }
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
}

// MARK: - The test plan

private extension ParallelPlaceholderTests {
    func target(_ tests: [Object], failures: Int = 0) -> Object {
        object("ActionTestableSummary", [
            "targetName": string("App"),
            "tests": array(tests),
            "failureSummaries": array(
                Array(repeating: object("ActionTestFailureSummary", [:]), count: failures)
            ),
        ])
    }

    func group(_ name: String, _ subtests: [Object] = []) -> Object {
        object("ActionTestSummaryGroup", [
            "name": string(name), "identifier": string(name),
            "duration": object("Double", ["_value": "0.0"]), "subtests": array(subtests),
        ])
    }

    func test(_ identifier: String) -> Object {
        object("ActionTestMetadata", [
            "identifier": string(identifier), "testStatus": string("Success"),
        ])
    }

    // MARK: The log

    func section(
        _ target: String, _ suites: [Object], output: String? = nil
    ) -> Object {
        var worker: Object = ["title": string("xctest (1)"), "subsections": array(suites)]
        worker["emittedOutput"] = output.map(string)
        return object("ActivityLogMajorSection", ["subsections": array([
            object("ActivityLogUnitTestSection", [
                "title": string("Test target \(target)"),
                "subsections": array([object("ActivityLogUnitTestSection", worker)]),
            ]),
        ])])
    }

    /// Without an `output`, the one of a class in which nothing went wrong.
    func suite(
        _ name: String, _ count: String?, _ tests: [Object] = [], output: String?? = .none
    ) -> Object {
        var fields: Object = [
            "title": string("Run test suite \(name)"), "suiteName": string(name),
            "subsections": array(tests),
        ]
        fields["emittedOutput"] = (
            output ?? "Test Suite '\(name)' started at 2026-12-27 19:20:59.691.\n"
                + "Test Suite '\(name)' passed at 2026-12-27 19:20:59.691.\n"
        ).map(string)
        fields["testsPassedString"] = count.map(string)
        return object("ActivityLogUnitTestSection", fields)
    }

    func testCase(_ suite: String, _ name: String, _ count: String? = nil) -> Object {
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
