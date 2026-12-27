//
//  LegacyPlaceholders.swift
//  XCTestHTMLReportCore
//
//  The groups Xcode stores although no test ran in them (#572, #629).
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
///
/// With parallel testing Xcode does not add that level. An empty group right
/// under the target may then be a class that raised, so it stays.
///
/// This reads the stored JSON, not XCResultKit's objects, because XCResultKit
/// drops an entry it cannot decode. There, a class whose tests could not be
/// read looks like one that had none; here it does not, and it stays.
enum LegacyPlaceholders {
    typealias Object = [String: AnyObject]

    static func removed(from plan: Object) -> Object {
        replacing("summaries", of: plan) { summary in
            replacing("testableSummaries", of: summary, with: removed(fromTarget:))
        }
    }

    /// A target that could not run keeps everything. Xcode records a failure of
    /// the target itself when its process crashed or exited, its bundle did not
    /// load, or the run was cancelled before its tests were done. It records
    /// none when a class `setUp` raised an exception.
    ///
    /// A target left with nothing is still listed, without tests. Xcode stores
    /// it like that itself when it runs targets in parallel.
    private static func removed(fromTarget target: Object) -> Object {
        guard
            values("failureSummaries", of: target).isEmpty,
            !values("tests", of: target).contains(where: holdsSystemFailures)
        else {
            return target
        }
        let hasWrapper = values("tests", of: target).contains(where: isWrapper)
        return replacing("tests", of: target) { entry in
            guard isWrapper(entry) else {
                return withoutEmptyGroups(entry, keepingClassesAt: hasWrapper ? nil : 0)
            }
            // The test bundle is level 1, and its classes are level 2.
            let isFiltered = string("name", of: entry) == "Selected tests"
            return withoutEmptyGroups(entry, keepingClassesAt: isFiltered ? nil : 2)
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
    /// group stays, known or not. So does a group stored empty at `classLevel`,
    /// counted from the target's own entries: it may be a class that raised. A
    /// class holds no groups, so one that held some is a suite.
    private static func withoutEmptyGroups(
        _ entry: Object, level: Int = 0, keepingClassesAt classLevel: Int?
    ) -> Object? {
        guard (entry["_type"] as? Object)?["_name"] as? String == "ActionTestSummaryGroup" else {
            return entry
        }
        let group = replacing("subtests", of: entry) {
            withoutEmptyGroups($0, level: level + 1, keepingClassesAt: classLevel)
        }
        let isEmpty = values("subtests", of: group).isEmpty
            && values("failureSummaries", of: group).isEmpty
        let mayBeClass = level == classLevel && values("subtests", of: entry).isEmpty
        return isEmpty && !mayBeClass ? nil : group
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
