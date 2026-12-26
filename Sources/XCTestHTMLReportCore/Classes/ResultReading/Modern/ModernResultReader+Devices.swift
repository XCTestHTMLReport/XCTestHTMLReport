//
//  ModernResultReader+Devices.swift
//  XCTestHTMLReportCore
//
//  What a test did on one device, in a bundle with results from several (#618).
//

import Foundation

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
                        modelName: child.name, osVersion: nil, platform: nil
                    ))
                }
            }
        }
        tests.testNodes?.forEach(collect)
        return devices
    }

    /// `node` as it would be if the bundle held only this device's results.
    ///
    /// With several devices, a `Device` node stands between a test and what it
    /// says of its runs: messages, repetitions, arguments and configurations.
    /// The test's own result and duration are of all devices together. Every
    /// test has such a node for each device it ran on, also if that is only
    /// one, so a test without one for this device did not run there. A bundle
    /// with a single device has none and is left as it is.
    ///
    /// - Returns: `nil` if the device ran none of it.
    static func restricting(_ node: TestNode, to device: TestResultsDevice) -> TestNode? {
        guard let children = node.children, !children.isEmpty else {
            return node
        }
        var restricted = node
        guard node.nodeType == "Test Case" else {
            restricted.children = children.compactMap { restricting($0, to: device) }
            return restricted.children?.isEmpty == true ? nil : restricted
        }
        guard children.contains(where: { $0.nodeType == "Device" }) else {
            return node
        }
        guard
            let own = children.first(where: {
                $0.nodeType == "Device" && $0.nodeIdentifier == device.deviceId
            })
        else {
            return nil
        }
        restricted.deviceIdentifier = device.deviceId ?? ""
        restricted.result = own.result
        // Not stated beside configurations, repetitions or arguments. The last
        // two have their own.
        restricted.durationInSeconds = own.durationInSeconds ?? node.durationInSeconds
        // Anything beside the devices could be about any of them.
        restricted.children = children.filter { $0.nodeType != "Device" } + (own.children ?? [])
        return restricted
    }

    /// The runs of a test's activities document that are of the device `node`
    /// was restricted to, or all if it was not. The document lists the runs of
    /// all devices, in no particular order of devices.
    ///
    /// - Returns: `nil` if there is nothing to read them from, which has been
    ///   recorded as a fault then.
    func runs(in document: TestActivities?, of node: TestNode) -> [TestActivities.TestRun]? {
        guard let document else {
            return nil
        }
        let all = document.testRuns ?? []
        guard let device = node.deviceIdentifier else {
            return all
        }
        let own = all.filter { ($0.device?.deviceId ?? "") == device }
        guard !own.isEmpty else {
            // The tests document says the test ran here. Another device's steps
            // must not stand in, and none at all must not go unsaid.
            let identifier = node.nodeIdentifier ?? ""
            Logger.warning("Activities document for \(identifier) has no run on device \(device)")
            faultCollector.record(.missingActivities, identifier)
            return nil
        }
        return own
    }
}
