//
//  ModernResultReader+MacCatalyst.swift
//  XCTestHTMLReportCore
//
//  A Mac on which tests ran as Mac Catalyst (#682).
//

import Foundation

extension ModernResultReader {
    /// The IDs of the devices on which all tests ran as Mac Catalyst.
    ///
    /// The tests document has one device for a Mac, however the tests ran. So each
    /// action has to say so, or that it ran on another device.
    static func macCatalystDevices(in actions: [LogSection]) -> Set<String> {
        let launches = actions.map(\.launches)
        let candidates = Set(
            launches.joined().filter(\.isMacCatalyst)
                .compactMap(\.deviceIdentifier)
        )
        return candidates.filter { device in
            launches.allSatisfy { action in
                // One target is enough, as an action has one destination.
                action.contains { $0.deviceIdentifier == device && $0.isMacCatalyst }
                    || !action.isEmpty && action.allSatisfy { launch in
                        launch.deviceIdentifier.map { $0 != device } ?? false
                    }
            }
        }
    }

    /// Records a fault if a target ran both as macOS and as Mac Catalyst on what
    /// the tests document lists as one device. It has the results of the two as
    /// repetitions of the same tests, and nothing that says whose is whose.
    ///
    /// Only the same target is compared, because of a target with a host app the
    /// log does not say that it ran as Catalyst: see `TestLaunch.isMacCatalyst`.
    /// A Mac also tested as x86_64 is two devices, and the log does not say which
    /// of them a launch was on, so nothing is recorded then.
    func recordMacCatalystBesideMacOS(
        in actions: [LogSection], on devices: [TestResultsDevice]
    ) {
        let launches = actions.flatMap(\.launches)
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
            let targets = own.filter { Set($0.value.map(\.isMacCatalyst)).count > 1 }.keys.sorted()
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
