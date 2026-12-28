//
//  LegacySuiteLog.swift
//  XCTestHTMLReportCore
//
//  What an action's log says about the classes and suites that ran no test
//  (#631). Leaves with the rest of the legacy backend.
//

import Foundation

/// Tells a class whose tests were filtered out from one that went wrong, where
/// the test plan has the same empty group for both: see `LegacyPlaceholders`.
///
/// Xcode stores a count for each class. It adds ", 1 uncaught exception" if the
/// class `setUp` raised, but nothing if `setUp` or `tearDown` recorded a failure.
/// Only the line XCTest printed says so then, `error: SomeClass : …`. A raise has
/// such a line too.
///
/// The printed output has two traps. It is cut into sections loosely, so a line
/// may be in the section of another class, and all output of the target is
/// searched. And it can end before the last classes of a process, more of them
/// the busier the Mac. So a class only counts if the output shows its start.
/// Its last lines may be missing even then: the closing one always is for the
/// last class, so it cannot be asked for, and very rarely the failure is too.
struct LegacySuiteLog {
    typealias Object = LegacyPlaceholders.Object

    private struct Target {
        /// By suite, one for each configuration, and for each launch if tests
        /// are repeated.
        var counts: [String: [String?]] = [:]
        /// As printed: `'Class'`, `Suite` or `"Display name of a suite"`.
        var started: Set<String> = []
        var failed: Set<String> = []
    }

    private var targets: [String: Target] = [:]

    init?(_ data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object else {
            return nil
        }
        add(root, to: nil)
    }

    /// Whether no test of a class or suite ran, and nothing went wrong in it.
    ///
    /// A class whose `setUp` crashed looks the same. Ask only about a target
    /// that did not fail.
    func ranNothing(suite: String, displayName: String?, target: String) -> Bool {
        guard let target = targets[target], let counts = target.counts[suite] else {
            return false
        }
        let printed = ["'\(suite)'", suite] + (displayName.map { ["\"\($0)\""] } ?? [])
        return counts.allSatisfy { $0 == "0 tests total, 0 passed" }
            && !target.started.isDisjoint(with: printed)
            && !target.failed.contains(suite)
    }

    // MARK: Private

    private static let targetTitle = "Test target "

    /// The second is a lookahead because an app may print the same word, without
    /// a line feed, before XCTest's own line.
    private static let started = try? NSRegularExpression(pattern: "Suite (.+?) started")
    private static let failed = try? NSRegularExpression(pattern: "error: (?=(.+?) : )")

    private mutating func add(_ section: Object, to target: String?) {
        var target = target
        if let title = Self.string("title", of: section), title.hasPrefix(Self.targetTitle) {
            target = String(title.dropFirst(Self.targetTitle.count))
        }
        if let target {
            // A test's own section has the name of its suite too.
            if let suite = Self.string("suiteName", of: section),
               Self.string("testName", of: section) == nil
            {
                targets[target, default: Target()].counts[suite, default: []]
                    .append(Self.string("testsPassedString", of: section))
            }
            if let output = Self.string("emittedOutput", of: section) {
                targets[target, default: Target()].started
                    .formUnion(Self.names(Self.started, in: output))
                targets[target, default: Target()].failed
                    .formUnion(Self.names(Self.failed, in: output))
            }
        }
        for child in (section["subsections"] as? Object)?["_values"] as? [Object] ?? [] {
            add(child, to: target)
        }
    }

    private static func names(_ pattern: NSRegularExpression?, in output: String) -> [String] {
        let text = output as NSString
        let range = NSRange(location: 0, length: text.length)
        return (pattern?.matches(in: output, range: range) ?? []).map {
            text.substring(with: $0.range(at: 1))
        }
    }

    private static func string(_ key: String, of object: Object) -> String? {
        (object[key] as? Object)?["_value"] as? String
    }
}
