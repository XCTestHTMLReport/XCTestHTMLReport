//
//  ModernResultReader+Devices.swift
//  XCTestHTMLReportCore
//
//  What a test did on one device, in a bundle with several (#618).
//

import Foundation

/// Which device a test node is read for, and what the documents have of it.
struct DeviceScope {
    let device: TestResultsDevice
    /// Every device of the bundle.
    let listed: [TestResultsDevice]
    /// The test's `Device` nodes with the ID of `device`. Empty if the test has
    /// no `Device` nodes at all.
    let nodes: [TestNode]

    /// The devices with this ID. One Mac tested as arm64 and as x86_64 is two.
    var sharingID: [TestResultsDevice] {
        listed.filter { $0.deviceId == device.deviceId }
    }

    func isRun(_ run: TestActivities.TestRun, of device: TestResultsDevice) -> Bool {
        guard let other = run.device, other.deviceId == device.deviceId else {
            return false
        }
        return listed.filter { $0.deviceId == device.deviceId }.count == 1
            || (other.architecture == device.architecture && other.platform == device.platform
                && other.osVersion == device.osVersion
                && other.osBuildNumber == device.osBuildNumber)
    }
}

extension ModernResultReader {
    /// The devices the document lists, and any other that a test names.
    ///
    /// No bundle seen has the latter. But a test is shown only on the devices
    /// it names, so without them it could go missing from the report without a
    /// word.
    static func devices(of tests: TestResultsTests) -> [TestResultsDevice] {
        var devices = tests.devices ?? []
        guard !devices.isEmpty else {
            return []
        }
        func collect(_ node: TestNode) {
            for child in node.children ?? [] {
                guard node.nodeType == "Test Case", child.nodeType == "Device" else {
                    collect(child)
                    continue
                }
                if !devices.contains(where: { $0.deviceId == child.nodeIdentifier }) {
                    devices.append(TestResultsDevice(
                        deviceId: child.nodeIdentifier, deviceName: child.name,
                        modelName: child.name, osVersion: nil, platform: nil,
                        architecture: nil, osBuildNumber: nil
                    ))
                }
            }
        }
        tests.testNodes?.forEach(collect)
        return devices
    }

    /// `node` without the tests that ran only on other devices, as far as the
    /// tests document tells. The others get a `deviceScope`, for
    /// `results(of:in:)` to do the rest.
    ///
    /// If several devices ran tests, a `Device` node stands between each test
    /// and what it says of its runs: messages, repetitions, arguments and
    /// configurations. A test has one for each device it ran on. If only one
    /// device ran tests and the others did something else, such as a build
    /// merged with a test run, no test has any, and only the activities say
    /// which device it was.
    ///
    /// - Returns: `nil` if the device ran none of it.
    static func restricting(
        _ node: TestNode, to device: TestResultsDevice, of listed: [TestResultsDevice]
    ) -> TestNode? {
        let children = node.children ?? []
        var restricted = node
        guard node.nodeType == "Test Case" else {
            restricted.children = node.children?.compactMap {
                restricting($0, to: device, of: listed)
            }
            return restricted.children?.isEmpty == true && !children.isEmpty ? nil : restricted
        }
        let nodes = children.filter { $0.nodeType == "Device" }
        let own = nodes.filter { $0.nodeIdentifier == device.deviceId }
        guard nodes.isEmpty || !own.isEmpty else {
            return nil
        }
        if listed.count > 1 || !nodes.isEmpty {
            restricted.deviceScope = DeviceScope(device: device, listed: listed, nodes: own)
        }
        return restricted
    }

    /// The test as it would be if the bundle held only the results of the
    /// device it is read for, and the runs of its activities document that are
    /// of that device. Without a `deviceScope` these are all.
    ///
    /// The runs are `nil` if there is nothing to read them from, which has been
    /// recorded as a fault then.
    ///
    /// - Returns: `nil` if the test did not run on the device.
    func results(
        of node: TestNode, in document: TestActivities?
    ) -> (node: TestNode, runs: [TestActivities.TestRun]?)? {
        let all = document.map { $0.testRuns ?? [] }
        guard let scope = node.deviceScope else {
            return (node, all)
        }
        let own = (all ?? []).filter { scope.isRun($0, of: scope.device) }
        // Each run is of a known device, and none of this one.
        let ranElsewhere = own.isEmpty && all?.isEmpty == false && all?.allSatisfy { run in
            scope.listed.contains { scope.isRun(run, of: $0) }
        } == true

        if scope.nodes.isEmpty {
            // Nothing says which device it was, so the test stays on them all.
            if (all ?? []).allSatisfy({ $0.device == nil }) {
                return (node, all)
            }
            return ranElsewhere ? nil : (node, reportingMissing(own, of: node, in: document))
        }
        if scope.nodes.count == 1, scope.sharingID.count == 1 {
            return (
                Self.replacing(node, with: scope.nodes[0]),
                reportingMissing(own, of: node, in: document)
            )
        }
        return resultsOfSharedID(of: node, in: scope, all: all ?? [], own: own)
    }

    /// - Returns: `runs`, or `nil` if there are none. The tests document says
    ///   the test ran here, or nothing says where it did. Another device's
    ///   steps must not stand in, and none at all must not go unsaid.
    private func reportingMissing(
        _ runs: [TestActivities.TestRun], of node: TestNode, in document: TestActivities?
    ) -> [TestActivities.TestRun]? {
        guard runs.isEmpty else {
            return runs
        }
        // An unreadable document has been reported already.
        if document != nil {
            let identifier = node.nodeIdentifier ?? ""
            let device = node.deviceScope?.device.deviceName ?? ""
            Logger.warning("Activities document for \(identifier) has no run on \(device)")
            faultCollector.record(.missingActivities, identifier)
        }
        return nil
    }

    /// `node` with what one of its `Device` nodes says in place of them.
    private static func replacing(_ node: TestNode, with own: TestNode) -> TestNode {
        var replaced = node
        replaced.result = own.result
        // Not stated beside configurations, repetitions or arguments. The last
        // two have their own.
        replaced.durationInSeconds = own.durationInSeconds ?? node.durationInSeconds
        // Anything beside the devices could be about any of them.
        replaced.children = (node.children ?? []).filter { $0.nodeType != "Device" }
            + (own.children ?? [])
        return replaced
    }
}

// MARK: - Devices with the same ID

extension ModernResultReader {
    /// `results(of:in:)` where the ID of the device does not say which `Device`
    /// node is its own.
    ///
    /// Nothing on the node does, but each run in the activities names its device
    /// in full. So a node is the device's if it tells of the device's runs, and
    /// of no other device's. The order of the nodes is not used.
    private func resultsOfSharedID(
        of node: TestNode, in scope: DeviceScope,
        all: [TestActivities.TestRun], own: [TestActivities.TestRun]
    ) -> (node: TestNode, runs: [TestActivities.TestRun]?)? {
        let candidates = all.filter { $0.device?.deviceId == scope.device.deviceId }
        let runs = scope.sharingID
            .map { device in candidates.filter { scope.isRun($0, of: device) } }
            .filter { !$0.isEmpty }
        // Every run is one device's, and there is a node for each device.
        guard
            runs.count == scope.nodes.count, runs.reduce(0, { $0 + $1.count }) == candidates.count
        else {
            return undistinguished(node, in: scope, own: own)
        }
        guard !own.isEmpty else {
            return nil
        }
        // Nodes that say the same can stay unassigned.
        var groups: [[TestNode]] = []
        for other in scope.nodes {
            if let index = groups.firstIndex(where: { Self.saysTheSame($0[0], other) }) {
                groups[index].append(other)
            } else {
                groups.append([other])
            }
        }
        guard groups.count > 1 else {
            return (Self.replacing(node, with: Self.averaging(scope.nodes)), own)
        }
        func matches(_ runs: [TestActivities.TestRun]) -> [Int] {
            groups.indices.filter { tells(groups[$0][0], of: runs) }
        }
        let taken = runs.map(matches)
        guard
            taken.allSatisfy({ $0.count == 1 }),
            groups.indices.allSatisfy({ index in
                taken.filter { $0 == [index] }.count == groups[index].count
            }),
            let index = matches(own).first,
            // A warning can lack a row, or have one that looks like a step. That
            // must not refuse a device its own result, as the only one left would be
            // another's (#702).
            Self.isOnlyAssignment(
                taken.flatMap { $0 }, of: groups.map(\.count),
                among: runs.map { runs in
                    groups.indices.filter { mayTell(groups[$0][0], of: runs) }
                }
            )
        else {
            // They may differ only in what the report does not show.
            let nodes = scope.nodes.map(Self.removingKnownIssueTexts)
            guard
                !nameKnownIssues(candidates),
                nodes.allSatisfy({ Self.saysTheSame(nodes[0], $0) })
            else {
                return undistinguished(node, in: scope, own: own)
            }
            return (Self.replacing(node, with: Self.averaging(nodes)), own)
        }
        return (Self.replacing(node, with: Self.averaging(groups[index])), own)
    }

    /// Whether this is the only way to give each device one of its possible groups of
    /// nodes, and each group to as many devices as it has nodes.
    private static func isOnlyAssignment(
        _ groups: [Int], of counts: [Int], among possible: [[Int]]
    ) -> Bool {
        // The device with the least choice first, or there can be very many dead ends.
        let byChoice = possible.sorted { $0.count < $1.count }
        func ways(_ counts: [Int], _ device: Int) -> Int {
            guard device < byChoice.count else {
                return 1
            }
            var found = 0
            for group in byChoice[device] where counts[group] > 0 && found < 2 {
                var left = counts
                left[group] -= 1
                found += ways(left, device + 1)
            }
            return found
        }
        return zip(groups, possible).allSatisfy { $1.contains($0) } && ways(counts, 0) == 1
    }

    /// The device's own steps under the result of the test as a whole, with the
    /// reasons any of the devices gave for that. So a failure may show on a
    /// device it did not happen on, but it is not lost.
    private func undistinguished(
        _ node: TestNode, in scope: DeviceScope, own: [TestActivities.TestRun]
    ) -> (node: TestNode, runs: [TestActivities.TestRun]?) {
        let identifier = node.nodeIdentifier ?? ""
        faultCollector.record(
            .undistinguishedDevices,
            "Can't tell which result of \(identifier) is that of \(scope.device.deviceName ?? "") "
                + "(\(scope.device.architecture ?? "unknown architecture")), because another "
                + "device in the bundle has the same ID. If the test failed on one of them, it "
                + "is shown as failed on each. To see the result of each, make a report of a "
                + "bundle with only one of them, or use --result-reader legacy while Xcode "
                + "still has the legacy commands"
        )
        let failures = scope.nodes.compactMap(standingFailure)
        let result = failures.isEmpty ? node.result : "Failed"
        var shown = node
        shown.result = result
        shown.children = (node.children ?? []).filter { $0.nodeType != "Device" }
            + (failures.isEmpty ? scope.nodes.map { Self.reasons(result, in: $0) } : failures)
            .flatMap { $0 }
        return (shown, own.isEmpty ? nil : [TestActivities.TestRun(
            device: scope.device, testPlanConfiguration: nil, arguments: nil,
            activities: own.flatMap { $0.activities ?? [] }
        )])
    }

    /// The messages, of every level, of what makes this node a failure, or nil
    /// if it is none. Its own result does not say: see
    /// `ParsedTestCase.standingFailures`.
    private func standingFailure(of node: TestNode) -> [TestNode]? {
        let children = node.children ?? []
        let attempts = children.filter { $0.nodeType == "Repetition" }
        let standing = ParsedTestCase(
            name: "", identifier: "", arguments: [], executionCount: attempts.count,
            iterations: attempts.enumerated().map { index, attempt in
                let number = attempt.nodeIdentifier.flatMap(Int.init) ?? (index + 1)
                return parseIteration(attempt, number: number, nodes: [])
            }
        ).standingFailures.sorted().map { Self.reasons("Failed", in: attempts[$0]) }
        let nested = children
            .filter { !["Repetition", "Failure Message"].contains($0.nodeType) }
            .compactMap(standingFailure)
        let hasFailed = node.result == "Failed"
        guard hasFailed || !standing.isEmpty || !nested.isEmpty else {
            return nil
        }
        let own = hasFailed ? children.filter { $0.nodeType == "Failure Message" } : []
        let isUnexplained = own.isEmpty && standing.isEmpty && nested.isEmpty
        return isUnexplained ? Self.reasons("Failed", in: node)
            : own + (standing + nested).flatMap { $0 }
    }

    /// The messages below a node of what has this result.
    private static func reasons(_ result: String?, in node: TestNode) -> [TestNode] {
        (node.children ?? []).flatMap { child in
            child.nodeType != "Failure Message" ? reasons(result, in: child)
                : node.result == result ? [child] : []
        }
    }

    /// A node without the messages of runs that had only known issues.
    private static func removingKnownIssueTexts(_ node: TestNode) -> TestNode {
        let children = node.children ?? []
        let isRun = children.allSatisfy { $0.nodeType == "Failure Message" }
        var removed = node
        removed.children = isRun && status(node.result) == .expectedFailure
            ? [] : children.map(removingKnownIssueTexts)
        return removed
    }

    /// Whether two nodes differ in nothing but durations.
    private static func saysTheSame(_ node: TestNode, _ other: TestNode) -> Bool {
        let children = node.children ?? []
        let others = other.children ?? []
        return node.nodeType == other.nodeType && node.name == other.name
            && node.nodeIdentifier == other.nodeIdentifier && node.result == other.result
            && node.sourceLocation == other.sourceLocation
            && node.isKnownIssue == other.isKnownIssue
            && children.count == others.count
            && zip(children, others).allSatisfy(saysTheSame)
    }

    /// Nodes that say the same as one, with their average durations, because
    /// nothing tells whose is whose.
    private static func averaging(_ nodes: [TestNode]) -> TestNode {
        var average = nodes[0]
        guard nodes.count > 1 else {
            return average
        }
        let durations = nodes.compactMap(\.durationInSeconds)
        average.durationInSeconds = durations.isEmpty
            ? nil : durations.reduce(0, +) / Double(durations.count)
        average.children = average.children?.indices.map { index in
            averaging(nodes.compactMap { $0.children?[index] })
        }
        return average
    }
}
