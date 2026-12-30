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
            ("ActionTestAttachment", "payloadSize"),
            ("ActionTestFailureSummary", "message"),
            ("ActionTestFailureSummary", "detailedDescription"),
            ("ActionTestSummary", "skipNoticeSummary"),
            ("ActionTestSummary", "expectedFailures"),
            ("ActionTestExpectedFailure", "failureReason"),
            ("ActionTestExpectedFailure", "failureSummary"),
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
            ("ActionTestActivitySummary", "title", "activity"),
            ("ActionTestActivitySummary", "activityType", "activity"),
            ("ActionTestActivitySummary", "uuid", "activity"),
            ("ActionTestAttachment", "uniformTypeIdentifier", "attachment"),
            ("ActionTestAttachment", "lifetime", "attachment"),
            ("ActionTestFailureSummary", "uuid", "failure"),
            ("ActionTestNoticeSummary", "fileName", "skip reason"),
            ("ActionTestNoticeSummary", "lineNumber", "skip reason"),
            ("ActionTestMetadata", "testStatus", "test"),
        ] {
            try assertFault("TestResults", type, key, expected)
        }
        try assertFault(
            "RetryResults", "ActionTestRepetitionPolicySummary", "totalIterations",
            "repetition number"
        )
    }

    /// Each of these leaves the object in the report without the field.
    func testADroppedFieldIsAFault() throws {
        for (type, key, expected) in [
            ("ActionTestActivitySummary", "start", "start of an activity"),
            ("ActionTestActivitySummary", "attachments", "attachment"),
            ("ActionTestFailureSummary", "attachments", "attachment"),
            ("ActionTestAttachment", "name", "name of an attachment"),
            ("ActionTestAttachment", "filename", "file name of an attachment"),
            ("ActionTestAttachment", "payloadRef", "content of an attachment"),
            ("ActionTestAttachment", "payloadSize", "size of an attachment"),
            ("ActionTestFailureSummary", "message", "message of a failure"),
            ("ActionTestFailureSummary", "issueType", "type of a failure"),
            ("ActionTestFailureSummary", "detailedDescription", "details of a failure"),
            ("ActionTestFailureSummary", "fileName", "file of a failure"),
            ("ActionTestFailureSummary", "lineNumber", "line of a failure"),
            ("ActionTestFailureSummary", "timestamp", "time of a failure"),
            ("ActionTestNoticeSummary", "message", "skip reason"),
            ("ActionTestSummary", "activitySummaries", "activity"),
            ("ActionTestSummary", "expectedFailures", "expected failure"),
            ("ActionTestExpectedFailure", "failureReason", "reason of an expected failure"),
            ("ActionTestMetadata", "name", "name of a test"),
            ("ActionTestMetadata", "identifier", "identifier of a test"),
            ("ActionTestMetadata", "duration", "duration of a test"),
            ("ActionTestSummaryGroup", "name", "name of a group"),
            ("ActionTestSummaryGroup", "identifier", "identifier of a group"),
            ("ActionTestSummaryGroup", "duration", "duration of a group"),
            ("ActionTestSummaryGroup", "subtests", "tests of a group or target"),
            ("ActionTestableSummary", "targetName", "name of a test target"),
            ("ActionTestableSummary", "tests", "tests of a group or target"),
            ("ActionResult", "logRef", "reference to the log, action 1 of 1 in "),
        ] {
            try assertFault("TestResults", type, key, expected)
        }
        try assertFault(
            "RetryResults", "ActionTestRepetitionPolicySummary", "repetitionMode",
            "repetition mode"
        )
    }

    func testAnEntryOfAnotherTypeIsAFault() throws {
        for (type, expected) in [
            ("ActionTestActivitySummary", "activity"),
            ("ActionTestFailureSummary", "failure"),
            ("ActionTestExpectedFailure", "expected failure"),
            ("ActionTestMetadata", "test"),
            ("ActionTestableSummary", "test target"),
        ] {
            let read = try read("TestResults", damaging: type) {
                $0["_type"] = ["_name": "Unheard"]
            }
            assertOnlyUndecodable(read, startingWith: expected, type)
            let details = read.faults.map(\.detail)
            XCTAssertTrue(details.contains { $0.contains(" of unexpected type Unheard") }, type)
        }
    }

    /// An action, a test and a step each point to something else.
    func testADroppedReferenceIsAFault() throws {
        // With tests counted, the first is already a `missingTestPlan`.
        let action = try readTwoRuns { second in
            var result = second["actionResult"] as? JSON ?? [:]
            result["testsRef"] = Self.unreadable
            result["metrics"] = ["_type": ["_name": "ResultMetrics"]]
            second["actionResult"] = result
        }
        assertOnlyUndecodable(action, startingWith: "reference to the tests, action 2 of 2", "")

        // With activities counted, this one is already a `missingActivities`.
        let test = try read("SanityResults", damaging: "ActionTestMetadata") {
            $0["summaryRef"] = Self.unreadable
            $0["activitySummariesCount"] = nil
            $0["failureSummariesCount"] = nil
        }
        assertOnlyUndecodable(test, startingWith: "reference to a test", "")

        XCTAssertEqual(
            losses(["activitySummaries": array([activity(["failureSummaryIDs": array([
                Self.unreadable,
            ])])])]),
            ["place of a failure of unexpected type Unheard: T"]
        )
    }

    // MARK: - Numbers

    /// XCResultKit makes 0 of each, or of the digits it starts with.
    func testADamagedNumberIsAFault() throws {
        for (fixture, type, key, expected) in [
            ("SanityResults", "ActionTestMetadata", "duration", "duration of a test"),
            ("SanityResults", "ActionTestSummaryGroup", "duration", "duration of a group"),
            ("TestResults", "ActionTestFailureSummary", "lineNumber", "line of a failure"),
            ("TestResults", "ActionTestAttachment", "payloadSize", "size of an attachment"),
            (
                "RetryResults", "ActionTestRepetitionPolicySummary", "iteration",
                "repetition number"
            ),
        ] {
            for text in ["x", "x.08", "1x", "0.0x8", "1,5"] {
                let damaged = try read(fixture, damaging: type) { object in
                    var number = object[key] as? JSON ?? [:]
                    number["_value"] = text
                    object[key] = number
                }
                assertOnlyUndecodable(damaged, startingWith: expected, "\(type).\(key) \(text)")
            }
        }
    }

    /// A size is only ever written in digits, and a wrong one may hide that an
    /// attachment has lost its bytes. So more counts as damaged here.
    func testASizeThatIsNoWholeNumberIsAFault() throws {
        for text in ["", " ", "nan", "-1", "1.5"] {
            let damaged = try read("SanityResults", damaging: "ActionTestAttachment") {
                $0["payloadSize"] = self.int(text)
            }
            assertOnlyUndecodable(damaged, startingWith: "size of an attachment", "'\(text)'")
        }
        for text in ["0", "5", "4294967296"] {
            let sound = try read("SanityResults", damaging: "ActionTestAttachment") {
                $0["payloadSize"] = self.int(text)
            }
            XCTAssertEqual(sound.faults, [], text)
        }
    }

    /// Xcode 26 and 27.1 write the first three. The rest is what else may stand
    /// for a number, or for none.
    func testWhateverCanBeANumberIsNoFault() {
        for text in [
            "86", "0.003403902053833008", "1.5020370483398438e-05",
            "0", "0.0", "-0.0", "-1", "-2.5e-07", "1E+16", "1e16", "5e-324", "1e-400", "1e400",
            "9223372036854775807", "18446744073709551615", "nan", "inf", "-inf", "", " ", " 3 ",
        ] {
            XCTAssertFalse(LegacyLosses.isDamagedNumber(["_value": text as AnyObject]), text)
        }
        XCTAssertFalse(LegacyLosses.isDamagedNumber([:]))
    }

    // MARK: - Repetition mode

    func testAnUnknownRepetitionModeIsAFaultWhereAFailureDependsOnIt() throws {
        let read = try read("RetryResults", damaging: "ActionTestRepetitionPolicySummary") {
            $0["repetitionMode"] = self.string("RunSomehow")
        }
        XCTAssertEqual(read.faults.map(\.kind), [.undecodableData])
        let detail = try XCTUnwrap(read.faults.first?.detail)
        XCTAssertTrue(
            detail.hasPrefix("repetition mode (4) of unexpected value RunSomehow: RetryTests/"),
            detail
        )
        XCTAssertTrue(detail.contains(" and 1 more"), "only the two tests that failed: \(detail)")
    }

    /// Another target can have a test of the same name, and its failure says
    /// nothing about this one.
    func testTheFailureOfAnotherTargetDoesNotCount() throws {
        let tool = try EditingTool(bundle: fixture("RetryResults"))
        tool.edit = { document in
            document = Self.editing("ActionTestRepetitionPolicySummary", in: document) {
                $0["repetitionMode"] = self.string("RunSomehow")
            }
            document = Self.editing("ActionTestPlanRunSummary", in: document) { summary in
                guard var targets = summary["testableSummaries"] as? JSON,
                      let target = (targets["_values"] as? [JSON])?.first
                else {
                    return
                }
                let passed = Self.editing("ActionTestMetadata", in: target) {
                    $0["testStatus"] = self.string("Success")
                }
                targets["_values"] = [target, passed]
                summary["testableSummaries"] = targets
            }
        }
        let read = read(with: tool)
        XCTAssertEqual(read.result?.runs.first?.testables.count, 2)
        XCTAssertEqual(read.faults.count, 1)
        let detail = try XCTUnwrap(read.faults.first?.detail)
        XCTAssertTrue(
            detail.hasPrefix("repetition mode (4) "),
            "only the first target's: \(detail)"
        )
    }

    func testEveryModeXcodeWritesIsKnown() {
        for mode in ["RunRetryOnFailure", "RunUntilFailure", "FixedIterations"] {
            XCTAssertEqual(losses(["repetitionPolicySummary": policy([
                "repetitionMode": string(mode),
                "iteration": int("1"), "totalIterations": int("2"),
            ])]), [], mode)
        }
    }

    func testAPolicyOrSkipNoticeOfAnotherTypeIsAFault() throws {
        for (fixture, type, key, expected) in [
            (
                "RetryResults", "ActionTestSummary", "repetitionPolicySummary",
                "repetition number"
            ),
            ("TestResults", "ActionTestSummary", "skipNoticeSummary", "skip reason"),
        ] {
            let read = try read(fixture, damaging: type) { object in
                if object[key] != nil {
                    object[key] = ["_type": ["_name": "Unheard"], "text": self.string("why")]
                }
            }
            assertOnlyUndecodable(
                read, startingWith: "\(expected)", "\(key)"
            )
            XCTAssertTrue(try XCTUnwrap(read.faults.first).detail.contains("type Unheard"))
        }
        // XCResultKit does not look at the type, so this one loses nothing.
        XCTAssertEqual(losses(["skipNoticeSummary": [
            "_type": ["_name": "Unheard"], "message": string("why"),
            "fileName": string(""), "lineNumber": int("0"),
        ] as AnyObject]), [])
    }

    // MARK: - What a newer Xcode may have written

    func testSomethingUnexpectedIsOneLineWithTheWayOut() throws {
        let tool = try EditingTool(bundle: fixture("TestResults"))
        tool.edit = { document in
            document = Self.editing("ActionTestActivitySummary", in: document) {
                $0["_type"] = ["_name": "Unheard"]
            }
        }
        let faults = read(with: tool).faults
        XCTAssertEqual(faults.count, 1, "\(faults)")
        let detail = try XCTUnwrap(faults.first?.detail)
        XCTAssertTrue(detail.hasPrefix("activity ("), detail)
        XCTAssertTrue(detail.hasSuffix(
            " more. A newer Xcode may have written it; try --result-reader modern"
        ), detail)
        XCTAssertEqual(tool.requests.filter { $0.contains("test-results") }.count, 1)

        // The way out is the modern reader, which has to be able to read it.
        tool.failsModernReader = true
        let other = try XCTUnwrap(read(with: tool).faults.first?.detail)
        XCTAssertTrue(other.hasSuffix(" more. A newer Xcode may have written it"), other)
    }

    /// Damage is not the work of a newer Xcode, and is not worth a call.
    func testDamageHasNoSuchAdvice() throws {
        let tool = try EditingTool(bundle: fixture("SanityResults"))
        tool.edit = { document in
            document = Self.editing("ActionTestActivitySummary", in: document) {
                $0["title"] = nil
            }
        }
        let faults = read(with: tool).faults
        XCTAssertEqual(faults.count, 1)
        XCTAssertFalse(try XCTUnwrap(faults.first).detail.contains("Xcode"))
        XCTAssertFalse(tool.requests.contains { $0.contains("test-results") })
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
}

// MARK: - Status

extension LegacyLossesTests {
    /// It does not count as a failure, so the totals alone would hide one (#640).
    func testAnUnknownStatusIsAFault() throws {
        var failures = 0
        let read = try read("TestResults", damaging: "ActionTestMetadata") { test in
            if (test["testStatus"] as? JSON)?["_value"] as? String == "Failure" {
                failures += 1
                test["testStatus"] = self.string("Failurx")
            }
        }
        XCTAssertGreaterThan(failures, 1)
        XCTAssertEqual(read.faults.map(\.kind), [.undecodableData])
        let detail = try XCTUnwrap(read.faults.first?.detail)
        XCTAssertTrue(
            detail.hasPrefix("status of a test (\(failures)) of unexpected value Failurx: "), detail
        )
        XCTAssertTrue(
            detail.hasSuffix(". A newer Xcode may have written it; try --result-reader modern"),
            detail
        )
    }

    func testAnEmptyStatusIsAFault() throws {
        let read = try read("SanityResults", damaging: "ActionTestMetadata") {
            $0["testStatus"] = self.string("")
        }
        XCTAssertEqual(read.faults.map(\.kind), [.undecodableData])
        let detail = try XCTUnwrap(read.faults.first?.detail)
        XCTAssertTrue(detail.hasPrefix("status of a test: "), detail)
    }

    func testEveryStatusXcodeWritesIsKnown() throws {
        for status in ["Success", "Failure", "Expected Failure", "Skipped"] {
            let read = try read("SanityResults", damaging: "ActionTestMetadata") {
                $0["testStatus"] = self.string(status)
            }
            XCTAssertEqual(read.faults, [], status)
        }
    }
}

// MARK: - Documents Xcode does not write into the fixtures

extension LegacyLossesTests {
    /// Xcode stores the row of a crash as a whole summary, which XCResultKit
    /// does not read. The group around it already makes the tool exit 3.
    func testOnlyTheRowOfACrashMayBeAnInlineSummary() {
        let row: JSON = ["_type": ["_name": "ActionTestSummary"]]
        XCTAssertEqual(planLosses(group: "System Failures", holding: row), [])
        XCTAssertEqual(
            planLosses(group: "Suite", holding: row),
            ["test of unexpected type ActionTestSummary: Suite"]
        )
    }

    /// Before xcresulttool 3.39 a failure was an activity, and the reader does
    /// not use the failure summaries of such a bundle.
    func testFailuresThatAreAlsoActivitiesAreNotMissed() {
        let failures = array([["_type": ["_name": "ActionTestFailureSummary"]]])
        for (type, expected) in [
            (LegacyResultReader.failureActivityType, []), ("other", ["failure: T"]),
        ] {
            XCTAssertEqual(losses([
                "failureSummaries": failures,
                "activitySummaries": array([activity(["activityType": string(type)])]),
            ]), expected)
        }
    }

    /// The format lets a policy leave out the numbers XCResultKit insists on.
    /// Only the mode of a retry run then changes what the report says, and only
    /// for a test that failed.
    func testAPolicyWithoutANumberLosesOnlyTheRetryMode() {
        for (mode, expected) in [
            ("RunUntilFailure", []), ("FixedIterations", []),
            ("RunRetryOnFailure", ["repetition mode: T"]),
        ] {
            let summary = ["repetitionPolicySummary": policy(["repetitionMode": string(mode)])]
            XCTAssertEqual(losses(summary), expected, mode)
            XCTAssertEqual(losses(summary, testHasFailed: false), [], mode)
        }
    }

    func testTheArgumentSetCountsOnlyForATestWithArguments() {
        var summary: LegacyLosses.Object = ["identifierURL": string("test://a") as AnyObject]
        summary["arguments"] = array([["_type": ["_name": "TestArgument"]]])
        XCTAssertEqual(losses(summary), [])
        summary["identifierURL"] = Self.unreadable as AnyObject
        XCTAssertEqual(losses(summary), ["argument set of unexpected type Unheard: T"])
        summary["arguments"] = array([])
        XCTAssertEqual(losses(summary), [])
    }

    /// The report never shows the arguments.
    func testHowArgumentsAreStoredIsNoFault() throws {
        for stored in [Self.unreadable, "text", [
            "_type": ["_name": "Array"],
            "_values": 1,
        ]] as [Any] {
            let read = try read("TestResults", damaging: "ActionTestSummary") {
                $0["arguments"] = stored
            }
            XCTAssertEqual(read.faults, [])
        }
    }

    func testEqualLossesAreOneLine() {
        let broken: JSON = ["_type": ["_name": "ActionTestActivitySummary"]]
        var all = LegacyLosses()
        for test in ["A", "B", "A", "C"] {
            all.add(LegacyLosses.inSummary(
                ["activitySummaries": array([broken, broken])], of: test, testHasFailed: false
            ))
        }
        XCTAssertEqual(all.descriptions(advice: "!"), ["activity (8): A and 2 more"])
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
        _ fixture: String, _ type: String, _ key: String, _ expected: String
    ) throws {
        let read = try read(fixture, damaging: type) { $0[key] = Self.unreadable }
        assertOnlyUndecodable(read, startingWith: expected, "\(type).\(key)")
    }

    func assertOnlyUndecodable(_ read: Read, startingWith expected: String, _ message: String) {
        XCTAssertEqual(Set(read.faults.map(\.kind)), [.undecodableData], message)
        XCTAssertTrue(
            read.faults.contains { $0.detail.hasPrefix(expected) }, "\(message): \(read.faults)"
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

    func planLosses(group: String, holding entry: JSON) -> [String] {
        LegacyLosses.inPlan(["summaries": array([[
            "_type": ["_name": "ActionTestPlanRunSummary"],
            "testableSummaries": array([[
                "_type": ["_name": "ActionTestableSummary"],
                "tests": array([[
                    "_type": ["_name": "ActionTestSummaryGroup"],
                    "name": string(group), "subtests": array([entry]),
                ]]),
            ]]),
        ]])]).descriptions()
    }

    /// What one attempt of the test `T` lacks.
    func losses(_ summary: LegacyLosses.Object, testHasFailed: Bool = true) -> [String] {
        LegacyLosses.inSummary(summary, of: "T", testHasFailed: testHasFailed).descriptions()
    }

    func activity(_ fields: JSON) -> JSON {
        [
            "_type": ["_name": "ActionTestActivitySummary"], "title": string("step"),
            "uuid": string("1"), "activityType": string("other"),
        ].merging(fields) { $1 }
    }

    func policy(_ fields: JSON) -> AnyObject {
        fields
            .merging(["_type": ["_name": "ActionTestRepetitionPolicySummary"]]) { $1 } as AnyObject
    }

    func int(_ value: String) -> JSON {
        ["_type": ["_name": "Int"], "_value": value]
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
    var failsModernReader = false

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

    /// The modern reader's commands, which are not edited.
    func run(_ arguments: [String]) throws -> Data {
        lock.lock()
        asked.append(arguments)
        lock.unlock()
        guard !failsModernReader else {
            throw XCResultToolError.executionFailed(arguments: arguments, status: 1, stderr: "")
        }
        return try XCResultToolClient(bundleURL: bundle).run(arguments)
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
