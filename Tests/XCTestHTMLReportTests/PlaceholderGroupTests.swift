//
//  PlaceholderGroupTests.swift
//
//  Xcode writes groups for the XCTest half of a target even when no XCTest test
//  ran in it: `-skip-testing` filtered them all out, or the target has only
//  Swift Testing suites. The report counted such a group as a passed test
//  (#572), and a Swift Testing suite in which no test ran as well (#629).
//
//  The shapes are the ones Xcode 27.1 stored for a package with a target of
//  each kind, run whole, filtered, crashed and cancelled.
//

import XCResultKit
import XCTest
@testable import XCTestHTMLReportCore

final class PlaceholderGroupTests: XCTestCase {
    // MARK: Nothing ran

    func testGroupsOfTestsThatWereFilteredOutAreNotRows() throws {
        let shapes: [String: Object] = [
            "-skip-testing:App/Case": group("Selected tests", [group("App.xctest")]),
            "-skip-testing:App/Case/testOne": group("Selected tests", [
                group("App.xctest", [group("Case")]),
            ]),
            "every Swift Testing suite skipped": group("Selected tests"),
            "a target with no tests": group("All tests"),
            // Not seen in a bundle.
            "an empty bundle, unfiltered": group("All tests", [group("App.xctest")]),
        ]
        for (filter, shape) in shapes {
            XCTAssertEqual(try rows(target([shape])), [], filter)
        }
    }

    func testATargetWithOnlySwiftTestingSuitesHasOnlyTheirRows() throws {
        for placeholder in [
            group("All tests"),
            group("Selected tests", [group("App.xctest")]),
        ] {
            XCTAssertEqual(
                try rows(target([placeholder, group("Suite", [test("Suite/one()")])])),
                ["Suite/one()"]
            )
        }
    }

    func testAnEmptyClassBesideOneThatRanIsNotARow() throws {
        XCTAssertEqual(
            try rows(target([group("Selected tests", [
                group("App.xctest", [group("Skipped"), group("Ran", [test("Ran/testOne()")])]),
            ])])),
            ["Ran/testOne()"]
        )
    }

    /// After a crash Xcode launches the target again for the tests that are
    /// left, and there were none.
    func testARelaunchWithNoTestsLeftIsNotARow() throws {
        XCTAssertEqual(
            try rows(target([
                group("All tests", [
                    group("App.xctest", [group("Case", [test("Case/testCrash()", "Failure")])]),
                ]),
                group("Selected tests", [group("App.xctest", [group("Case")])]),
            ])),
            ["Case/testCrash()"]
        )
    }

    // MARK: Swift Testing suites

    /// A suite with nothing left to run in a repetition, or with no tests of its
    /// own (#629). XCTest classes are inside the level Xcode adds, so what is
    /// beside it is a suite, also one displayed under that level's name.
    func testAnEmptySuiteIsNotARow() throws {
        for xctest in [
            group("All tests"),
            group("Selected tests", [group("App.xctest")]),
            group("All tests", [group("App.xctest", [group("Ran", [test("Ran/testOne()")])])]),
        ] {
            let expected = try rows(target([xctest]))
            for (name, identifier) in [("Suite", "Suite"), ("All tests", "Suite")] {
                XCTAssertEqual(
                    try rows(target([
                        xctest,
                        group(name, identifier: identifier),
                        group("Other", [test("Other/one()")]),
                    ])),
                    expected + ["Other/one()"]
                )
            }
        }
    }

    /// Its identifier continues its parent's, which tells it from an XCTest
    /// class with or without that level.
    func testAnEmptyNestedSuiteIsNotARow() throws {
        let inner = group("Inner", identifier: "Outer/Inner")
        for others in [[], [group("All tests")]] {
            XCTAssertEqual(
                try rows(target(others + [group("Outer", [inner, test("Outer/one()")])])),
                ["Outer/one()"]
            )
            XCTAssertEqual(try rows(target(others + [group("Outer", [inner])])), [])
        }
    }

    // MARK: Something is wrong

    /// The class `setUp` raised an exception. Its tests did not run, and the
    /// empty class is all Xcode stores about it. Under "Selected tests" it would
    /// look like a class whose tests were filtered out, and is lost.
    func testAnEmptyClassInARunWithoutAFilterIsStillReported() throws {
        for (classes, expected) in [
            ([group("Raised")], ["Raised"]),
            (
                [group("Raised"), group("Ran", [test("Ran/testOne()")])],
                ["Raised", "Ran/testOne()"]
            ),
        ] {
            XCTAssertEqual(
                try rows(target([group("All tests", [group("App.xctest", classes)])])), expected
            )
        }
    }

    /// A class can nest its own tests with `defaultTestSuite`, and its `setUp`
    /// can raise just the same.
    func testAnEmptyNestedClassIsStillReported() throws {
        for (inner, expected) in [
            (group("Raised"), ["Raised"]),
            (group("Custom", [group("Raised")]), ["Raised"]),
            // The name is free, and can look like a nested suite's identifier.
            (group("Outer/Raised"), ["Outer/Raised"]),
        ] {
            let outer = group("Outer", [inner])
            XCTAssertEqual(
                try rows(target([group("All tests", [group("App.xctest", [outer])])])), expected
            )
            XCTAssertEqual(try rows(target([outer])), expected)
        }
    }

    /// The host app crashed, the test bundle did not load, or the run was
    /// cancelled. Xcode records a failure of the target in all of these.
    func testATargetThatCouldNotRunIsLeftAlone() throws {
        let unrun = group("Selected tests", [group("App.xctest", [group("Case")])])
        let failure = group(ParsedGroup.systemFailureName, [
            object("ActionTestSummary", ["name": string("App (1) encountered an error")]),
        ])
        for (target, expected) in [
            (target([unrun, failure], failures: 1), ["Case", "System Failures"]),
            (target([unrun], failures: 1), ["Case"]),
            (target([unrun, failure]), ["Case", "System Failures"]),
            // Not seen in a bundle. It is a fault at any depth, also when empty.
            (
                target([unrun, group("Selected tests", [group(ParsedGroup.systemFailureName)])]),
                ["Case", "System Failures"]
            ),
        ] {
            XCTAssertEqual(try rows(target), expected)
        }
    }

    /// XCResultKit drops an entry it cannot decode, which leaves the group as
    /// empty as a placeholder. The stored group is not empty.
    func testATestThatCannotBeReadIsStillReported() throws {
        for unread in [
            object("ActionTestMetadata", ["identifier": string("Case/testOne()")]),
            object("SomeFutureTest", ["identifier": string("Case/testOne()")]),
        ] {
            XCTAssertEqual(
                try rows(target([group("Selected tests", [
                    group("App.xctest", [group("Case", [unread])]),
                ])])),
                ["Case"]
            )
        }
    }

    func testAGroupWithAFailureOfItsOwnIsStillReported() throws {
        var failed = group("Case")
        failed["failureSummaries"] = array([object("ActionTestFailureSummary", [:])]) as AnyObject
        XCTAssertEqual(
            try rows(target([group("Selected tests", [group("App.xctest", [failed])])])), ["Case"]
        )
    }

    /// With parallel testing Xcode adds no level around the XCTest classes, so
    /// this may be a class whose `setUp` raised as well as an empty suite.
    func testAnEmptyGroupThatMayBeAClassIsStillReported() throws {
        for (name, identifier) in [("Suite", "Suite"), ("All tests", "Suite")] {
            XCTAssertEqual(
                try rows(target([
                    group(name, identifier: identifier), group("Ran", [test("Ran/testOne()")]),
                ])),
                [identifier, "Ran/testOne()"]
            )
        }
    }

    /// The process crashed or exited before the suite's tests ran.
    func testAnEmptySuiteOfATargetThatCouldNotRunIsStillReported() throws {
        XCTAssertEqual(
            try rows(target([
                group("All tests"),
                group("Suite"),
                group("Outer", [group("Inner", identifier: "Outer/Inner")]),
            ], failures: 1)),
            ["All tests", "Suite", "Outer/Inner"]
        )
    }

    func testASuiteWithATestThatCannotBeReadIsStillReported() throws {
        let unread = object("SomeFutureTest", ["identifier": string("Suite/one()")])
        XCTAssertEqual(
            try rows(target([group("All tests"), group("Suite", [unread])])), ["Suite"]
        )
    }

    // MARK: Real bundles

    /// The generated fixtures, a crashed one among them, hold no placeholder.
    func testPlansWithoutPlaceholdersAreUnchanged() throws {
        try requireLegacyReader()
        for name in ["TestResults", "SanityResults", "RetryResults", "CrashResults"] {
            let url = try bundle(name)
            let file = ResultFile(url: url, faultCollector: FaultCollector())
            for action in try XCTUnwrap(file.getInvocationRecord()).actions {
                let id = try XCTUnwrap(action.actionResult.testsRef?.id)
                let data = try XCResultToolClient(bundleURL: url)
                    .runUnversioned(["get", "--legacy", "--id", id, "--format", "json"])
                let plan = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? Object)
                XCTAssertEqual(
                    LegacyPlaceholders.removed(from: plan) as NSDictionary, plan as NSDictionary,
                    name
                )
            }
        }
    }

    /// From the stored plan to each output: a bundle with a filtered-out
    /// target counts the tests that ran and no more.
    func testTotalsCountOnlyTheTestsThatRan() throws {
        try requireLegacyReader()
        let url = try bundle("SanityResults")
        let file = ResultFile(
            url: url,
            faultCollector: FaultCollector(),
            toolClient: AddingTargets(to: XCResultToolClient(bundleURL: url), targets: [
                target(
                    [group("Selected tests", [group("Filtered.xctest")])], name: "Filtered"
                ),
            ])
        )
        let result = try XCTUnwrap(LegacyResultReader(file: file).read())
        XCTAssertEqual(file.faultCollector.faults, [])
        let testables = try XCTUnwrap(result.runs.first).testables
        XCTAssertEqual(Set(testables.map(\.targetName)), ["SampleAppUITests", "Filtered"])
        XCTAssertEqual(testables.first { $0.targetName == "Filtered" }?.nodes.count, 0)

        let summary = Summary(
            parsedRuns: result.runs,
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Filtered"]
        )
        XCTAssertEqual(summary.runs.map(\.numberOfTests), [1])
        XCTAssertFalse(summary.generatedHtmlReport().contains("Filtered.xctest"))
        XCTAssertFalse(summary.generatedJsonReport().contains("Filtered.xctest"))
        let suites = summary.junit(includeRunDestinationInfo: false).suites
        XCTAssertEqual(
            suites.reduce(into: [:]) { $0[$1.name] = $1.tests },
            ["SampleAppUITests": 1, "Filtered": 0]
        )
    }

    /// XCResultKit would run the same command again, and nothing would compare
    /// its answer with the stored plan.
    func testAPlanTheToolRefusesIsNotReadAnotherWay() throws {
        try requireLegacyReader()
        let url = try bundle("SanityResults")
        let id = try XCTUnwrap(
            ResultFile(url: url, faultCollector: FaultCollector())
                .getInvocationRecord()?.actions.first?.actionResult.testsRef?.id
        )
        let file = ResultFile(
            url: url,
            faultCollector: FaultCollector(),
            toolClient: FailingClient()
        )
        XCTAssertNil(file.getTestPlanRunSummaries(id: id))
    }

    // MARK: Losses

    /// Nothing is lost when a placeholder is taken out.
    func testAPlaceholderIsNoFault() throws {
        for placeholder in [
            group("All tests"),
            group("Selected tests"),
            group("All tests", [group("App.xctest")]),
            group("Selected tests", [group("App.xctest")]),
            group("Selected tests", [group("App.xctest", [group("Case")])]),
        ] {
            for tests in [[placeholder], [placeholder, group("Suite")]] {
                let read = try read(adding: target(tests))
                XCTAssertEqual(read.faults, [], "\(tests)")
                XCTAssertEqual(read.added?.nodes.count, 0, "\(tests)")
            }
        }
    }

    /// The array of its tests cannot be read, so the class looks empty and is
    /// taken out. Only the stored plan still tells.
    func testAClassWhoseTestsCannotBeReadIsAFault() throws {
        var unread = group("Case")
        unread["subtests"] = object("Array", ["_values": "?"]) as AnyObject
        let read = try read(adding: target([
            group("Selected tests", [group("App.xctest", [unread])]),
        ]))
        XCTAssertEqual(read.added?.nodes.count, 0)
        XCTAssertEqual(read.faults, [
            Fault(kind: .undecodableData, detail: "tests of a group or target: Case"),
        ])
    }

    /// The same for a suite, whether its list of tests or a test in it is what
    /// cannot be read.
    func testASuiteWhoseTestsCannotBeReadIsAFault() throws {
        var unread = group("Suite")
        unread["subtests"] = object("Array", ["_values": "?"]) as AnyObject
        let list = try read(adding: target([group("All tests"), unread]))
        XCTAssertEqual(list.added?.nodes.count, 0)
        XCTAssertEqual(list.faults, [
            Fault(kind: .undecodableData, detail: "tests of a group or target: Suite"),
        ])

        let entry = object("ActionTestMetadata", ["identifier": string("Suite/one()")])
        let test = try read(adding: target([group("All tests"), group("Suite", [entry])]))
        XCTAssertEqual(test.added?.nodes.count, 1)
        XCTAssertEqual(test.faults, [
            Fault(kind: .undecodableData, detail: "test: Suite/one()"),
        ])
    }
}

// MARK: - Helpers

private typealias Object = [String: AnyObject]

private struct FailingClient: XCResultToolInvoking {
    struct Refused: Error {}

    let bundleDescription = "Refused.xcresult"

    func run(_: [String]) throws -> Data {
        throw Refused()
    }

    func json<T: Decodable>(_: [String], as _: T.Type) throws -> T {
        throw Refused()
    }
}

/// Answers from a real bundle, with more targets in its test plan.
private struct AddingTargets: XCResultToolInvoking {
    let client: XCResultToolClient
    let targets: [Object]

    init(to client: XCResultToolClient, targets: [Object]) {
        self.client = client
        self.targets = targets
    }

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
        guard
            var plan = try JSONSerialization.jsonObject(with: data) as? Object,
            var summary = values("summaries", of: plan).first
        else {
            return data
        }
        summary["testableSummaries"] =
            array(values("testableSummaries", of: summary) + targets) as AnyObject
        plan["summaries"] = array([summary]) as AnyObject
        return try JSONSerialization.data(withJSONObject: plan)
    }

    private func values(_ key: String, of object: Object) -> [Object] {
        (object[key] as? Object)?["_values"] as? [Object] ?? []
    }
}

private extension PlaceholderGroupTests {
    func requireLegacyReader() throws {
        guard case .use(.legacy) = ResultBackend.legacy.resolve() else {
            throw XCTSkip("This toolchain no longer provides the legacy xcresulttool commands")
        }
    }

    func bundle(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.testBundle.url(forResource: name, withExtension: "xcresult"))
    }

    /// Reads `SanityResults` with one more target in its plan.
    func read(adding target: Object) throws -> (added: ParsedTestable?, faults: [Fault]) {
        try requireLegacyReader()
        let url = try bundle("SanityResults")
        let file = ResultFile(
            url: url,
            faultCollector: FaultCollector(),
            toolClient: AddingTargets(to: XCResultToolClient(bundleURL: url), targets: [target])
        )
        let run = try XCTUnwrap(LegacyResultReader(file: file).read()?.runs.first)
        return (run.testables.first { $0.targetName == "App" }, file.faultCollector.faults)
    }

    /// What the report counts as the target's tests: its test cases, and every
    /// group with nothing in it.
    func rows(_ target: Object) throws -> [String] {
        let plan = object("ActionTestPlanRunSummaries", [
            "summaries": array([object("ActionTestPlanRunSummary", [
                "testableSummaries": array([target]),
            ])]),
        ])
        let read = try XCTUnwrap(
            ActionTestPlanRunSummaries(LegacyPlaceholders.removed(from: plan))
        )
        func rows(_ group: ActionTestSummaryGroup) -> [String] {
            let rows = group.subtests.compactMap(\.identifier) + group.subtestGroups.flatMap(rows)
            return rows.isEmpty ? [group.identifier ?? ""] : rows
        }
        let testable = try XCTUnwrap(read.summaries.first?.testableSummaries.first)
        return testable.tests.flatMap(rows)
    }

    func target(_ tests: [Object], name: String = "App", failures: Int = 0) -> Object {
        object("ActionTestableSummary", [
            "targetName": string(name),
            "tests": array(tests),
            "failureSummaries": array(
                Array(repeating: object("ActionTestFailureSummary", [:]), count: failures)
            ),
        ])
    }

    func group(_ name: String, identifier: String? = nil, _ subtests: [Object] = []) -> Object {
        object("ActionTestSummaryGroup", [
            "name": string(name),
            "identifier": string(identifier ?? name),
            "duration": object("Double", ["_value": "0.0" as NSString]),
            "subtests": array(subtests),
        ])
    }

    func test(_ identifier: String, _ status: String = "Success") -> Object {
        object("ActionTestMetadata", [
            "identifier": string(identifier), "testStatus": string(status),
        ])
    }
}

private func object(_ type: String, _ fields: [String: Any]) -> Object {
    (fields as Object).merging(["_type": ["_name": type] as NSDictionary]) { $1 }
}

private func string(_ value: String) -> Object {
    object("String", ["_value": value])
}

/// Xcode leaves `_values` out of an empty array.
private func array(_ values: [Object]) -> Object {
    object("Array", values.isEmpty ? [:] : ["_values": values])
}
