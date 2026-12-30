//
//  ModernResultReader+Relaunch.swift
//  XCTestHTMLReportCore
//
//  Where a retry run went on after a pass, for `ParsedTestCase.standingFailures`.
//

import Foundation

extension ModernResultReader {
    /// For each test, in the order of the walk, the configurations in which its
    /// target was relaunched on its device, as far as the attempts show it.
    ///
    /// Xcode 26 repeats Swift Testing tests that passed also without a relaunch
    /// (#701). So their repeated passes do not tell for an XCTest if the log accounts
    /// for each attempt of that test without a relaunch. Whatever is uncertain counts
    /// as a relaunch: a rescued test is then called failed, but no failure is hidden.
    ///
    /// - Parameter actions: None if the log can have attempts that the tests document
    ///   lacks. They could stand in for those of a run without a log.
    static func relaunchedConfigurations(
        of testCases: [ParsedTestCase?], nodes: [TestNode], in runs: [ParsedRun],
        actions: [LogSection]
    ) -> [Set<String?>] {
        var remaining = Array(zip(testCases, nodes))[...]
        let devices = runs.map(\.destination.deviceIdentifier)
        lazy var log = LoggedAttempts(actions)
        return runs.flatMap { run -> [Set<String?>] in
            let device = run.destination.deviceIdentifier
            // One Mac tested as arm64 and x86_64 is two devices with one ID, and
            // the log does not tell them apart.
            let isKnown = !device.isEmpty && devices.filter { $0 == device }.count == 1
            return run.testables.flatMap { testable -> [Set<String?>] in
                let own = remaining.prefix(testable.testCaseCount)
                remaining = remaining.dropFirst(own.count)
                let ofAll = ParsedTestCase.relaunchedConfigurations(in: own.compactMap(\.0))
                let ofXCTests = ParsedTestCase.relaunchedConfigurations(
                    in: own.filter(\.1.isXCTest).compactMap(\.0)
                )
                guard ofAll != ofXCTests, isKnown else {
                    return own.map { _ in ofAll }
                }
                return own.map { testCase, node in
                    // Without a failure it makes no difference.
                    guard
                        let testCase, node.isXCTest,
                        testCase.iterations.contains(where: { $0.status == .failed }),
                        log.accounts(for: testCase, of: testable.targetName, on: device)
                    else {
                        return ofAll
                    }
                    return ofXCTests
                }
            }
        }
    }

    /// Whether all actions of the log ran the test plan of the document, which has
    /// only one also if the bundle was merged from runs of several.
    ///
    /// The document names a scheme without a test plan as the plan. In the log of such a
    /// scheme the targets are directly under the action, which names it (#709).
    static func isOfOnePlan(_ tests: TestResultsTests, _ actions: [LogSection]) -> Bool {
        guard let plan = tests.testNodes?.first?.name, tests.testNodes?.count == 1 else {
            return false
        }
        return actions.allSatisfy { action in
            let configurations = action.configurations
            guard !configurations.isEmpty else {
                return action.title == "Test \(plan)"
                    && action.subsections?.contains(where: \.isTestTarget) == true
            }
            return configurations.allSatisfy { $0.subtitle == "Test plan \(plan)" }
        }
    }
}

// MARK: - LoggedAttempts

/// The attempts of XCTest tests in the action log.
private struct LoggedAttempts {
    // MARK: Lifecycle

    init(_ actions: [LogSection]) {
        for (index, action) in actions.enumerated() {
            let devices = Set(action.launches.map(\.deviceIdentifier))
            // Without a test plan, the targets are directly under the action.
            let configurations = action.configurations
            for group in configurations.isEmpty ? [action] : configurations {
                // One section for each launch by `-test-repetition-relaunch-enabled
                // YES`. A restart after a crash adds none.
                let launches = Dictionary(grouping: group.sections(where: \.isTestTarget)) {
                    $0.title ?? ""
                }
                for (target, sections) in launches {
                    let attempts = sections.flatMap { $0.sections { $0.testIdentifier != nil } }
                    for (test, attempts) in Dictionary(grouping: attempts, by: \.testIdentifier) {
                        entries[[target, test ?? ""], default: []].append(Entry(
                            action: index, devices: devices, configuration: group.title ?? "",
                            launches: sections.count, attempts: attempts
                        ))
                    }
                }
            }
        }
    }

    // MARK: Internal

    /// Whether the log has every attempt of this test, with its result, and only from
    /// actions that launched the target once.
    ///
    /// Counting the actions alone would not do: an interrupted run often has no log,
    /// and a merge drops it without a trace. An action without the test then fills the
    /// gap.
    func accounts(for testCase: ParsedTestCase, of target: String, on device: String) -> Bool {
        let own = entries[["Test target \(target)", testCase.identifier]]?.filter {
            $0.devices.isEmpty || $0.devices.contains(device) || $0.devices.contains(nil)
        } ?? []
        guard own.allSatisfy({ $0.devices == [device] && $0.launches == 1 }) else {
            return false
        }
        let logged = Dictionary(grouping: own, by: \.configuration)
        let listed = Dictionary(grouping: testCase.iterations) { $0.configuration?.name }
        guard listed.count == logged.count else {
            return false
        }
        return listed.allSatisfy { configuration, iterations in
            // The only configuration has no name in the tests document.
            guard
                let entries = configuration.map({ logged["Testing \($0)"] }) ?? logged.first?.value,
                // Two configurations of one plan can have the same name.
                Set(entries.map(\.action)).count == entries.count
            else {
                return false
            }
            // Without a relaunch, an XCTest is only repeated after a failure.
            let failures = entries.map { $0.attempts.map(\.isLoggedFailure) }
            guard failures.allSatisfy({ !$0.dropLast().contains(false) }) else {
                return false
            }
            // By number too, so there is one entry for each first attempt.
            let logged = failures.flatMap { $0.enumerated().map { Attempt($0 + 1, $1) } }
            let listed = iterations.map { Attempt(
                max($0.iterationNumber ?? 1, 1),
                $0.status == .failed
            ) }
            return Dictionary(grouping: logged) { $0 }.mapValues(\.count)
                == Dictionary(grouping: listed) { $0 }.mapValues(\.count)
        }
    }

    // MARK: Private

    private struct Entry {
        let action: Int
        let devices: Set<String?>
        /// The title of the section, `Testing <name>`, or that of the action.
        let configuration: String
        /// How often the action launched the target in this configuration.
        let launches: Int
        let attempts: [LogSection]
    }

    private struct Attempt: Hashable {
        // MARK: Lifecycle

        init(_ number: Int, _ isFailure: Bool) {
            self.number = number
            self.isFailure = isFailure
        }

        // MARK: Internal

        let number: Int
        let isFailure: Bool
    }

    /// By the title of the section of the target, and the identifier of the test.
    private var entries: [[String]: [Entry]] = [:]
}

private extension TestNode {
    /// Only the URL of a Swift Testing test ends with the parentheses.
    var isXCTest: Bool {
        nodeIdentifierURL.map { !$0.hasSuffix(")") } ?? false
    }
}

private extension LogSection {
    /// The sections of the configurations in an action.
    var configurations: [LogSection] {
        sections { $0.title?.hasPrefix("Testing ") == true }
    }

    /// Whether this is the section of one launch of a test target.
    var isTestTarget: Bool {
        title?.hasPrefix("Test target ") == true
    }

    /// The test this section is one attempt of, as `nodeIdentifier` writes it.
    var testIdentifier: String? {
        guard
            title?.hasPrefix("Run test case ") == true,
            let suite = testDetails?.suiteName, let test = testDetails?.testName
        else {
            return nil
        }
        return "\(suite)/\(test)"
    }

    /// The `result` of the section is no help, it always says succeeded. An attempt
    /// that crashed has no summary.
    var isLoggedFailure: Bool {
        testDetails?.summary?.range(
            of: #"(?m)^Test Case '.*' (passed|skipped) \("#, options: .regularExpression
        ) == nil
    }

    /// The outermost sections below this one that match.
    func sections(where matches: (LogSection) -> Bool) -> [LogSection] {
        (subsections ?? []).flatMap {
            matches($0) ? [$0] : $0.sections(where: matches)
        }
    }
}

private extension ParsedTestable {
    var testCaseCount: Int {
        nodes.reduce(0) { count, node in
            switch node {
            case let .group(group): return count + group.allTestCases.count
            case .testCase: return count + 1
            }
        }
    }
}
