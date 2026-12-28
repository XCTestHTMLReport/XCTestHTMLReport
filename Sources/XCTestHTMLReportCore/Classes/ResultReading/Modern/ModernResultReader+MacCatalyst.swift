//
//  ModernResultReader+MacCatalyst.swift
//  XCTestHTMLReportCore
//
//  A Mac on which tests ran as macOS or as Mac Catalyst (#682).
//

import Foundation

extension ModernResultReader {
    /// What the tests ran as on each device, by its ID, where that is certain.
    ///
    /// The tests document has one device for a Mac, however the tests ran. So all
    /// actions have to say the same, unless they ran on another device.
    static func macPlatforms(in actions: [LogSection]) -> [String: MacPlatform] {
        let launches = actions.map(\.launches)
        // An action that does not say where it ran may have been on any device.
        guard launches.allSatisfy({ action in
            !action.isEmpty && action.allSatisfy { $0.deviceIdentifier != nil }
        }) else {
            return [:]
        }
        var platforms: [String: MacPlatform] = [:]
        for device in Set(launches.joined().compactMap(\.deviceIdentifier)) {
            let own = launches
                .map { $0.filter { $0.deviceIdentifier == device } }
                .filter { !$0.isEmpty }
                .map(MacPlatform.init(ofActionWith:))
            if let first = own.first, own.allSatisfy({ $0 == first }) {
                platforms[device] = first
            }
        }
        return platforms
    }

    /// Records a fault if a target is known to have run both as macOS and as Mac
    /// Catalyst on what the tests document lists as one device. It has the results
    /// of the two as repetitions of the same tests, and nothing that says whose is
    /// whose.
    ///
    /// A target with a host app is never known to: see `TestLaunch.platform`. A Mac
    /// also tested as x86_64 is two devices, and the log does not say which of them
    /// a launch was on, so nothing is recorded then.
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
