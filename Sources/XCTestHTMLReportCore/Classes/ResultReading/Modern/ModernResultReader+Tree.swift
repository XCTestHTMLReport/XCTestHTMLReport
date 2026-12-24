//
//  ModernResultReader+Tree.swift
//  XCTestHTMLReportCore
//
//  The walk from the tests document's node tree to the port's runs, groups
//  and rows. It never reads a test case itself: `read()` hands it the closure
//  that does, and walks it twice — once to learn which test case nodes to
//  read, once to place what was read — so the per-test reads can run
//  concurrently in between (#162).
//

import Foundation

extension ModernResultReader {
    static let bundleNodeTypes: Set<String> = [
        "UI test bundle", "Unit test bundle",
    ]

    /// The test tree as it ran on one destination.
    ///
    /// With a single destination — every fixture in this suite — this is the
    /// whole tree. With several, the tree must be filtered to the device,
    /// because `ParsedRun` is per-destination and duplicating the full tree
    /// under each run doubles every header total.
    ///
    /// `Device` is itself a `TestNodeType`, so a multi-destination document
    /// nests device nodes inside the tree. **Verify the shape against a real
    /// two-destination bundle before implementing this** — no fixture here
    /// produces one, and the single-destination case (no `Device` nodes,
    /// return the tree as-is) is the only shape confirmed on Xcode 26.2.
    func testables(
        on _: TestResultsDevice,
        from tests: TestResultsTests,
        testCase: (TestNode) -> ParsedTestCase
    ) -> [ParsedTestable] {
        (tests.testNodes ?? [])
            .flatMap { $0.children ?? [] }
            .filter { Self.bundleNodeTypes.contains($0.nodeType ?? "") }
            .map { bundle in
                ParsedTestable(
                    targetName: bundle.name ?? "",
                    nodes: (bundle.children ?? []).map { child in
                        // A Swift Testing test declared outside any suite
                        // hangs straight off the bundle (#586).
                        child.nodeType == "Test Case"
                            ? .testCase(testCase(child))
                            : .group(parseGroup(child, testCase: testCase))
                    }
                )
            }
    }

    /// One run per destination, matching legacy's one-run-per-ActionRecord.
    ///
    /// `testCase` turns each test case node into its row; `read()` walks this
    /// twice with different closures, once to learn which nodes to read and
    /// once to place what was read.
    func runs(
        on devices: [TestResultsDevice],
        from tests: TestResultsTests,
        testCase: (TestNode) -> ParsedTestCase
    ) -> [ParsedRun] {
        devices.map { device in
            ParsedRun(
                destination: ParsedDestination(
                    displayName: device.deviceName ?? "",
                    deviceIdentifier: device.deviceId ?? "",
                    modelName: device.modelName ?? "",
                    operatingSystemVersion: device.osVersion ?? ""
                ),
                // The action log has no reference id in the new format;
                // the payload store forwards this to `get log --type`.
                logReference: "action",
                testables: testables(on: device, from: tests, testCase: testCase)
            )
        }
    }

    func parseGroup(
        _ node: TestNode,
        testCase: (TestNode) -> ParsedTestCase
    ) -> ParsedGroup {
        let children: [ParsedNode] = (node.children ?? []).compactMap { child in
            switch child.nodeType {
            case "Test Case": return .testCase(testCase(child))
            case "Test Suite": return .group(parseGroup(child, testCase: testCase))
            default: return nil
            }
        }
        return ParsedGroup(
            name: node.name ?? "---group-name-not-found---",
            identifier: node.nodeIdentifier ?? node.name ?? "---group-identifier-not-found---",
            // The format records no duration on a Test Suite node, so this is
            // the sum of the suite's tests. That is what the legacy format
            // records for a suite, to the last digit on every bundle compared
            // for #537, and `testSuiteDurationsAgreeAcrossBackends` holds the
            // two readers to it.
            duration: node.durationInSeconds
                ?? children.reduce(0) { $0 + Self.duration(of: $1) },
            children: children,
            isWrapper: Self.isWrapper(node)
        )
    }

    /// A test's repetitions add up, as in `TestCase.duration`.
    private static func duration(of node: ParsedNode) -> TimeInterval {
        switch node {
        case let .group(group): return group.duration
        case let .testCase(testCase):
            return testCase.iterations.reduce(0) { $0 + $1.duration }
        }
    }

    /// The one wrapper level this format still carries: the test bundle of an
    /// Xcode 13.4 bundle, whose name is "" (#267).
    ///
    /// The URL is what says no suite is behind it. A suite's ends in its type
    /// name whatever its display name is; this one ends in the empty name. A
    /// node holding anything but suites and tests, a failure message for one,
    /// is not a wrapper.
    static func isWrapper(_ node: TestNode) -> Bool {
        let children = node.children ?? []
        return node.nodeType == "Test Suite"
            && node.name?.isEmpty == true
            && node.nodeIdentifierURL?.hasSuffix("/") == true
            && !children.isEmpty
            && children.allSatisfy { ["Test Suite", "Test Case"].contains($0.nodeType) }
    }
}
