//
//  LegacyPlaceholders.swift
//  XCTestHTMLReportCore
//
//  The groups Xcode stores although no test ran in them (#572, #629, #631).
//

import Foundation

/// Takes placeholder groups out of a stored test plan.
///
/// Xcode stores "All tests" or "Selected tests" for the XCTest half of every
/// target, and inside it the bundle and the classes it looked at, whether or
/// not a test ran: `-skip-testing` may have filtered them all out, or the
/// target may have only Swift Testing suites. The report counts a group with
/// nothing in it as a passed test, so each of these was one too many.
///
/// An empty class is only known to be a placeholder under "Selected tests".
/// Under "All tests" nothing was filtered, and the class is there because its
/// `setUp` raised an exception: XCTest runs none of its tests then, and Xcode
/// stores no failure, so the empty class is all there is to see of it. In a
/// filtered or relaunched run the two look the same, and the class is lost.
///
/// An empty Swift Testing suite stands for no test either: it declares none, or
/// none was left to run. It is beside the level Xcode adds, where no XCTest
/// class can be, or nested in another suite. If an issue in one of its traits
/// kept its tests from running, the process crashed and the target has failed.
/// If the trait just did not run them, nothing stored tells.
///
/// With parallel testing Xcode does not add that level. An empty group right
/// under the target may then be a class that raised, so it only goes if the
/// action's log says that nothing ran in it and nothing went wrong: see
/// `LegacySuiteLog`.
///
/// This reads the stored JSON, not XCResultKit's objects, because XCResultKit
/// drops an entry it cannot decode. There, a class whose tests could not be
/// read looks like one that had none; here it does not, and it stays.
enum LegacyPlaceholders {
    typealias Object = [String: AnyObject]
    typealias RanNothing = (
        _ suite: String, _ displayName: String?, _ target: String
    ) -> Bool

    /// `ranNothing` gets the identifier of an empty group, the display name if it
    /// is a Swift Testing suite with one, and the name of its target. It is only
    /// asked about a group that the plan does not explain.
    static func removed(
        from plan: Object,
        ranNothing: RanNothing = { _, _, _ in false }
    ) -> Object {
        replacing("summaries", of: plan) { summary in
            replacing("testableSummaries", of: summary) {
                removed(fromTarget: $0, ranNothing: ranNothing)
            }
        }
    }

    /// A target that could not run keeps everything. Xcode records a failure of
    /// the target itself when its process crashed or exited, its bundle did not
    /// load, or the run was cancelled before its tests were done. It records
    /// none when a class `setUp` raised an exception. The log is no help here:
    /// it has the same count for a class that crashed as for one filtered out.
    ///
    /// A target left with nothing is still listed, without tests. Xcode stores
    /// it like that itself when it runs targets in parallel.
    private static func removed(
        fromTarget target: Object, ranNothing: RanNothing
    ) -> Object {
        guard
            values("failureSummaries", of: target).isEmpty,
            !values("tests", of: target).contains(where: holdsSystemFailures)
        else {
            return target
        }
        let hasWrapper = values("tests", of: target).contains(where: isWrapper)
        return replacing("tests", of: target) { entry in
            guard isWrapper(entry) else {
                if !hasWrapper, isGroup(entry), isEmpty(entry),
                   let suite = string("identifier", of: entry),
                   let name = string("targetName", of: target),
                   ranNothing(suite, string("summary", of: entry), name)
                {
                    return nil
                }
                return withoutEmptySuites(entry, isSuite: hasWrapper)
            }
            let isFiltered = string("name", of: entry) == "Selected tests"
            return withoutEmptyGroups(entry, removingClasses: isFiltered)
        }
    }

    /// At any depth, like `ParsedGroup.systemFailureGroups`: that group makes the
    /// tool exit 3, so it must not be lost here.
    private static func holdsSystemFailures(_ entry: Object) -> Bool {
        string("name", of: entry) == ParsedGroup.systemFailureName
            || values("subtests", of: entry).contains(where: holdsSystemFailures)
    }

    /// Whether a target's top-level entry is the level Xcode adds. A Swift
    /// Testing suite can be displayed under the same name, but its identifier is
    /// its type's.
    private static func isWrapper(_ entry: Object) -> Bool {
        ["All tests", "Selected tests"].contains(string("name", of: entry))
            && string("identifier", of: entry) == string("name", of: entry)
    }

    /// `nil` for a group with no test at any depth. Anything that is not a
    /// group stays, known or not. The wrapper is level 0, the test bundle in it
    /// level 1, and the classes come below, nested if `defaultTestSuite` says so.
    private static func withoutEmptyGroups(
        _ entry: Object, level: Int = 0, removingClasses: Bool
    ) -> Object? {
        guard isGroup(entry) else {
            return entry
        }
        let group = replacing("subtests", of: entry) {
            withoutEmptyGroups($0, level: level + 1, removingClasses: removingClasses)
        }
        return isEmpty(group) && (level < 2 || removingClasses) ? nil : group
    }

    /// The same for an entry outside the wrapper. One that may be an XCTest
    /// class stays if it was stored empty. If it held suites, it is one.
    private static func withoutEmptySuites(_ entry: Object, isSuite: Bool) -> Object? {
        guard isGroup(entry) else {
            return entry
        }
        let group = replacing("subtests", of: entry) {
            withoutEmptySuites($0, isSuite: isNestedSuite($0, in: entry))
        }
        let mayBeClass = !isSuite && isEmpty(entry)
        return isEmpty(group) && !mayBeClass ? nil : group
    }

    /// Whether a group in another is a Swift Testing suite. "Inner" in "Outer"
    /// is then "Outer/Inner". A nested XCTest suite has its name as identifier,
    /// whatever it is in, and that name may be anything.
    private static func isNestedSuite(_ entry: Object, in parent: Object) -> Bool {
        guard
            let identifier = string("identifier", of: entry),
            let outer = string("identifier", of: parent)
        else {
            return false
        }
        return identifier.hasPrefix(outer + "/") && identifier != string("name", of: entry)
    }

    private static func isGroup(_ entry: Object) -> Bool {
        (entry["_type"] as? Object)?["_name"] as? String == "ActionTestSummaryGroup"
    }

    private static func isEmpty(_ group: Object) -> Bool {
        values("subtests", of: group).isEmpty && values("failureSummaries", of: group).isEmpty
    }

    // MARK: The format's envelopes

    private static func string(_ key: String, of object: Object) -> String? {
        (object[key] as? Object)?["_value"] as? String
    }

    private static func values(_ key: String, of object: Object) -> [Object] {
        (object[key] as? Object)?["_values"] as? [Object] ?? []
    }

    /// The object with each entry of one array replaced, or left out for `nil`.
    private static func replacing(
        _ key: String, of object: Object, with transform: (Object) -> Object?
    ) -> Object {
        guard var array = object[key] as? Object, let values = array["_values"] as? [Object] else {
            return object
        }
        array["_values"] = values.compactMap(transform) as AnyObject
        var object = object
        object[key] = array as AnyObject
        return object
    }
}
