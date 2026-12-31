//
//  DeviceNames.swift
//  XCTestHTMLReportCore
//
//  One Mac can be tested as arm64 and as x86_64, and a simulator too where it
//  still runs under Rosetta. Those are two devices with one name (#635). So is
//  a Mac tested as macOS and as Mac Catalyst (#682).
//

import Foundation

/// What the report calls its devices: the name in the bundle, followed by the
/// architecture where devices of the same name and OS version differ in it, and
/// by "Mac Catalyst" beside the same Mac tested as macOS.
///
/// Beside a run that may have been either, the name of that one would look like
/// macOS, so no name says anything then. It still does if that run has another
/// architecture and the others would have the same name without it.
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

    /// What the tests ran as on a device.
    struct Platform: Hashable {
        let architecture: String?
        /// `nil` if the bundle does not say.
        let mac: MacPlatform?

        fileprivate var knownArchitecture: String? {
            architecture?.isEmpty == true ? nil : architecture
        }
    }

    private let platforms: [Label: Set<Platform>]

    /// A run without tests does not count. For a build merged with a test run,
    /// only the modern reader has one.
    init(of runs: [ParsedRun]) {
        platforms = runs.filter(\.hasTests).reduce(into: [:]) { result, run in
            let device = run.destination
            let label = Label(name: device.displayName, osVersion: device.operatingSystemVersion)
            result[label, default: []].insert(device.platform)
        }
    }

    func name(for name: String, osVersion: String, platform: Platform) -> String {
        let all = platforms[Label(name: name, osVersion: osVersion)] ?? []
        var additions: [String] = []
        if let own = platform.knownArchitecture,
           Set(all.compactMap(\.knownArchitecture)).count > 1
        {
            additions.append(own)
        }
        // Tests as Mac Catalyst can have another architecture than those as macOS
        // (#729).
        let alike = all.filter { $0.knownArchitecture == platform.knownArchitecture }
        if platform.mac == .macCatalyst,
           [all, alike].contains(where: { Set($0.map(\.mac)) == [.macOS, .macCatalyst] })
        {
            additions.append("Mac Catalyst")
        }
        return additions.isEmpty ? name : "\(name) (\(additions.joined(separator: ", ")))"
    }
}

private extension ParsedDestination {
    var platform: DeviceNames.Platform {
        .init(architecture: architecture, mac: macPlatform)
    }
}

extension Run {
    func renamingDevice(with names: DeviceNames) -> Run {
        var run = self
        let device = runDestination.targetDevice
        run.runDestination.name = names.name(
            for: runDestination.name, osVersion: device.osVersion,
            platform: .init(architecture: device.architecture, mac: device.macPlatform)
        )
        return run
    }
}

extension ParsedRun {
    /// Whether the report shows a test for this run. A group with nothing in it
    /// is shown as one: the legacy reader has no more of a run that crashed, or
    /// of tests that could not be read.
    fileprivate var hasTests: Bool {
        testables.contains { !$0.nodes.isEmpty }
    }

    func renamingDevice(with names: DeviceNames) -> ParsedRun {
        let name = names.name(
            for: destination.displayName, osVersion: destination.operatingSystemVersion,
            platform: destination.platform
        )
        return ParsedRun(
            destination: ParsedDestination(
                displayName: name,
                deviceIdentifier: destination.deviceIdentifier,
                modelName: destination.modelName,
                operatingSystemVersion: destination.operatingSystemVersion,
                architecture: destination.architecture,
                macPlatform: destination.macPlatform
            ),
            logReference: logReference,
            testables: testables
        )
    }
}
