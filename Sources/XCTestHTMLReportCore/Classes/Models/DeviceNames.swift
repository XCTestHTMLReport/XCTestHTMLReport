//
//  DeviceNames.swift
//  XCTestHTMLReportCore
//
//  One Mac can be tested as arm64 and as x86_64, and a simulator too where it
//  still runs under Rosetta. Those are two devices with one name (#635).
//

import Foundation

/// What the report calls its devices: the name in the bundle, followed by the
/// architecture where devices of the same name and OS version differ in it.
///
/// Needs the devices of every bundle in the report, so it can only be made once
/// all of them are read.
struct DeviceNames {
    /// What the report shows of a device wherever it names one. The model is
    /// not in JUnit.
    private struct Label: Hashable {
        let name: String
        let osVersion: String
    }

    private let architectures: [Label: Set<String>]

    init(of runs: [ParsedRun]) {
        architectures = runs.map(\.destination).reduce(into: [:]) { result, device in
            guard let architecture = device.architecture, !architecture.isEmpty else {
                return
            }
            let label = Label(name: device.displayName, osVersion: device.operatingSystemVersion)
            result[label, default: []].insert(architecture)
        }
    }

    func name(for name: String, osVersion: String, architecture: String?) -> String {
        guard
            let architecture, !architecture.isEmpty,
            let all = architectures[Label(name: name, osVersion: osVersion)], all.count > 1
        else {
            return name
        }
        return "\(name) (\(architecture))"
    }
}

extension Run {
    func renamingDevice(with names: DeviceNames) -> Run {
        var run = self
        let device = runDestination.targetDevice
        run.runDestination.name = names.name(
            for: runDestination.name, osVersion: device.osVersion, architecture: device.architecture
        )
        return run
    }
}

extension ParsedRun {
    func renamingDevice(with names: DeviceNames) -> ParsedRun {
        let name = names.name(
            for: destination.displayName, osVersion: destination.operatingSystemVersion,
            architecture: destination.architecture
        )
        return ParsedRun(
            destination: ParsedDestination(
                displayName: name,
                deviceIdentifier: destination.deviceIdentifier,
                modelName: destination.modelName,
                operatingSystemVersion: destination.operatingSystemVersion,
                architecture: destination.architecture
            ),
            logReference: logReference,
            testables: testables
        )
    }
}
