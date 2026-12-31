//
//  MacCatalystReportTests.swift
//
//  What a report says of a Mac tested as macOS and as Mac Catalyst, from the
//  action log on (#682). `MacCatalystTests` has the parts.
//

import XCTest
@testable import XCTestHTMLReportCore

final class MacCatalystReportTests: XCTestCase, MacLaunches {
    func testTheSecondRunIsNamed() throws {
        let report = try report([
            [action([launch()])], [action([launch(catalyst)])],
        ])

        XCTAssertEqual(report.names, ["My Mac", "My Mac (Mac Catalyst)"])
        XCTAssertEqual(report.faults, [])
    }

    /// Both ran as Mac Catalyst, but only the second has a target that says so.
    func testTwoCatalystRunsDoNotLookLikeMacOSAndCatalyst() throws {
        let hostedOnly = [action([hosted()])]
        let both = [action([hosted(), launch(catalyst, target: "Other")])]

        XCTAssertEqual(try report([hostedOnly, both]).names, ["My Mac", "My Mac"])
        // Nor does a macOS run beside them make it certain what the first one is.
        XCTAssertEqual(
            try report([hostedOnly, both, [action([launch()])]]).names,
            ["My Mac", "My Mac", "My Mac"]
        )
    }

    /// The first ran as macOS, the second as Mac Catalyst.
    func testAVariableSetByTheUserNamesNoRunWithAHostApp() throws {
        let byUser = action([hosted(variable: catalyst)])

        XCTAssertEqual(try report([[byUser], [action([hosted()])]]).names, ["My Mac", "My Mac"])
        XCTAssertEqual(try report([[byUser], [action([launch()])]]).names, ["My Mac", "My Mac"])
        XCTAssertEqual(try report([[byUser, action([hosted()])]]).faults, [])
    }

    /// Both ran as Mac Catalyst, in projects that have a target of the same name.
    func testNoMacOSRunIsMadeUpForATargetOfTheSameName() throws {
        let report = try report([[action([hosted()]), action([launch(catalyst)])]])

        XCTAssertEqual(report.names, ["My Mac"])
        XCTAssertEqual(report.faults, [])
    }

    /// A merged bundle, in which Xcode lists a device for each architecture (#729).
    func testARunInABundleWithBothIsNamed() throws {
        let macOS = action([launch()], as: "arm64")
        let macCatalyst = action([launch(catalyst)], as: "arm64e")
        for actions in [[macOS, macCatalyst], [macCatalyst, macOS]] {
            let report = try report([actions], architectures: ["arm64", "arm64e"])
            XCTAssertEqual(report.names, ["My Mac (arm64)", "My Mac (arm64e, Mac Catalyst)"])
            XCTAssertEqual(report.faults, [])
        }
    }

    func testNoRunInABundleWithBothIsNamedIfTheLogIsNotClear() throws {
        for macCatalyst in [
            action([launch(catalyst)]),
            action([launch(catalyst)], as: "arm64"),
            action([launch(catalyst)], as: "x86_64"),
        ] {
            XCTAssertEqual(
                try report(
                    [[action([launch()], as: "arm64"), macCatalyst]],
                    architectures: ["arm64", "arm64e"]
                ).names,
                ["My Mac (arm64)", "My Mac (arm64e)"]
            )
        }
    }

    // MARK: Private

    /// The report of these bundles, each with these actions.
    private func report(
        _ bundles: [[[String: Any]]], architectures: [String] = ["arm64"]
    ) throws -> (names: [String], faults: [Fault.Kind]) {
        let faults = FaultCollector()
        let runs = try bundles.flatMap { actions in
            try XCTUnwrap(CraftedMacBundle(
                log: ["title": "Action Log", "subsections": actions], devices: architectures.map { (
                    "M",
                    $0
                ) }
            ).read(faults: faults)).runs
        }
        let summary = Summary(
            parsedRuns: runs, payloads: SyntheticResult.payloads, renderingMode: .linking,
            downsizeImagesEnabled: false, downsizeScaleFactor: 0.5, bundleNames: ["Crafted"]
        )
        return (summary.runs.map(\.runDestination.name), faults.faults.map(\.kind))
    }
}

// MARK: - MacLaunches

/// What Xcode 27.1 and 27.3 write of a launch, without the variables that do not
/// matter.
protocol MacLaunches {}

extension MacLaunches {
    var catalyst: String {
        "DYLD_FORCE_PLATFORM=6"
    }

    /// Without a host app.
    func launch(
        _ variable: String = "TERM=dumb", target: String = "AppTests", on device: String = "M",
        folder: String = "/dd/Debug"
    ) -> String {
        """
        Environment variables:
        RUN_DESTINATION_DEVICE_UDID=\(device)
        RUN_DESTINATION_DEVICE_PLATFORM_IDENTIFIER=com.apple.platform.macosx
        DYLD_LIBRARY_PATH=\(folder)
        \(variable)
        XCTestBundlePath=\(folder)/\(target).xctest
        """
    }

    /// The same target with a host app.
    func hosted(variable: String = "TERM=dumb") -> String {
        launch("XCInjectBundleInto=unused\n\(variable)").replacingOccurrences(
            of: "XCTestBundlePath=/dd/Debug/", with: "XCTestBundlePath=Contents/PlugIns/"
        )
    }

    /// - Parameter architectures: What the section around each launch states.
    func action(_ launches: [String], as architectures: String...) -> [String: Any] {
        action(launches.map { section($0, as: architectures) })
    }

    func action(_ sections: [[String: Any]]) -> [String: Any] {
        [
            "title": "Test App", "startTime": 1, "duration": 2,
            "subsections": [["title": "Launch actions", "subsections": sections]],
        ]
    }

    func section(_ launch: String, as architectures: [String]) -> [String: Any] {
        [
            "title": "Launch AppTests",
            "messages": (["Device Identifier: M"] + architectures.map {
                "Target Architecture: \($0)"
            }).map { ["title": $0, "shortTitle": $0, "type": "notice"] },
            "subsections": [[
                "title": "Launching AppTests",
                "commandInvocationDetails": ["commandDetails": launch],
            ]],
        ]
    }
}

// MARK: - CraftedMacBundle

/// A bundle with one test, for the modern reader.
struct CraftedMacBundle {
    let log: [String: Any]
    let devices: [(id: String, architecture: String)]

    func read(faults: FaultCollector) throws -> ParsedResult? {
        let test = ["nodeType": "Test Case", "name": "t()", "result": "Passed"]
        let bundle: [String: Any] = [
            "nodeType": "Unit test bundle", "name": "AppTests", "children": [test],
        ]
        return try ModernResultReader(
            client: Client(
                log: JSONSerialization.data(withJSONObject: log),
                tests: JSONSerialization.data(withJSONObject: [
                    "devices": devices.map {
                        [
                            "deviceId": $0.id, "deviceName": "My Mac",
                            "architecture": $0.architecture, "osVersion": "27.3",
                        ]
                    },
                    "testNodes": [["nodeType": "Test Plan", "children": [bundle]]],
                ])
            ),
            payloadStore: nil, faultCollector: faults
        ).read()
    }

    private struct Client: XCResultToolInvoking {
        let log: Data
        let tests: Data

        var bundleDescription: String {
            "Crafted.xcresult"
        }

        func run(_ arguments: [String]) throws -> Data {
            if arguments.contains("log") {
                return log
            }
            return arguments.contains("summary") ? Data(#"{"totalTestCount": 1}"#.utf8) : tests
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: run(arguments))
        }
    }
}
