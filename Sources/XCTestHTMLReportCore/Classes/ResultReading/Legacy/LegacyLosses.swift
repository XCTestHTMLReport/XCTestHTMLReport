//
//  LegacyLosses.swift
//  XCTestHTMLReportCore
//
//  What XCResultKit drops from a stored object without saying so (#569).
//

import Foundation
import XCResultKit

/// Compares a stored object's JSON with what XCResultKit makes of it, and lists
/// what the report lacks because of the difference.
///
/// XCResultKit leaves out an array entry it cannot decode, and makes `nil` of an
/// optional field it cannot decode. It says so on stderr, but only in a debug
/// build. Its own objects then look like those of a bundle that never held the
/// data.
///
/// Only what `LegacyResultReader` uses is checked, and only what is stored. An
/// absent field is not a loss: the format makes many optional, and Xcode 26
/// leaves out an empty array. Nor is a field or type that the reader never asks
/// for. XCResultKit fails on some of those in every healthy bundle with test
/// tags or test arguments (`TestTag.anchors`, `TestValue.children`).
///
/// Whether something decodes is for XCResultKit to say, so its rules are not
/// repeated here. The exception is a number: XCResultKit makes 0 of any text.
struct LegacyLosses {
    typealias Object = [String: AnyObject]
    private typealias AnyReference = Reference<GenericReferencedObject>

    /// What was lost, and what was stored in its place if that is something this
    /// reader does not know.
    private struct Kind: Hashable {
        let what: String
        let unexpected: String?
    }

    private struct Tally {
        var count = 0
        var firstPlace: String?
        var places: Set<String> = []
    }

    private var order: [Kind] = []
    private var tallies: [Kind: Tally] = [:]
    /// The test, group or target that is being looked at.
    private var place: String?
    /// Whether a run is missing from the report altogether.
    private(set) var lacksRun = false

    var isEmpty: Bool {
        order.isEmpty
    }

    /// Whether something of a type or with a value this reader does not know was
    /// stored, as a newer Xcode may do.
    var hasUnexpected: Bool {
        order.contains { $0.unexpected != nil }
    }

    /// One line for each kind of loss, however often it occurred, such as
    /// `activity (7) of unexpected type Foo: Suite/testOne() and 2 more`.
    /// `advice` ends the lines about something unexpected.
    func descriptions(advice: String = "") -> [String] {
        order.map { kind in
            let tally = tallies[kind] ?? Tally()
            var line = kind.what
            if tally.count > 1 {
                line += " (\(tally.count))"
            }
            if let unexpected = kind.unexpected {
                line += " of unexpected \(unexpected)"
            }
            if let first = tally.firstPlace {
                line += ": \(first)"
            }
            if tally.places.count > 1 {
                line += " and \(tally.places.count - 1) more"
            }
            return kind.unexpected == nil ? line : line + advice
        }
    }

    mutating func add(_ other: LegacyLosses) {
        for kind in other.order {
            record(kind, other.tallies[kind] ?? Tally())
        }
        lacksRun = lacksRun || other.lacksRun
    }

    // MARK: - The invocation record

    /// The runs that are not among the record's actions, and the references
    /// that are missing from those that are, each on a line of its own that says
    /// which action of `bundle` it is.
    static func inRecord(_ record: Object, of bundle: String) -> LegacyLosses {
        let actions = (record["actions"] as? Object)?["_values"] as? [Object] ?? []
        var losses = LegacyLosses()
        for (index, action) in actions.enumerated() {
            let position = "action \(index + 1) of \(actions.count) in \(bundle)"
            guard typeName(of: action) == "ActionRecord", let decoded = ActionRecord(action) else {
                if mayHaveHadTests(action) {
                    let name = string("testPlanName", of: action) ?? string("title", of: action)
                    losses.note(
                        "run of \(name ?? "unnamed test plan"), \(position)",
                        unexpected: unexpectedType(of: action, not: "ActionRecord")
                    )
                    losses.lacksRun = true
                }
                continue
            }
            let result = action["actionResult"] as? Object ?? [:]
            if LegacyResultReader.lostItsPlan(decoded.actionResult) {
                // Without tests an action still has a log, which the report
                // does not use.
                losses.check(
                    "logRef", of: result, as: AnyReference.self,
                    "reference to the log, \(position)"
                )
            } else {
                // With tests counted, this is already a `missingTestPlan`.
                losses.check(
                    "testsRef", of: result, as: AnyReference.self,
                    "reference to the tests, \(position)"
                )
            }
        }
        return losses
    }

    /// Whether an action XCResultKit dropped would have been a run in the
    /// report. A build is not one, and says so by having no tests: see
    /// `LegacyResultReader.lostItsPlan`.
    private static func mayHaveHadTests(_ action: Object) -> Bool {
        guard let result = action["actionResult"] as? Object, result["testsRef"] == nil else {
            return true
        }
        guard let count = (result["metrics"] as? Object)?["testsCount"] else {
            return false
        }
        return (count as? Object).flatMap(Int.init) != 0
    }

    // MARK: - A test plan

    static func inPlan(_ plan: Object) -> LegacyLosses {
        var losses = LegacyLosses()
        let summaries = losses.entries(
            "summaries", of: plan, as: ActionTestPlanRunSummary.self,
            ignoring: ["testableSummaries"], "test plan configuration"
        )
        for summary in summaries {
            let targets = losses.entries(
                "testableSummaries", of: summary, as: ActionTestableSummary.self,
                ignoring: ["tests", "failureSummaries"], "test target"
            )
            for target in targets {
                losses.place = string("targetName", of: target)
                losses.check("targetName", of: target, as: String.self, "name of a test target")
                losses.checkTests("tests", of: target)
                losses.place = nil
            }
        }
        return losses
    }

    /// The groups and tests in a target or a group.
    private mutating func checkTests(_ key: String, of parent: Object) {
        let parentPlace = place
        for entry in values(key, of: parent, "tests of a group or target") {
            let isTest = Self.typeName(of: entry) == "ActionTestMetadata"
            place = Self.string("identifier", of: entry) ?? Self.string("name", of: entry)
                ?? parentPlace
            defer { place = parentPlace }
            switch Self.typeName(of: entry) {
            case "ActionTestSummaryGroup", "ActionTestMetadata":
                let what = isTest ? "test" : "group"
                let metadata = isTest ? ActionTestMetadata(entry) : nil
                guard !isTest || metadata != nil else {
                    note(what)
                    continue
                }
                check("name", of: entry, as: String.self, "name of a \(what)")
                check("identifier", of: entry, as: String.self, "identifier of a \(what)")
                check("duration", of: entry, as: Double.self, "duration of a \(what)")
                if let metadata {
                    checkStatus(metadata.testStatus)
                    // Otherwise this is already a `missingActivities`.
                    if !LegacyResultReader.lostItsSummary(metadata) {
                        check("summaryRef", of: entry, as: AnyReference.self, "reference to a test")
                    }
                }
                if !isTest {
                    checkTests("subtests", of: entry)
                }
            case "ActionTestSummary"
                where Self.string("name", of: parent) == ParsedGroup.systemFailureName:
                // How Xcode stores the row of a run that crashed or was
                // cancelled. XCResultKit does not read it, and the group alone
                // is already a `systemFailure`.
                break
            default:
                note("test", unexpected: Self.unexpectedType(of: entry, not: "ActionTestMetadata"))
            }
        }
    }

    /// A status the reader does not know is no failure in the report, whatever
    /// it stands for (#640).
    private mutating func checkStatus(_ stored: String) {
        if LegacyResultReader.status(stored) == .unknown {
            note("status of a test", unexpected: stored.isEmpty ? nil : "value \(stored)")
        }
    }

    // MARK: - One attempt of a test

    /// `test` names the test in the losses. `testHasFailed` says whether any of
    /// its attempts failed: see `checkRepetitionMode`.
    static func inSummary(
        _ summary: Object, of test: String, testHasFailed: Bool
    ) -> LegacyLosses {
        var losses = LegacyLosses()
        losses.place = test
        // The reader takes the argument set from the URL, and nothing else. The
        // arguments themselves are not in the report.
        let arguments = (summary["arguments"] as? Object)?["_values"] as? [Any] ?? []
        if !arguments.isEmpty {
            losses.check("identifierURL", of: summary, as: String.self, "argument set")
        }
        let hasFailedActivity = losses.checkActivities("activitySummaries", of: summary)
        // The reader does not use them otherwise.
        if !hasFailedActivity {
            losses.checkFailures(of: summary)
        }
        let expected = losses.entries(
            "expectedFailures", of: summary, as: ActionTestExpectedFailure.self,
            ignoring: ["failureSummary"], "expected failure"
        )
        for failure in expected {
            losses.check(
                "failureReason", of: failure, as: String.self, "reason of an expected failure"
            )
        }
        // XCResultKit wants fields of these two that the report does not show,
        // so they are lost only if they held one that it does.
        losses.check(
            "message", inside: "skipNoticeSummary", of: summary,
            as: ActionTestNoticeSummary.self, "skip reason"
        ) { $0.message != nil }
        losses.check(
            "iteration", inside: "repetitionPolicySummary", of: summary,
            as: ActionTestRepetitionPolicySummary.self, "repetition number"
        ) { _ in true }
        if testHasFailed, let policy = summary["repetitionPolicySummary"] as? Object {
            losses.checkRepetitionMode(of: policy)
        }
        return losses
    }

    /// The mode only decides whether a later attempt makes up for a failure, so
    /// it makes no difference to a test without one. Of the modes, only that of
    /// a retry run does.
    private mutating func checkRepetitionMode(of policy: Object) {
        let what = "repetition mode"
        check("repetitionMode", of: policy, as: String.self, what)
        guard let stored = Self.string("repetitionMode", of: policy), !stored.isEmpty else {
            return
        }
        guard let mode = RepetitionMode(rawValue: stored) else {
            note(what, unexpected: "value \(stored)")
            return
        }
        // The format lets a policy leave out the numbers XCResultKit insists on.
        if mode == .runRetryOnFailure, policy["iteration"] == nil,
           ActionTestRepetitionPolicySummary(policy) == nil
        {
            note(what)
        }
    }

    /// Returns whether one of the activities that remain is itself a failure.
    private mutating func checkActivities(_ key: String, of parent: Object) -> Bool {
        var hasFailure = false
        let activities = entries(
            key, of: parent, as: ActionTestActivitySummary.self,
            ignoring: ["attachments", "subactivities"], "activity"
        )
        for activity in activities {
            check("start", of: activity, as: Date.self, "start of an activity")
            _ = entries("failureSummaryIDs", of: activity, as: String.self, "place of a failure")
            checkAttachments(of: activity)
            let isFailure = Self.string("activityType", of: activity)
                == LegacyResultReader.failureActivityType
            let holdsFailure = checkActivities("subactivities", of: activity)
            hasFailure = hasFailure || isFailure || holdsFailure
        }
        return hasFailure
    }

    private mutating func checkFailures(of summary: Object) {
        let failures = entries(
            "failureSummaries", of: summary, as: ActionTestFailureSummary.self,
            ignoring: ["attachments"], "failure"
        )
        for failure in failures {
            check("message", of: failure, as: String.self, "message of a failure")
            check("issueType", of: failure, as: String.self, "type of a failure")
            check("detailedDescription", of: failure, as: String.self, "details of a failure")
            check("fileName", of: failure, as: String.self, "file of a failure")
            check("lineNumber", of: failure, as: Int.self, "line of a failure")
            check("timestamp", of: failure, as: Date.self, "time of a failure")
            checkAttachments(of: failure)
        }
    }

    private mutating func checkAttachments(of parent: Object) {
        let attachments = entries(
            "attachments", of: parent, as: ActionTestAttachment.self, "attachment"
        )
        for attachment in attachments {
            check("name", of: attachment, as: String.self, "name of an attachment")
            // The attachment's type otherwise gives the extension, and it may
            // be another one.
            check("filename", of: attachment, as: String.self, "file name of an attachment")
            check("payloadRef", of: attachment, as: AnyReference.self, "content of an attachment")
            // Read as 0, it could excuse an attachment that lost its bytes, so
            // nothing but digits will do.
            check("payloadSize", of: attachment, as: Int.self, "size of an attachment") {
                ($0["_value"] as? String).flatMap(UInt.init) == nil
            }
        }
    }

    // MARK: - Decoding

    private mutating func note(_ what: String, unexpected: String? = nil) {
        record(
            Kind(what: what, unexpected: unexpected),
            Tally(count: 1, firstPlace: place, places: place.map { [$0] } ?? [])
        )
    }

    private mutating func record(_ kind: Kind, _ new: Tally) {
        if tallies[kind] == nil {
            order.append(kind)
        }
        // Taken out while it changes, so that the set is not copied.
        var tally = tallies.removeValue(forKey: kind) ?? Tally()
        tally.count += new.count
        tally.firstPlace = tally.firstPlace ?? new.firstPlace
        tally.places.formUnion(new.places)
        tallies[kind] = tally
    }

    /// Notes a field that is stored and does not decode.
    private mutating func check<T: XCResultObject>(
        _ key: String, of object: Object, as type: T.Type, _ what: String,
        isDamaged: (Object) -> Bool = Self.isDamagedNumber
    ) {
        guard let stored = object[key] else {
            return
        }
        let own = stored as? Object ?? [:]
        if T(own) == nil {
            note(what, unexpected: Self.unexpectedType(of: own, not: Self.name(of: type)))
        } else if type == Double.self || type == Int.self, isDamaged(own) {
            note(what)
        }
    }

    /// Whether XCResultKit makes 0, or another wrong number, of a text that is
    /// none. Xcode writes `86`, `0.0034` and `1.5e-05`. Whatever else can be read
    /// as a number passes, for an `Int` too, and so does an empty text, which
    /// holds nothing to lose: a false alarm is worse than a missed case.
    static func isDamagedNumber(_ object: Object) -> Bool {
        let text = (object["_value"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        return !text.isEmpty && Double(text) == nil
    }

    /// Notes an object that does not decode, or decodes without its `field`, if
    /// it stores one or is of a type this reader does not know.
    private mutating func check<T: XCResultObject>(
        _ field: String, inside key: String, of parent: Object, as type: T.Type, _ what: String,
        keepsField: (T) -> Bool
    ) {
        guard let stored = parent[key] else {
            return
        }
        let object = stored as? Object ?? [:]
        let unexpected = Self.unexpectedType(of: object, not: Self.name(of: type))
        guard T(object).map(keepsField) == true else {
            if object[field] != nil || object.isEmpty || unexpected != nil {
                note(what, unexpected: unexpected)
            }
            return
        }
        if Self.typeName(of: object[field] as? Object ?? [:]) == "Int" {
            check(field, of: object, as: Int.self, what)
        }
    }

    /// The entries of an array that XCResultKit keeps. The others are noted.
    /// `ignoring` names nested arrays, which cannot make an entry fail and would
    /// be decoded once for each level above them.
    private mutating func entries<T: XCResultObject>(
        _ key: String, of parent: Object, as type: T.Type, ignoring nested: [String] = [],
        _ what: String
    ) -> [Object] {
        values(key, of: parent, what).filter { entry in
            var own = entry
            nested.forEach { own[$0] = nil }
            let isKept = Self.typeName(of: entry) == Self.name(of: type) && T(own) != nil
            if !isKept {
                note(what, unexpected: Self.unexpectedType(of: entry, not: Self.name(of: type)))
            }
            return isKept
        }
    }

    /// An array's entries. Xcode 26 leaves an empty array out of its parent, and
    /// 27.1 stores one without `_values`. Anything else that XCResultKit reads
    /// as empty held something.
    private mutating func values(
        _ key: String, of parent: Object, _ what: String
    ) -> [Object] {
        guard let stored = parent[key] else {
            return []
        }
        let array = stored as? Object ?? [:]
        if let values = array["_values"] as? [Object] {
            return values
        }
        if array["_values"] != nil || Self.typeName(of: array) != "Array" {
            note(what, unexpected: Self.unexpectedType(of: array, not: "Array"))
        }
        return []
    }

    /// `type Foo` for an object of another type than `expected`.
    private static func unexpectedType(of object: Object, not expected: String) -> String? {
        typeName(of: object).flatMap { $0 == expected ? nil : "type \($0)" }
    }

    /// The name the format has for one of XCResultKit's types.
    private static func name<T>(of type: T.Type) -> String {
        type == AnyReference.self ? "Reference" : String(describing: type)
    }

    private static func typeName(of object: Object) -> String? {
        (object["_type"] as? Object)?["_name"] as? String
    }

    private static func string(_ key: String, of object: Object) -> String? {
        (object[key] as? Object).flatMap(String.init)
    }
}
