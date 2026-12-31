//
//  MacCatalystArchitectureTests.swift
//
//  One Mac tested as macOS and as Mac Catalyst in one bundle, for the modern
//  reader. With two architectures it is two devices, and the action log says
//  which launch was on which (#729).
//

import XCTest
@testable import XCTestHTMLReportCore

final class MacCatalystArchitectureTests: XCTestCase, MacLaunches {
    /// The log has the architecture of each launch (#729).
    func testTheArchitectureOfALaunchTellsWhichDeviceItWasOn() throws {
        for (actions, platforms) in [
            (
                [action([launch()], as: "x86_64"), action([launch(catalyst)], as: "arm64")],
                [MacPlatform.macOS, .macCatalyst]
            ),
            (
                [action([launch()], as: "arm64"), action([launch(catalyst)], as: "x86_64")],
                [.macCatalyst, .macOS]
            ),
            // A run that may be either takes nothing from the other one.
            (
                [action([hosted()], as: "x86_64"), action([launch(catalyst)], as: "arm64")],
                [nil, .macCatalyst]
            ),
            // Two runs on the second device, which are one to Xcode.
            (
                [
                    action([launch()], as: "x86_64"), action([launch()], as: "arm64"),
                    action([launch(catalyst)], as: "arm64"),
                ],
                [.macOS, nil]
            ),
        ] as [([[String: Any]], [MacPlatform?])] {
            let read = try read(actions, devices: [("M", "x86_64"), ("M", "arm64")])
            XCTAssertEqual(read.faults.map(\.kind), [])
            XCTAssertEqual(read.platforms, platforms)
        }
    }

    func testAnUnclearArchitectureTellsNothing() throws {
        let macOS = action([launch()], as: "x86_64")
        let onArm = section(launch(catalyst), as: ["arm64"])
        for macCatalyst in [
            // Not stated, stated twice, or the same as for macOS.
            action([launch(catalyst)]),
            action([launch(catalyst)], as: "arm64", "x86_64"),
            action([launch(catalyst)], as: "x86_64"),
            // The tests document has no such device.
            action([launch(catalyst)], as: "arm64e"),
            // One action ran on one device.
            action([onArm, section(launch(catalyst, target: "Other"), as: ["x86_64"])]),
            action([onArm, section(launch(catalyst, target: "Other"), as: [])]),
        ] {
            let read = try read([macOS, macCatalyst], devices: [("M", "x86_64"), ("M", "arm64")])
            XCTAssertEqual(read.faults.map(\.kind), [])
            XCTAssertEqual(read.platforms, [nil, nil])
        }
        // The tests document does not state it.
        let read = try read(
            [macOS, action([onArm])], devices: [("M", "x86_64"), ("M", "")]
        )
        XCTAssertEqual(read.platforms, [nil, nil])
    }

    /// Two runs with one architecture stay one device, and the fault stays too.
    func testAMacTestedAsBothWithOneArchitectureIsReported() throws {
        let read = try read([
            action([launch()], as: "arm64"), action([launch(catalyst)], as: "arm64"),
        ])

        XCTAssertEqual(read.faults.map(\.kind), [.undistinguishedDevices])
        XCTAssertEqual(read.platforms, [nil])
    }

    // MARK: Private

    private func read(
        _ actions: [[String: Any]], devices: [(id: String, architecture: String)] = [("M", "arm64")]
    ) throws -> (platforms: [MacPlatform?], faults: [Fault]) {
        let faults = FaultCollector()
        let result = try XCTUnwrap(CraftedMacBundle(
            log: ["title": "Action Log", "subsections": actions], devices: devices
        ).read(faults: faults))
        return (result.runs.map(\.destination.macPlatform), faults.faults)
    }
}
