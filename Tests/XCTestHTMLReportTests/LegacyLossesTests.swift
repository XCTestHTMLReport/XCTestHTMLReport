//
//  LegacyLossesTests.swift
//
//  XCResultKit leaves out what it cannot decode and says nothing about it in a
//  release build. The legacy reader has to report what the report lacks because
//  of that, and only that (#569).
//
//  The tests damage what `xcresulttool` answers about a real bundle, in every
//  stored object of one type at once: attempts are read concurrently, so which
//  one comes first is not settled.
//

import XCTest
@testable import XCTestHTMLReportCore

final class LegacyLossesTests: XCTestCase {
    // MARK: - Nothing is missing

    func testHealthyBundlesHaveNoFault() throws {
        for fixture in ["TestResults", "RetryResults", "SanityResults", "CrashResults"] {
            let read = try read(fixture)
            XCTAssertNotNil(read.result, fixture)
            XCTAssertEqual(read.faults, [], fixture)
        }
    }

    func testReadingCostsOneCallPerStoredObject() throws {
        let tool = try EditingTool(bundle: fixture("RetryResults"))
        _ = read(with: tool)
        // The record, the plan and the log, then each attempt. Two of the
        // sample app's four retry tests run twice.
        XCTAssertEqual(tool.requests.count, Set(tool.requests).count)
        XCTAssertEqual(tool.requests.count, 3 + 6)
    }

    /// The report shows none of these, and a newer Xcode may well store them
    /// differently.
    func testWhatTheReportDoesNotShowIsNoFault() throws {
        for (type, key) in [
            ("ActionTestActivitySummary", "finish"),
            ("ActionTestAttachment", "timestamp"),
            ("ActionTestAttachment", "uuid"),
            ("ActionTestAttachment", "userInfo"),
            ("ActionTestFailureSummary", "sourceCodeContext"),
            ("ActionTestFailureSummary", "isTopLevelFailure"),
            ("ActionTestSummary", "duration"),
            ("ActionTestSummary", "performanceMetrics"),
            ("ActionTestMetadata", "identifierURL"),
            ("ActionTestSummaryGroup", "identifierURL"),
            ("ActionTestableSummary", "testKind"),
            ("ActionRecord", "testPlanName"),
            ("ActionResult", "diagnosticsRef"),
        ] {
            let damaged = try read("TestResults", damaging: type) { $0[key] = Self.unreadable }
            XCTAssertEqual(damaged.faults, [], "\(type).\(key)")
        }
    }

    func testAFieldANewerXcodeAddsIsNoFault() throws {
        for type in Self.everyType {
            let added = try read("TestResults", damaging: type) { $0["new"] = Self.unreadable }
            XCTAssertEqual(added.faults, [], type)
        }
    }

    /// Xcode 26 leaves an empty array out, and Xcode 27.1 stores it without
    /// values. The format makes a missing name, start or message legal.
    func testAnAbsentFieldIsNoFault() throws {
        for (type, key) in [
            ("ActionTestActivitySummary", "attachments"),
            ("ActionTestActivitySummary", "start"),
            ("ActionTestAttachment", "name"),
            ("ActionTestAttachment", "payloadRef"),
            ("ActionTestFailureSummary", "message"),
            ("ActionTestSummary", "skipNoticeSummary"),
            ("ActionTestMetadata", "duration"),
        ] {
            let absent = try read("TestResults", damaging: type) { $0[key] = nil }
            XCTAssertEqual(absent.faults, [], "\(type).\(key)")
        }
        let empty = try read("TestResults", damaging: "ActionTestActivitySummary") {
            $0["attachments"] = ["_type": ["_name": "Array"]]
        }
        XCTAssertEqual(empty.faults, [])
    }

    // MARK: - Something is missing

    /// Each of these makes XCResultKit drop the whole object.
    func testADroppedObjectIsAFault() throws {
        for (type, key, expected) in [
            ("ActionTestActivitySummary", "title", ": activity"),
            ("ActionTestActivitySummary", "activityType", ": activity"),
            ("ActionTestActivitySummary", "uuid", ": activity"),
            ("ActionTestAttachment", "uniformTypeIdentifier", ": attachment"),
            ("ActionTestAttachment", "lifetime", ": attachment"),
            ("ActionTestFailureSummary", "uuid", ": failure"),
            ("ActionTestNoticeSummary", "fileName", ": skip reason"),
            ("ActionTestNoticeSummary", "lineNumber", ": skip reason"),
            ("ActionTestMetadata", "testStatus", "test "),
        ] {
            try assertFault("TestResults", type, key, contains: expected)
        }
        try assertFault(
            "RetryResults", "ActionTestRepetitionPolicySummary", "totalIterations",
            contains: ": repetition number"
        )
    }

    /// Each of these leaves the object in the report without the field.
    func testADroppedFieldIsAFault() throws {
        for (type, key, expected) in [
            ("ActionTestActivitySummary", "start", ": start of an activity"),
            ("ActionTestActivitySummary", "attachments", ": attachment"),
            ("ActionTestAttachment", "name", ": name of an attachment"),
            ("ActionTestAttachment", "filename", ": file name of an attachment"),
            ("ActionTestAttachment", "payloadRef", ": content of an attachment"),
            ("ActionTestFailureSummary", "message", ": message of a failure"),
            ("ActionTestFailureSummary", "issueType", ": type of a failure"),
            ("ActionTestFailureSummary", "fileName", ": file of a failure"),
            ("ActionTestFailureSummary", "lineNumber", ": line of a failure"),
            ("ActionTestFailureSummary", "timestamp", ": time of a failure"),
            ("ActionTestNoticeSummary", "message", ": skip reason"),
            ("ActionTestSummary", "activitySummaries", ": activity"),
            ("ActionTestMetadata", "name", "name of "),
            ("ActionTestMetadata", "identifier", "identifier of "),
            ("ActionTestMetadata", "duration", "duration of "),
            ("ActionTestSummaryGroup", "name", "name of "),
            ("ActionTestSummaryGroup", "duration", "duration of "),
            ("ActionTestSummaryGroup", "subtests", "tests of "),
            ("ActionTestableSummary", "targetName", "name of a test target"),
            ("ActionTestableSummary", "tests", "tests of "),
            ("ActionResult", "logRef", "reference to the log, action 1 of 1 in "),
        ] {
            try assertFault("TestResults", type, key, contains: expected)
        }
        try assertFault(
            "RetryResults", "ActionTestRepetitionPolicySummary", "repetitionMode",
            contains: ": repetition mode"
        )
    }

    func testAnEntryOfAnotherTypeIsAFault() throws {
        for (type, expected) in [
            ("ActionTestActivitySummary", ": activity"),
            ("ActionTestFailureSummary", ": failure"),
            ("ActionTestMetadata", "test in "),
            ("ActionTestableSummary", "test target"),
        ] {
            let read = try read("TestResults", damaging: type) {
                $0["_type"] = ["_name": "Unheard"]
            }
            assertOnlyUndecodable(read, contains: expected, type)
        }
    }

    /// Already reported as what it is, so not a second time.
    func testAnUnreadableSummaryIsReportedOnce() throws {
        for (type, key) in [
            ("ActionTestSummary", "testStatus"),
            ("ActionTestMetadata", "summaryRef"),
        ] {
            let read = try read("SanityResults", damaging: type) { $0[key] = Self.unreadable }
            XCTAssertEqual(read.faults.map(\.kind), [.missingActivities], type)
        }
    }

    // MARK: - Runs

    func testADroppedRunIsAFaultAndLeavesNoDuration() throws {
        let read = try readTwoRuns { second in second["startedTime"] = Self.unreadable }
        XCTAssertEqual(read.result?.runs.count, 1, "the other run is still reported")
        XCTAssertNil(read.result?.actionSpans, "the missing run's time is not in the report")
        XCTAssertEqual(read.faults.map(\.kind), [.undecodableData])
        let detail = try XCTUnwrap(read.faults.first?.detail)
        XCTAssertTrue(detail.contains(", action 2 of 2 in "), detail)

        let healthy = try readTwoRuns { _ in }
        XCTAssertEqual(healthy.result?.runs.count, 2)
        XCTAssertEqual(healthy.faults, [])
    }

    /// A build has no tests and is not in the report anyway.
    func testADroppedBuildIsNoFault() throws {
        for count in [nil, ["_type": ["_name": "Int"], "_value": "0"]] as [Any?] {
            let read = try readTwoRuns { second in
                second["startedTime"] = Self.unreadable
                var result = second["actionResult"] as? JSON ?? [:]
                result["testsRef"] = nil
                var metrics = result["metrics"] as? JSON ?? [:]
                metrics["testsCount"] = count
                result["metrics"] = metrics
                second["actionResult"] = result
            }
            XCTAssertEqual(read.result?.runs.count, 1)
            XCTAssertNotNil(read.result?.actionSpans)
            XCTAssertEqual(read.faults, [])
        }
    }

    /// The report has no log of an action without tests.
    func testTheLogOfABuildIsNotMissed() throws {
        let read = try readTwoRuns { second in
            var result = second["actionResult"] as? JSON ?? [:]
            result["testsRef"] = nil
            result["metrics"] = ["_type": ["_name": "ResultMetrics"]]
            result["logRef"] = Self.unreadable
            second["actionResult"] = result
        }
        XCTAssertEqual(read.result?.runs.count, 1)
        XCTAssertEqual(read.faults, [])
    }

    // MARK: - Documents Xcode does not write into the fixtures

    /// Xcode stores the row of a crash as a whole summary, which XCResultKit
    /// does not read. The group around it already makes the tool exit 3.
    func testOnlyTheRowOfACrashMayBeAnInlineSummary() {
        let row: JSON = ["_type": ["_name": "ActionTestSummary"]]
        XCTAssertEqual(planLosses(group: "System Failures", holding: row), "")
        XCTAssertEqual(planLosses(group: "Suite", holding: row), "test in Suite")
    }

    /// Before xcresulttool 3.39 a failure was an activity, and the reader does
    /// not use the failure summaries of such a bundle.
    func testFailuresThatAreAlsoActivitiesAreNotMissed() {
        let failure: JSON = ["_type": ["_name": "ActionTestFailureSummary"]]
        func losses(activityType: String) -> String {
            LegacyLosses.inSummary([
                "failureSummaries": array([failure]),
                "activitySummaries": array([[
                    "_type": ["_name": "ActionTestActivitySummary"],
                    "title": string("step"), "uuid": string("1"),
                    "activityType": string(activityType),
                ]]),
            ]).description
        }
        XCTAssertEqual(losses(activityType: LegacyResultReader.failureActivityType), "")
        XCTAssertEqual(losses(activityType: "other"), "failure")
    }

    /// The format lets a policy leave out the numbers XCResultKit insists on.
    /// Only the mode of a retry run then changes what the report says.
    func testAPolicyWithoutANumberLosesOnlyTheRetryMode() {
        for (mode, expected) in [
            ("RunUntilFailure", ""), ("FixedIterations", ""),
            ("RunRetryOnFailure", "repetition mode"),
        ] {
            let policy: JSON = [
                "_type": ["_name": "ActionTestRepetitionPolicySummary"],
                "repetitionMode": string(mode),
            ]
            let summary = ["repetitionPolicySummary": policy as AnyObject]
            XCTAssertEqual(LegacyLosses.inSummary(summary).description, expected, mode)
        }
    }

    func testTheArgumentSetCountsOnlyForATestWithArguments() {
        var summary: LegacyLosses.Object = ["identifierURL": Self.unreadable as AnyObject]
        XCTAssertTrue(LegacyLosses.inSummary(summary).isEmpty)
        summary["arguments"] = array([["_type": ["_name": "TestArgument"]]])
        XCTAssertEqual(LegacyLosses.inSummary(summary).description, "argument set")
    }

    func testEqualLossesAreCounted() {
        let activity: JSON = ["_type": ["_name": "ActionTestActivitySummary"]]
        let summary = ["activitySummaries": array([activity, activity])]
        XCTAssertEqual(LegacyLosses.inSummary(summary).description, "activity (2)")
    }
}

// MARK: - Damaging what the tool answers

private typealias JSON = [String: Any]

private extension LegacyLossesTests {
    /// Decodes as nothing XCResultKit knows.
    static let unreadable: JSON = ["_type": ["_name": "Unheard"], "_value": "?"]

    static let everyType = [
        "ActionsInvocationRecord", "ActionRecord", "ActionResult", "ActionDeviceRecord",
        "ActionTestPlanRunSummaries", "ActionTestPlanRunSummary", "ActionTestableSummary",
        "ActionTestSummaryGroup", "ActionTestMetadata", "ActionTestSummary",
        "ActionTestActivitySummary", "ActionTestAttachment", "ActionTestFailureSummary",
        "ActionTestNoticeSummary", "Reference",
    ]

    typealias Read = (result: ParsedResult?, faults: [Fault])

    func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.testBundle.url(forResource: name, withExtension: "xcresult"))
    }

    func read(with tool: EditingTool) -> Read {
        let faults = FaultCollector()
        let file = ResultFile(url: tool.bundle, faultCollector: faults, toolClient: tool)
        return (LegacyResultReader(file: file).read(), faults.faults)
    }

    func read(_ name: String) throws -> Read {
        try read(with: EditingTool(bundle: fixture(name)))
    }

    /// Reads a fixture after `edit` changed every object of a type.
    func read(
        _ name: String, damaging type: String, edit: @escaping (inout JSON) -> Void
    ) throws -> Read {
        let tool = try EditingTool(bundle: fixture(name))
        var count = 0
        tool.edit = { document in
            document = Self.editing(type, in: document) { object in
                count += 1
                edit(&object)
            }
        }
        let read = read(with: tool)
        XCTAssertGreaterThan(count, 0, "\(name) has no \(type)")
        return read
    }

    /// Reads the `SanityResults` run as a bundle that has it twice, after `edit`
    /// changed the second one.
    func readTwoRuns(edit: @escaping (inout JSON) -> Void) throws -> Read {
        let tool = try EditingTool(bundle: fixture("SanityResults"))
        tool.edit = { document in
            guard var record = document as? JSON, var actions = record["actions"] as? JSON,
                  let action = (actions["_values"] as? [JSON])?.first
            else {
                return
            }
            var second = action
            edit(&second)
            actions["_values"] = [action, second]
            record["actions"] = actions
            document = record
        }
        return read(with: tool)
    }

    func assertFault(
        _ fixture: String, _ type: String, _ key: String, contains expected: String
    ) throws {
        let read = try read(fixture, damaging: type) { $0[key] = Self.unreadable }
        assertOnlyUndecodable(read, contains: expected, "\(type).\(key)")
    }

    func assertOnlyUndecodable(_ read: Read, contains expected: String, _ message: String) {
        XCTAssertEqual(Set(read.faults.map(\.kind)), [.undecodableData], message)
        XCTAssertTrue(
            read.faults.contains { $0.detail.contains(expected) }, "\(message): \(read.faults)"
        )
    }

    static func editing(
        _ type: String, in value: Any, _ edit: (inout JSON) -> Void
    ) -> Any {
        if let array = value as? [Any] {
            return array.map { editing(type, in: $0, edit) }
        }
        guard var object = value as? JSON else {
            return value
        }
        for (key, child) in object where key != "_type" {
            object[key] = editing(type, in: child, edit)
        }
        if (object["_type"] as? JSON)?["_name"] as? String == type {
            edit(&object)
        }
        return object
    }

    func planLosses(group: String, holding entry: JSON) -> String {
        LegacyLosses.inPlan(["summaries": array([[
            "_type": ["_name": "ActionTestPlanRunSummary"],
            "testableSummaries": array([[
                "_type": ["_name": "ActionTestableSummary"],
                "tests": array([[
                    "_type": ["_name": "ActionTestSummaryGroup"],
                    "name": string(group), "subtests": array([entry]),
                ]]),
            ]]),
        ]])]).description
    }

    func array(_ values: [JSON]) -> AnyObject {
        ["_type": ["_name": "Array"], "_values": values] as AnyObject
    }

    func string(_ value: String) -> JSON {
        ["_type": ["_name": "String"], "_value": value]
    }
}

/// The real tool, with a chance to edit each document it answers with. Answers
/// are kept, so that damaging one bundle in many ways reads it once.
private final class EditingTool: XCResultToolInvoking {
    let bundle: URL
    var edit: (inout Any) -> Void = { _ in }

    init(bundle: URL) {
        self.bundle = bundle
    }

    var bundleDescription: String {
        bundle.lastPathComponent
    }

    /// What was asked, in no particular order.
    var requests: [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }

    func runUnversioned(_ arguments: [String]) throws -> Data {
        let answer = try Self.answer(to: arguments, about: bundle)
        // Attempts are read concurrently, and `edit` keeps state.
        lock.lock()
        defer { lock.unlock() }
        asked.append(arguments)
        var document = try JSONSerialization.jsonObject(with: answer)
        edit(&document)
        return try JSONSerialization.data(withJSONObject: document)
    }

    func run(_ arguments: [String]) throws -> Data {
        try runUnversioned(arguments)
    }

    func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: run(arguments))
    }

    // MARK: Private

    private let lock = NSLock()
    private var asked: [[String]] = []

    private static let answersLock = NSLock()
    private static var answers: [String: Data] = [:]

    private static func answer(to arguments: [String], about bundle: URL) throws -> Data {
        let key = ([bundle.path] + arguments).joined(separator: "\n")
        answersLock.lock()
        let known = answers[key]
        answersLock.unlock()
        if let known {
            return known
        }
        let answer = try XCResultToolClient(bundleURL: bundle).runUnversioned(arguments)
        answersLock.lock()
        answers[key] = answer
        answersLock.unlock()
        return answer
    }
}
