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
/// the busier the Mac. So each process that has the class must show that it
/// started, and that it ended too unless it was the last one: the closing line
/// of that is often missing. Rarely, a failure of the last class is missing too.
struct LegacySuiteLog {
    typealias Object = LegacyPlaceholders.Object

    /// One launch of a target, with an output of its own. There is one for each
    /// parallel worker, each configuration, and each relaunch.
    private struct Process {
        var counts: [String: [String?]] = [:]
        var lastSuite: String?
        /// As printed: `'Class'`, `Suite` or `"Display name of a suite"`.
        var started: Set<String> = []
        var ended: Set<String> = []

        func shows(_ suite: String, displayName: String?) -> Bool {
            let printed = "'\(suite)'"
            if started.contains(printed) {
                return ended.contains(printed) || lastSuite == suite
            }
            // Swift Testing. A suite has no `setUp` that could fail.
            return started.contains(suite)
                || displayName.map { started.contains("\"\($0)\"") } == true
        }
    }

    private struct Target {
        var processes: [Process] = []
        var failed: Set<String> = []
    }

    private var targets: [String: Target] = [:]

    init?(_ data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object else {
            return nil
        }
        addTargets(in: root)
    }

    /// Whether no test of a class or suite ran, and nothing went wrong in it.
    ///
    /// A class whose `setUp` crashed looks the same. Ask only about a target
    /// that did not fail.
    func ranNothing(suite: String, displayName: String?, target: String) -> Bool {
        guard let target = targets[target], !target.failed.contains(suite) else {
            return false
        }
        let processes = target.processes.filter { $0.counts[suite] != nil }
        return !processes.isEmpty && processes.allSatisfy { process in
            process.counts[suite]?.allSatisfy { $0 == "0 tests total, 0 passed" } == true
                && process.shows(suite, displayName: displayName)
        }
    }

    // MARK: Private

    private static let targetTitle = "Test target "

    /// The last is a lookahead because an app may print the same word, without
    /// a line feed, before XCTest's own line.
    private static let started = try? NSRegularExpression(pattern: "Suite (.+?) started")
    private static let ended = try? NSRegularExpression(pattern: "Suite (.+?) (?:passed|failed) at")
    private static let failed = try? NSRegularExpression(pattern: "error: (?=(.+?) : )")

    private mutating func addTargets(in section: Object) {
        guard
            let title = Self.string("title", of: section), title.hasPrefix(Self.targetTitle)
        else {
            Self.subsections(of: section).forEach { addTargets(in: $0) }
            return
        }
        let name = String(title.dropFirst(Self.targetTitle.count))
        var target = targets[name] ?? Target()
        for subsection in Self.subsections(of: section) {
            var process = Process()
            Self.add(subsection, to: &process, failed: &target.failed)
            target.processes.append(process)
        }
        targets[name] = target
    }

    private static func add(
        _ section: Object, to process: inout Process, failed: inout Set<String>
    ) {
        // A test's own section has the name of its suite too.
        if let suite = string("suiteName", of: section), string("testName", of: section) == nil {
            process.counts[suite, default: []].append(string("testsPassedString", of: section))
            process.lastSuite = suite
        }
        if let output = string("emittedOutput", of: section) {
            process.started.formUnion(names(started, in: output))
            process.ended.formUnion(names(ended, in: output))
            failed.formUnion(names(Self.failed, in: output))
        }
        for subsection in subsections(of: section) {
            add(subsection, to: &process, failed: &failed)
        }
    }

    private static func subsections(of section: Object) -> [Object] {
        (section["subsections"] as? Object)?["_values"] as? [Object] ?? []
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
