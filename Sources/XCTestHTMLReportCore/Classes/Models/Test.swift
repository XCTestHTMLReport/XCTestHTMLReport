//
//  Test.swift
//  XCTestHTMLReport
//
//  Created by Titouan van Belle on 21.07.17.
//  Copyright © 2017 Tito. All rights reserved.
//

import Foundation

/// What kind of node a row represents, and the CSS class the report's own
/// stylesheet and JavaScript select on.
///
/// Replaces `ObjectClass`, whose raw values were Xcode's internal class names
/// (`IDESchemeActionTestSummaryGroup`). The identifiers were legacy; the class
/// names are the report's own contract, and the filter and collapse scripts
/// both depend on them.
enum NodeKind {
    case testCase
    case group

    var cssClass: String {
        switch self {
        case .testCase: return "test-summary"
        case .group: return "test-summary-group"
        }
    }
}

/// A grouping of test cases, typically representing a single XCTestCase class or test suite
public struct TestGroup: Test {
    let uuid: String
    let title: String
    let identifier: String
    let nodeKind: NodeKind = .group
    let duration: TimeInterval
    /// See `ParsedGroup.isWrapper`.
    let isWrapper: Bool
    var status: Status {
        if subTests.allSatisfy({ $0.status == .success }) {
            return .success
        }

        // Precedence, so `.expectedFailure` sits last: a suite holding a real
        // failure is a failed suite whatever else it holds. Added with the
        // status itself (#439) — without it a suite whose every test is an
        // expected failure fell through to `.unknown`, the one value that
        // means "we could not tell", while each of its rows said otherwise.
        for s: Status in [.failure, .mixed, .skipped, .expectedFailure] {
            if subTests.contains(where: { $0.status == s }) {
                return s
            }
        }

        return .unknown
    }

    var subTests: [Test] = []

    /// A suite executes whatever its children did. An empty group is a leaf as
    /// far as `Run.allTests` is concerned, and a leaf that ran once, so it
    /// falls back to the protocol's default rather than summing to zero.
    var executionCount: Int {
        subTests.isEmpty ? 1 : subTests.reduce(0) { $0 + $1.executionCount }
    }

    var descendantSubTests: [Test] {
        subTests.flatMap { subTest -> [Test] in
            if let testSummaryGroup = subTest as? TestGroup,
               !testSummaryGroup.subTests.isEmpty
            {
                return testSummaryGroup.descendantSubTests
            }
            return [subTest]
        }
    }

    init(
        group: ParsedGroup,
        identifierPath: IdentifierPath,
        file: PayloadProviding,
        renderingMode: Summary.RenderingMode,
        downsizeImagesEnabled: Bool,
        downsizeScaleFactor: CGFloat
    ) {
        title = group.name
        identifier = group.identifier
        duration = group.duration
        isWrapper = group.isWrapper
        uuid = identifierPath.appending(identifier).identifier

        Logger.substep("Initializing TestGroup \(identifier)")

        subTests = Self.tests(
            from: group.children,
            identifierPath: identifierPath,
            file: file,
            renderingMode: renderingMode,
            downsizeImagesEnabled: downsizeImagesEnabled,
            downsizeScaleFactor: downsizeScaleFactor
        )
    }

    /// The rows for one level of the tree, tests before suites. Shared by a
    /// suite and by the target above it, which can hold tests of its own.
    static func tests(
        from nodes: [ParsedNode],
        identifierPath: IdentifierPath,
        file: PayloadProviding,
        renderingMode: Summary.RenderingMode,
        downsizeImagesEnabled: Bool,
        downsizeScaleFactor: CGFloat
    ) -> [Test] {
        var tests: [Test] = []
        let caseChildren: [ParsedTestCase] = nodes.compactMap {
            if case let .testCase(testCase) = $0 {
                return testCase
            }
            return nil
        }
        let groupChildren: [ParsedGroup] = nodes.compactMap {
            if case let .group(subGroup) = $0 {
                return subGroup
            }
            return nil
        }

        if !caseChildren.isEmpty {
            let operationQueue = OperationQueue()
            operationQueue.maxConcurrentOperationCount = ProcessInfo.processInfo.processorCount * 2
            let queue = DispatchQueue(label: "com.xchtmlreport.subtest.lock")
            // Keyed by source position: built concurrently, so the order they
            // land in is whatever order the operations finished in.
            var builtCases = [Int: TestCase]()

            for (index, parsedCase) in caseChildren.enumerated() {
                let operation = BlockOperation {
                    let newTest = TestCase(
                        testCase: parsedCase,
                        identifierPath: identifierPath,
                        file: file,
                        renderingMode: renderingMode,
                        downsizeImagesEnabled: downsizeImagesEnabled,
                        downsizeScaleFactor: downsizeScaleFactor
                    )
                    queue.sync {
                        builtCases[index] = newTest
                    }
                }
                operationQueue.addOperation(operation)
            }

            operationQueue.waitUntilAllOperationsAreFinished()

            // Identifiers are unique among a group's cases — the reader merges
            // repetitions on exactly that key — which makes them a sufficient
            // tiebreaker for equal titles, keeping this sort a total order.
            tests += builtCases.values
                .sorted(by: { ($0.title, $0.identifier) < ($1.title, $1.identifier) })
        }

        if !groupChildren.isEmpty {
            tests += groupChildren.enumerated().map { index, subGroup in TestGroup(
                group: subGroup,
                identifierPath: identifierPath.appending("group\(index)"),
                file: file,
                renderingMode: renderingMode,
                downsizeImagesEnabled: downsizeImagesEnabled,
                downsizeScaleFactor: downsizeScaleFactor
            ) }
        }
        return tests
    }
}

extension TestGroup {
    /// The rows the HTML report draws for this group: itself, or what it holds
    /// when it is a level Xcode added. Rendering only. The model keeps every
    /// level, so counts, element ids, `--json` and JUnit are unaffected.
    var rows: [Test] {
        guard isWrapper, !subTests.isEmpty else {
            return [self]
        }
        return subTests.flatMap { ($0 as? TestGroup)?.rows ?? [$0] }
    }

    var htmlPlaceholderValues: [String: String] {
        [
            "UUID": uuid,
            "TITLE": title.stringByEscapingXMLChars,
            "DURATION": duration.formattedSeconds,
            "ICON_CLASS": status.cssClass,
            "ITEM_CLASS": nodeKind.cssClass,
            "SUB_TESTS": subTests.reduce("") { $0 + $1.html },
        ]
    }

    var htmlTemplate: String {
        HTMLTemplates.testGroup
    }
}

extension TestGroup: ContainingAttachment {
    var allAttachments: [Attachment] {
        subTests.map(\.allAttachments).reduce([], +)
    }
}

// MARK: TestCase

/// Generally represents a single test method, the smallest unit of test status when considering
/// "Mixed" results
/// Contains one or more `Iteration`s as defined by the RepetitionPolicy. When only one iteration is
/// present, the activities will be bubbled up to `TestCase`.
struct TestCase: Test {
    let uuid: String
    let title: String
    let identifier: String

    let nodeKind: NodeKind = .testCase
    var duration: TimeInterval {
        iterations.reduce(0) { $0 + $1.duration }
    }

    /// See `ParsedTestCase.status`. "Mixed" is a test whose attempts differ
    /// although none of its failures stands, such as one a retry rescued.
    let status: Status
    /// See `ParsedTestCase.standingFailures`.
    let standingFailures: Set<Int>

    private func iterationStatusCount() -> [Status: Int] {
        if iterations.isEmpty {
            return [.unknown: 1]
        }

        if iterations.count == 1 {
            return [iterations[0].status: 1]
        }

        return iterations.reduce(into: [:]) { map, i in
            map[i.status] = (map[i.status] ?? 0) + 1
        }
    }

    let iterations: [Iteration]

    /// How many times the run executed this test (#439, A3b). Never below
    /// `iterations.count`, since an iteration is an execution with a row.
    let executionCount: Int

    /// See `ParsedTestCase.configurationCount`.
    let configurationCount: Int
    /// How many argument sets the reader names, 0 on legacy.
    let argumentCount: Int

    /// The executions the tree draws no row for. Non-zero on one shape any
    /// fixture produces: an unrepeated parameterized `@Test(arguments:)`,
    /// whose argument executions are one row on both backends. A repeated test
    /// is excluded — its iterations are rows already.
    var undrawnExecutions: Int {
        iterations.count == 1 ? max(executionCount - 1, 0) : 0
    }

    init(
        testCase: ParsedTestCase,
        identifierPath: IdentifierPath,
        file: PayloadProviding,
        renderingMode: Summary.RenderingMode,
        downsizeImagesEnabled: Bool,
        downsizeScaleFactor: CGFloat
    ) {
        title = testCase.name
        identifier = testCase.identifier
        status = testCase.status
        standingFailures = testCase.standingFailures
        // Keyed on the test identifier rather than on position: the reader
        // merges a repeated run's entries on exactly that, so it is unique
        // among a group's cases, and it survives merging where position would
        // not.
        let path = identifierPath.appending("case").appending(testCase.identifier)
        uuid = path.identifier

        Logger.substep("Initializing TestCase \(identifier)")

        configurationCount = testCase.configurationCount
        argumentCount = testCase.arguments.count
        executionCount = max(testCase.executionCount, testCase.iterations.count)

        // The reader already merged repetitions into ordered iterations, so
        // each iteration's rendered position — and with it the
        // `iterations-<uuid>` element id the page toggles — is final here.
        iterations = testCase.iterations.enumerated().map { index, iteration in
            Iteration(
                iteration: iteration,
                identifierPath: path.appending("iteration\(index)"),
                title: testCase.name,
                identifier: testCase.identifier,
                file: file,
                renderingMode: renderingMode,
                downsizeImagesEnabled: downsizeImagesEnabled,
                downsizeScaleFactor: downsizeScaleFactor
            )
        }
    }
}

/// HTML conforming
extension TestCase {
    /// ` data-runs="3"`, or nothing. The whole attribute rather than its
    /// value, so a row that ran once carries none — see
    /// `HTMLTemplates.testCase`. Opaque by construction: an `Int`.
    private var runsAttribute: String {
        executionCount > 1 ? " data-runs=\"\(executionCount)\"" : ""
    }

    /// "3 arguments" beside the name — the option-A mockup's own tag for a
    /// parameterized row, and what makes the toolbar's executions count
    /// legible: without it a reader is told the run holds 23 executions of 21
    /// tests with no way to see which rows account for the difference. Only
    /// the *count* is stated, never the values, which only modern names.
    ///
    /// Rendered markup, and the element goes with it: an empty `<span>` on
    /// every unparameterized row would be a tag per test to say nothing.
    /// Nothing here needs escaping — a count and a fixed word.
    ///
    /// A test that ran in several configurations of its test plan says so too,
    /// because its row holds the steps of them all.
    private var executionNote: String {
        let sets = argumentCount > 0 || configurationCount > 1
            ? argumentCount : undrawnExecutions + 1
        let notes = [(sets, "arguments"), (configurationCount, "configurations")]
            .filter { $0.0 > 1 }
            .map { "\($0.0) \($0.1)" }
        return notes.isEmpty ? "" : "\n            <span class=\"row-note row-arguments\">"
            + notes.joined(separator: ", ") + "</span>"
    }

    var htmlPlaceholderValues: [String: String] {
        if iterations.count == 1 {
            let iteration = iterations[0]
            return [
                "UUID": uuid,
                "TITLE": title.stringByEscapingXMLChars,
                "DURATION": duration.formattedSeconds,
                "ICON_CLASS": status.cssClass,
                "ITEM_CLASS": nodeKind.cssClass,
                "RUNS_ATTR": runsAttribute,
                "EXECUTION_NOTE": executionNote,
                "EXPECTED_FAILURE_REASONS": iteration.expectedFailureReasonsHTML,
                "SCREENSHOT_TAIL": iteration.testScreenshotFlow?.screenshotsTail
                    .accumulateHTMLAsString ?? "",
                "SCREENSHOT_FLOW": iteration.testScreenshotFlow?.screenshots
                    .accumulateHTMLAsString ?? "",
                "ACTIVITIES": iteration.activities.accumulateHTMLAsString,
            ]
        } else {
            return [
                "UUID": uuid,
                "TITLE": title.stringByEscapingXMLChars,
                "DURATION": duration.formattedSeconds,
                "ICON_CLASS": status.cssClass,
                "ITEM_CLASS": nodeKind.cssClass,
                "RUNS_ATTR": runsAttribute,
                "ITERATIONS": iterations.reduce("") { $0 + $1.html },
                // Sorted because `Dictionary` iteration order is seeded per
                // process: unsorted, "1 failed, 1 succeeded" renders as
                // "1 succeeded, 1 failed" on some runs and not others.
                "RESULT_STRING": iterationStatusCount()
                    .sorted { $0.key.cssClass < $1.key.cssClass }
                    .map { "\($0.value) \($0.key.cssClass)" }
                    .joined(separator: ", "),
                // Add something for repetition policy/results breakdown
            ]
        }
    }

    var htmlTemplate: String {
        iterations.count == 1 ? HTMLTemplates.testCase : HTMLTemplates.testCaseWithIterations
    }
}

extension TestCase: ContainingAttachment {
    var allAttachments: [Attachment] {
        iterations.map(\.allAttachments).reduce([], +)
    }
}
