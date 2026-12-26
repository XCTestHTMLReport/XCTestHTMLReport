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
/// Whether something decodes is always for XCResultKit to say, so its rules are
/// not repeated here.
struct LegacyLosses {
    typealias Object = [String: AnyObject]
    private typealias AnyReference = Reference<GenericReferencedObject>

    private var order: [String] = []
    private var counts: [String: Int] = [:]

    var isEmpty: Bool {
        order.isEmpty
    }

    /// `activity (2), start of an activity`
    var description: String {
        order.map { what in
            let count = counts[what] ?? 1
            return count == 1 ? what : "\(what) (\(count))"
        }.joined(separator: ", ")
    }

    // MARK: - The invocation record

    /// The runs that are not among the record's actions, and the references
    /// that are missing from those that are, each named with its position.
    static func inRecord(_ record: Object) -> (lostRuns: [String], other: [String]) {
        let actions = (record["actions"] as? Object)?["_values"] as? [Object] ?? []
        var lostRuns: [String] = []
        var other: [String] = []
        for (index, action) in actions.enumerated() {
            let position = "action \(index + 1) of \(actions.count)"
            guard typeName(of: action) == "ActionRecord", let decoded = ActionRecord(action) else {
                if mayHaveHadTests(action) {
                    let name = string("testPlanName", of: action) ?? string("title", of: action)
                    lostRuns.append("run of \(name ?? "unnamed test plan"), \(position)")
                }
                continue
            }
            var losses = LegacyLosses()
            let result = action["actionResult"] as? Object ?? [:]
            if LegacyResultReader.lostItsPlan(decoded.actionResult) {
                // Without tests an action still has a log, which the report
                // does not use.
                losses.check("logRef", of: result, as: AnyReference.self, "reference to the log")
            } else {
                // With tests counted, this is already a `missingTestPlan`.
                losses.check(
                    "testsRef", of: result, as: AnyReference.self, "reference to the tests"
                )
            }
            if !losses.isEmpty {
                other.append("\(losses.description), \(position)")
            }
        }
        return (lostRuns, other)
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
                losses.check("targetName", of: target, as: String.self, "name of a test target")
                let name = string("targetName", of: target) ?? "a test target"
                losses.checkTests("tests", of: target, in: name)
            }
        }
        return losses
    }

    /// The groups and tests in a target or a group.
    private mutating func checkTests(_ key: String, of parent: Object, in place: String) {
        for entry in values(key, of: parent, "tests of \(place)") {
            switch Self.typeName(of: entry) {
            case "ActionTestSummaryGroup":
                let name = Self.string("identifier", of: entry)
                    ?? Self.string("name", of: entry) ?? "a group"
                check("name", of: entry, as: String.self, "name of \(name)")
                check("identifier", of: entry, as: String.self, "identifier of \(name)")
                check("duration", of: entry, as: Double.self, "duration of \(name)")
                checkTests("subtests", of: entry, in: name)
            case "ActionTestMetadata":
                checkTest(entry, in: place)
            case "ActionTestSummary"
                where Self.string("name", of: parent) == ParsedGroup.systemFailureName:
                // How Xcode stores the row of a run that crashed or was
                // cancelled. XCResultKit does not read it, and the group alone
                // is already a `systemFailure`.
                break
            default:
                note("test in \(place)")
            }
        }
    }

    private mutating func checkTest(_ entry: Object, in place: String) {
        guard let metadata = ActionTestMetadata(entry) else {
            let name = Self.string("identifier", of: entry) ?? Self.string("name", of: entry)
            note(name.map { "test \($0)" } ?? "test in \(place)")
            return
        }
        let name = metadata.identifier ?? metadata.name ?? "a test in \(place)"
        check("name", of: entry, as: String.self, "name of \(name)")
        check("identifier", of: entry, as: String.self, "identifier of \(name)")
        check("duration", of: entry, as: Double.self, "duration of \(name)")
        // Otherwise this is already a `missingActivities`.
        if !LegacyResultReader.lostItsSummary(metadata) {
            check("summaryRef", of: entry, as: AnyReference.self, "reference to \(name)")
        }
    }

    // MARK: - One attempt of a test

    static func inSummary(_ summary: Object) -> LegacyLosses {
        var losses = LegacyLosses()
        // The reader takes the argument set from it, and nothing else.
        if !losses.values("arguments", of: summary, "arguments").isEmpty {
            losses.check("identifierURL", of: summary, as: String.self, "argument set")
        }
        let hasFailedActivity = losses.checkActivities("activitySummaries", of: summary)
        // The reader does not use them otherwise.
        if !hasFailedActivity {
            losses.checkFailures(of: summary)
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
        if let policy = summary["repetitionPolicySummary"] as? Object {
            losses.check("repetitionMode", of: policy, as: String.self, "repetition mode")
            // Only a retry run rescues a failure. The other modes make no
            // difference to the report.
            if policy["iteration"] == nil,
               ActionTestRepetitionPolicySummary(policy) == nil,
               string("repetitionMode", of: policy) == RepetitionMode.runRetryOnFailure.rawValue
            {
                losses.note("repetition mode")
            }
        }
        return losses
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
            // The reader takes the extension from it, or else from the type.
            let type = Self.string("uniformTypeIdentifier", of: attachment)
            if LegacyResultReader.filenameExtension(forUTI: type, filename: nil) == nil {
                check("filename", of: attachment, as: String.self, "file type of an attachment")
            }
            check("payloadRef", of: attachment, as: AnyReference.self, "content of an attachment")
        }
    }

    // MARK: - Decoding

    private mutating func note(_ what: String) {
        if counts[what] == nil {
            order.append(what)
        }
        counts[what, default: 0] += 1
    }

    /// Notes a field that is stored and does not decode.
    private mutating func check<T: XCResultObject>(
        _ key: String, of object: Object, as _: T.Type, _ what: String
    ) {
        if let stored = object[key], (stored as? Object).flatMap(T.init) == nil {
            note(what)
        }
    }

    /// Notes an object that does not decode, or decodes without its `field`,
    /// although it stores one.
    private mutating func check<T: XCResultObject>(
        _ field: String, inside key: String, of parent: Object, as _: T.Type, _ what: String,
        keepsField: (T) -> Bool
    ) {
        guard let stored = parent[key] else {
            return
        }
        guard let object = stored as? Object else {
            note(what)
            return
        }
        if object[field] != nil, T(object).map(keepsField) != true {
            note(what)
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
            let isKept = Self.typeName(of: entry) == String(describing: type) && T(own) != nil
            if !isKept {
                note(what)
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
            note(what)
        }
        return []
    }

    private static func typeName(of object: Object) -> String? {
        (object["_type"] as? Object)?["_name"] as? String
    }

    private static func string(_ key: String, of object: Object) -> String? {
        (object[key] as? Object).flatMap(String.init)
    }
}
