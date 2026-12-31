//
//  ModernResultReader+MacCatalyst.swift
//  XCTestHTMLReportCore
//
//  A Mac on which tests ran as macOS or as Mac Catalyst (#682).
//

import Foundation

/// A device of the tests document. A Mac tested with two architectures is two with
/// the same ID.
struct MacDevice: Hashable {
    let identifier: String?
    let architecture: String?

    init(_ device: TestResultsDevice) {
        identifier = device.deviceId
        architecture = device.architecture
    }
}

extension ModernResultReader {
    /// What the tests ran as on each device, where that is certain.
    ///
    /// The tests document has one device for a Mac, however the tests ran, or one
    /// for each architecture. So all actions on that Mac have to say the same, or at
    /// least all with that architecture.
    static func macPlatforms(
        in actions: [LogSection], on devices: [TestResultsDevice]
    ) -> [MacDevice: MacPlatform] {
        let launches = actions.map(\.launches)
        // An action that does not say where it ran may have been on any device.
        guard launches.allSatisfy({ action in
            !action.isEmpty && action.allSatisfy { $0.deviceIdentifier != nil }
        }) else {
            return [:]
        }
        var platforms: [MacDevice: MacPlatform] = [:]
        for device in Set(devices.map(MacDevice.init)) {
            let own = launches
                .map { $0.filter { $0.deviceIdentifier == device.identifier } }
                .filter { !$0.isEmpty }
            platforms[device] = platform(ofAll: own) ?? platform(
                ofAll: own, as: device.architecture,
                among: Set(devices.filter { $0.deviceId == device.identifier }.map(\.architecture))
            )
        }
        return platforms
    }

    private static func platform(ofAll actions: [[TestLaunch]]) -> MacPlatform? {
        let platforms = Set(actions.map(MacPlatform.init(ofActionWith:)))
        return platforms.count == 1 ? platforms.first ?? nil : nil
    }

    /// What the actions with one architecture ran as (#729), or `nil` if the log and
    /// the tests document do not agree on the architectures of this Mac.
    ///
    /// - Parameter listed: The architectures the tests document has for it.
    private static func platform(
        ofAll actions: [[TestLaunch]], as architecture: String?, among listed: Set<String?>
    ) -> MacPlatform? {
        let stated = actions.map { Set($0.map(\.architecture)) }
        // An action has one destination, so all its launches have to state the same.
        guard
            stated.allSatisfy({ $0.count == 1 && !$0.contains(nil) }),
            stated.reduce(into: [], { $0.formUnion($1) }) == listed
        else {
            return nil
        }
        return platform(ofAll: actions.filter { $0.first?.architecture == architecture })
    }

    /// Records a fault if a target is known to have run both as macOS and as Mac
    /// Catalyst on what the tests document lists as one device. It has the results
    /// of the two as repetitions of the same tests, and nothing that says whose is
    /// whose.
    ///
    /// A target with a host app is never known to: see `TestLaunch.platform`. A Mac
    /// tested with two architectures is two devices, and nothing is recorded then,
    /// although one of them can still have the results of two runs.
    func recordMacCatalystBesideMacOS(
        in actions: [LogSection], on devices: [TestResultsDevice]
    ) {
        // Without the actions whose targets contradict each other.
        let launches = actions.map(\.launches)
            .filter { MacPlatform(ofActionWith: $0) != nil }
            .joined()
        for device in devices {
            guard
                let identifier = device.deviceId,
                devices.filter({ $0.deviceId == identifier }).count == 1
            else {
                continue
            }
            let own = Dictionary(
                grouping: launches.filter { $0.deviceIdentifier == identifier }, by: \.target
            )
            let targets = own
                .filter { Set($0.value.compactMap(\.platform)).count > 1 }
                .keys.sorted()
            guard !targets.isEmpty else {
                continue
            }
            faultCollector.record(
                .undistinguishedDevices,
                "\(targets.joined(separator: ", ")) ran as macOS and as Mac Catalyst on "
                    + "\(device.deviceName ?? ""), and Xcode lists both as one device. The report "
                    + "shows their results as attempts of the same tests, and can't tell which "
                    + "is which. To tell them apart, write each run to a bundle of its own and "
                    + "pass both to xchtmlreport, or use --result-reader legacy while Xcode "
                    + "still has the legacy commands"
            )
        }
    }
}
