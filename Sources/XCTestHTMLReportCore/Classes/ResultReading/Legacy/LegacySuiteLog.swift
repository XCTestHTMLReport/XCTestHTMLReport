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
/// Only the line XCTest printed says so then: `error: SomeClass : …`.
///
/// Xcode cuts the output into sections loosely, so that line may be in the
/// section of another class, and all output of the target is searched. The
/// output also often ends before the last classes of a process. **It is a limit
/// that such a failure is missed if its line was not stored.** A cut output does
/// not keep a class: that depends on chance, and so would the totals.
struct LegacySuiteLog {
    typealias Object = LegacyPlaceholders.Object

    private struct Target {
        /// By suite, one for each configuration, and for each launch if tests
        /// are repeated.
        var counts: [String: [String?]] = [:]
        var failed: Set<String> = []
    }

    private var targets: [String: Target] = [:]

    init?(_ data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object else {
            return nil
        }
        addTargets(in: root)
    }

    /// Whether no test of a class or suite ran, and the log has no failure of it.
    ///
    /// A class whose `setUp` crashed looks the same. Ask only about a target
    /// that did not fail.
    func ranNothing(suite: String, target: String) -> Bool {
        guard let target = targets[target], let counts = target.counts[suite] else {
            return false
        }
        return counts.allSatisfy { $0 == "0 tests total, 0 passed" }
            && !target.failed.contains(suite)
    }

    // MARK: Private

    private static let targetTitle = "Test target "

    private mutating func addTargets(in section: Object) {
        guard
            let title = Self.string("title", of: section), title.hasPrefix(Self.targetTitle)
        else {
            Self.subsections(of: section).forEach { addTargets(in: $0) }
            return
        }
        let name = String(title.dropFirst(Self.targetTitle.count))
        Self.add(section, to: &targets[name, default: Target()])
    }

    private static func add(_ section: Object, to target: inout Target) {
        // A test's own section has the name of its suite too.
        if let suite = string("suiteName", of: section), string("testName", of: section) == nil {
            target.counts[suite, default: []].append(string("testsPassedString", of: section))
        }
        if let output = string("emittedOutput", of: section) {
            target.failed.formUnion(failedSuites(in: output))
        }
        for subsection in subsections(of: section) {
            add(subsection, to: &target)
        }
    }

    /// What is between an "error: " and the next " : " on its line. An app may
    /// print the first, without a line feed, before XCTest's own line, so only
    /// the last one before the " : " counts. Each piece is searched once, which
    /// keeps this linear for a long line full of them.
    private static func failedSuites(in output: String) -> [String] {
        output.components(separatedBy: "error: ").dropFirst().compactMap { piece in
            guard let end = piece.range(of: " : ", options: .literal) else {
                return nil
            }
            let name = piece[..<end.lowerBound]
            return name.contains(where: \.isNewline) ? nil : String(name)
        }
    }

    private static func subsections(of section: Object) -> [Object] {
        (section["subsections"] as? Object)?["_values"] as? [Object] ?? []
    }

    private static func string(_ key: String, of object: Object) -> String? {
        (object[key] as? Object)?["_value"] as? String
    }
}
