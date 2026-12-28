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

    // MARK: Private

    /// The report of these bundles, each with these actions.
    private func report(
        _ bundles: [[[String: Any]]]
    ) throws -> (names: [String], faults: [Fault.Kind]) {
        let faults = FaultCollector()
        let runs = try bundles.flatMap { actions in
            try XCTUnwrap(CraftedMacBundle(
                log: ["title": "Action Log", "subsections": actions], devices: [("M", "arm64")]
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

    func action(_ launches: [String]) -> [String: Any] {
        let sections = launches.map { ["commandInvocationDetails": ["commandDetails": $0]] }
        return [
            "title": "Test App", "startTime": 1, "duration": 2,
            "subsections": [["title": "Launch actions", "subsections": sections]],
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
