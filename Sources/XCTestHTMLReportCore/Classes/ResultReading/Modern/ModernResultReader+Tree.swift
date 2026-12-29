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
    /// whole tree. With several, it is what that device ran, with its own
    /// results; see `ModernResultReader+Devices.swift`.
    func testables(
        on device: TestResultsDevice,
        of devices: [TestResultsDevice],
        from tests: TestResultsTests,
        testCase: (TestNode) -> ParsedTestCase?
    ) -> [ParsedTestable] {
        (tests.testNodes ?? [])
            .flatMap { $0.children ?? [] }
            .filter { Self.bundleNodeTypes.contains($0.nodeType ?? "") }
            .compactMap { Self.restricting($0, to: device, of: devices) }
            .compactMap { bundle in
                let nodes = (bundle.children ?? []).compactMap { child -> ParsedNode? in
                    // A Swift Testing test declared outside any suite hangs
                    // straight off the bundle (#586).
                    child.nodeType == "Test Case"
                        ? testCase(child).map { .testCase($0) }
                        : parseGroup(child, testCase: testCase).map { .group($0) }
                }
                return nodes.isEmpty && bundle.children?.isEmpty == false
                    ? nil : ParsedTestable(targetName: bundle.name ?? "", nodes: nodes)
            }
    }

    /// One run per destination, matching legacy's one-run-per-ActionRecord.
    ///
    /// `testCase` turns each test case node into its row; `read()` walks this
    /// twice with different closures, once to learn which nodes to read and
    /// once to place what was read. It is `nil` for a test that, once read,
    /// turns out not to have run on the device.
    ///
    /// - Parameter macPlatforms: What the tests ran as, by the ID of the device.
    func runs(
        on devices: [TestResultsDevice],
        _ macPlatforms: [String: MacPlatform] = [:],
        from tests: TestResultsTests,
        testCase: (TestNode) -> ParsedTestCase?
    ) -> [ParsedRun] {
        devices.map { device in
            ParsedRun(
                destination: ParsedDestination(
                    displayName: device.deviceName ?? "",
                    deviceIdentifier: device.deviceId ?? "",
                    modelName: device.modelName ?? "",
                    operatingSystemVersion: device.osVersion ?? "",
                    architecture: device.architecture,
                    macPlatform: device.deviceId.flatMap { macPlatforms[$0] }
                ),
                // The action log has no reference id in the new format;
                // the payload store forwards this to `get log --type`.
                logReference: "action",
                testables: testables(
                    on: device, of: devices, from: tests, testCase: testCase
                )
            )
        }
    }

    /// For each test, in the order of the walk, where its target relaunched on its
    /// device: `ParsedTestCase.relaunchedConfigurations(in:)`.
    ///
    /// `runs` is the same walk before the tests were read, with a test case for
    /// each. It says which of them are of one target.
    static func relaunchedConfigurations(
        of testCases: [ParsedTestCase?], in runs: [ParsedRun]
    ) -> [Set<String?>] {
        var remaining = testCases[...]
        return runs.flatMap(\.testables).flatMap { testable -> [Set<String?>] in
            let own = remaining.prefix(testable.testCaseCount)
            remaining = remaining.dropFirst(own.count)
            let relaunched = ParsedTestCase.relaunchedConfigurations(in: own.compactMap { $0 })
            return own.map { _ in relaunched }
        }
    }

    func parseGroup(
        _ node: TestNode,
        testCase: (TestNode) -> ParsedTestCase?
    ) -> ParsedGroup? {
        let rows = (node.children ?? []).filter {
            ["Test Case", "Test Suite"].contains($0.nodeType)
        }
        let children: [ParsedNode] = rows.compactMap { child in
            child.nodeType == "Test Case"
                ? testCase(child).map { .testCase($0) }
                : parseGroup(child, testCase: testCase).map { .group($0) }
        }
        guard rows.isEmpty || !children.isEmpty else {
            return nil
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

    /// The identifiers that name more than one test. An identifier leaves the
    /// target out, so the same test in two targets has the same one (#591).
    ///
    /// Counted by URL, not by node: with several destinations the walk visits
    /// each node once per destination, and that is still one test.
    static func sharedIdentifiers(in nodes: [TestNode]) -> Set<String> {
        var urls: [String: Set<String>] = [:]
        for node in nodes {
            if let identifier = node.nodeIdentifier, let url = node.nodeIdentifierURL {
                urls[identifier, default: []].insert(url)
            }
        }
        return Set(urls.filter { $0.value.count > 1 }.keys)
    }

    /// What to pass as `--test-id` for a test: its identifier, or its URL,
    /// which names the target, where the tool would refuse the identifier as
    /// ambiguous.
    ///
    /// Not the URL every time, because `--test-id` only takes one from Xcode
    /// 16.3 on. An older one still reads every test with a name of its own.
    static func testID(of node: TestNode, sharedIdentifiers: Set<String>) -> String {
        let identifier = node.nodeIdentifier ?? ""
        guard sharedIdentifiers.contains(identifier) else {
            return identifier
        }
        return node.nodeIdentifierURL ?? identifier
    }

    /// Asks for a test's activities, and once more by its URL if the tool
    /// refuses the identifier.
    ///
    /// `sharedIdentifiers` knows only the tests in the tree. An identifier can
    /// also be shared with a test of another test plan, which the tree leaves
    /// out (#609). The tool also does not find some names with accents, which
    /// a URL spells in ASCII.
    func queryActivities(testID: String, retryingWith url: String?) throws -> TestActivities {
        func query(_ testID: String) throws -> TestActivities {
            try client.json(
                ["get", "test-results", "activities", "--test-id", testID],
                as: TestActivities.self
            )
        }
        do {
            return try query(testID)
        } catch let refusal as XCResultToolError {
            guard case .executionFailed = refusal, let url, url != testID else {
                throw refusal
            }
            return try query(url)
        }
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
