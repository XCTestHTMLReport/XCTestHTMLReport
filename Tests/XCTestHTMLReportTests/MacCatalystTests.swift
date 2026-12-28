//
//  MacCatalystTests.swift
//
//  One Mac tested as macOS and as Mac Catalyst is one device to Xcode (#682).
//

import XCTest
@testable import XCTestHTMLReportCore

final class MacCatalystTests: XCTestCase {
    // MARK: The launch

    func testALaunchSaysWhatTheTestsRanAs() throws {
        let native = try XCTUnwrap(TestLaunch(commandDetails: launch()))
        XCTAssertEqual(native.target, "AppTests")
        XCTAssertEqual(native.deviceIdentifier, "M")
        XCTAssertFalse(native.isMacCatalyst)

        let catalyst = try XCTUnwrap(TestLaunch(commandDetails: launch(catalyst)))
        XCTAssertEqual(catalyst.target, "AppTests")
        XCTAssertEqual(catalyst.deviceIdentifier, "M")
        XCTAssertTrue(catalyst.isMacCatalyst)
    }

    /// Neither a folder, which a project can name, nor anything but the variable.
    func testNothingElseMakesALaunchMacCatalyst() throws {
        for details in [
            launch(folder: "/dd/Debug-maccatalyst"),
            launch("DYLD_FORCE_PLATFORM=2"),
            launch("DYLD_FORCE_PLATFORM=66"),
            launch("MY_DYLD_FORCE_PLATFORM=6"),
            "Launch arguments:\n\(catalyst)\n\n" + launch(),
        ] {
            XCTAssertFalse(
                try XCTUnwrap(TestLaunch(commandDetails: details)).isMacCatalyst, details
            )
        }
    }

    func testOtherCommandsAreNoLaunch() {
        for details in ["", "/b/Session.log", "Environment variables:\n\(catalyst)"] {
            XCTAssertNil(TestLaunch(commandDetails: details), details)
        }
    }

    // MARK: The names

    func testMacCatalystIsNamedBesideTheSameMac() throws {
        let summary = summary([mac(), mac(isMacCatalyst: true)])

        XCTAssertEqual(names(summary), ["My Mac", "My Mac (Mac Catalyst)"])
        XCTAssertTrue(summary.generatedHtmlReport().contains(
            "My Mac (Mac Catalyst) <span class=\"device-row-os\">27.3</span>"
        ))
        XCTAssertEqual(summary.junit(includeRunDestinationInfo: true).suites.map(\.name), [
            "SyntheticTests - My Mac - 27.3", "SyntheticTests - My Mac (Mac Catalyst) - 27.3",
        ])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(summary.generatedJsonReport().utf8)
        ) as? [String: Any])
        XCTAssertEqual(
            (json["runs"] as? [[String: Any]])?.map {
                ($0["destination"] as? [String: Any])?["displayName"] as? String
            },
            ["My Mac", "My Mac (Mac Catalyst)"]
        )
    }

    func testMacCatalystIsNotNamedWhereNothingNeedsTellingApart() {
        for runs in [
            [mac(isMacCatalyst: true)],
            [mac(isMacCatalyst: true), mac(isMacCatalyst: true)],
            [mac(osVersion: "26.4"), mac(isMacCatalyst: true)],
            // A build, which ran no tests.
            [mac(testables: []), mac(isMacCatalyst: true)],
        ] {
            XCTAssertEqual(Set(names(summary(runs))), ["My Mac"])
        }
    }

    func testMacCatalystAndTheArchitecture() {
        // The architecture is enough.
        XCTAssertEqual(
            names(summary([mac("x86_64"), mac(isMacCatalyst: true)])),
            ["My Mac (x86_64)", "My Mac (arm64)"]
        )
        XCTAssertEqual(
            names(summary([mac("x86_64"), mac(), mac(isMacCatalyst: true)])),
            ["My Mac (x86_64)", "My Mac (arm64)", "My Mac (arm64, Mac Catalyst)"]
        )
    }

    // MARK: The modern reader

    /// The bundle Xcode writes for one command with both destinations.
    func testAMacTestedAsBothIsReported() throws {
        let read = try read([action([launch()]), action([launch(catalyst)])])

        XCTAssertEqual(read.faults.map(\.kind), [.undistinguishedDevices])
        let detail = try XCTUnwrap(read.faults.first?.detail)
        XCTAssertTrue(
            detail.hasPrefix("AppTests ran as macOS and as Mac Catalyst on My Mac,"), detail
        )
        // Not one or the other.
        XCTAssertEqual(read.isMacCatalyst, [false])
    }

    func testRunsThatAgreeAreNotReported() throws {
        for (launches, isMacCatalyst) in [
            ([launch(), launch()], false),
            ([launch(catalyst), launch(catalyst)], true),
        ] {
            let read = try read(launches.map { action([$0]) })
            XCTAssertEqual(read.faults.map(\.kind), [])
            XCTAssertEqual(read.isMacCatalyst, [isMacCatalyst])
        }
    }

    /// The log of a bundle with one action is that action's.
    func testABundleWithOneRun() throws {
        for (launches, isMacCatalyst) in [
            ([launch()], false), ([launch(catalyst)], true),
            // A target with a host app does not say what it ran as, but its action
            // has only one destination.
            ([launch(target: "HostedTests"), launch(catalyst)], true),
        ] {
            let read = try read(log: action(launches))
            XCTAssertEqual(read.faults.map(\.kind), [])
            XCTAssertEqual(read.isMacCatalyst, [isMacCatalyst])
        }
    }

    /// Another target may have a host app, and then it proves nothing that the log
    /// does not call it Catalyst.
    func testAnotherTargetIsNotCompared() throws {
        let read = try read([action([launch(target: "HostedTests")]), action([launch(catalyst)])])

        XCTAssertEqual(read.faults.map(\.kind), [])
        XCTAssertEqual(read.isMacCatalyst, [false])
    }

    /// An action that does not say where it ran may have been on this Mac.
    func testAnActionWithoutLaunches() throws {
        let read = try read([action([]), action([launch(catalyst)])])

        XCTAssertEqual(read.faults.map(\.kind), [])
        XCTAssertEqual(read.isMacCatalyst, [false])
    }

    func testAnotherMacIsNotCompared() throws {
        let read = try read(
            [action([launch(on: "N")]), action([launch(catalyst)])],
            devices: [("M", "arm64"), ("N", "arm64")]
        )

        XCTAssertEqual(read.faults.map(\.kind), [])
        XCTAssertEqual(read.isMacCatalyst, [true, false])
    }

    /// Xcode has these as two devices, and a launch does not say which it was on.
    func testArchitecturesOfOneMacAreNotCompared() throws {
        let read = try read(
            [action([launch()]), action([launch(catalyst)])],
            devices: [("M", "x86_64"), ("M", "arm64")]
        )

        XCTAssertEqual(read.faults.map(\.kind), [])
        XCTAssertEqual(read.isMacCatalyst, [false, false])
    }

    /// The span of the run is from the same document, and must survive.
    func testALogWithOtherCommandDetailsIsStillRead() throws {
        for details: Any in ["text", 1, [String: Any](), ["commandDetails": 1]] {
            let log: [String: Any] = [
                "startTime": 1, "duration": 2, "commandInvocationDetails": details,
            ]
            let read = try read(log: log)
            XCTAssertEqual(read.spans, 1)
            XCTAssertEqual(read.isMacCatalyst, [false])
        }
    }

    // MARK: The legacy reader

    func testTheLegacyReaderReadsTheLaunch() throws {
        guard case .use(.legacy) = ResultBackend.legacy.resolve() else {
            throw XCTSkip("Toolchain has no legacy commands.")
        }
        let url = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "SanityResults", withExtension: "xcresult")
        )
        for (variable, isMacCatalyst) in [("OTHER=6", false), (catalyst, true)] {
            let file = ResultFile(
                url: url, faultCollector: FaultCollector(),
                toolClient: LaunchEditingTool(
                    client: XCResultToolClient(bundleURL: url), variable: variable
                )
            )
            XCTAssertEqual(
                try XCTUnwrap(LegacyResultReader(file: file).read())
                    .runs.map(\.destination.isMacCatalyst),
                [isMacCatalyst]
            )
        }
    }
}

// MARK: - Helpers

extension MacCatalystTests {
    private struct Read {
        let isMacCatalyst: [Bool]
        let spans: Int?
        let faults: [Fault]
    }

    private struct CraftedClient: XCResultToolInvoking {
        let log: Data
        let tests: Data

        var bundleDescription: String {
            "Crafted.xcresult"
        }

        func run(_ arguments: [String]) throws -> Data {
            if arguments.contains("log") {
                return log
            }
            return arguments.contains("summary") ? Data(#"{"totalTestCount": 0}"#.utf8) : tests
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: run(arguments))
        }
    }

    /// The real tool, with one more variable in the environment of each launch.
    private struct LaunchEditingTool: XCResultToolInvoking {
        let client: XCResultToolClient
        let variable: String

        var bundleDescription: String {
            client.bundleDescription
        }

        func run(_ arguments: [String]) throws -> Data {
            try client.run(arguments)
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try client.json(arguments, as: type)
        }

        func runUnversioned(_ arguments: [String]) throws -> Data {
            let answer = try client.runUnversioned(arguments)
            return Data(String(bytes: answer, encoding: .utf8)?.replacingOccurrences(
                of: #"Environment variables:\n"#, with: #"Environment variables:\n\#(variable)\n"#
            ).utf8 ?? "".utf8)
        }
    }

    private var catalyst: String {
        "DYLD_FORCE_PLATFORM=6"
    }

    /// What Xcode 27.1 and 27.3 write, without the variables that do not matter.
    private func launch(
        _ variable: String = "TERM=dumb", target: String = "AppTests", on device: String = "M",
        folder: String = "/dd/Debug"
    ) -> String {
        """
        Environment variables:
        RUN_DESTINATION_DEVICE_UDID=\(device)
        DYLD_LIBRARY_PATH=\(folder)
        \(variable)
        XCTestBundlePath=\(folder)/\(target).xctest
        """
    }

    private func action(_ launches: [String]) -> [String: Any] {
        let sections = launches.map { ["commandInvocationDetails": ["commandDetails": $0]] }
        return [
            "title": "Test App", "startTime": 1, "duration": 2,
            "subsections": [["title": "Launch actions", "subsections": sections]],
        ]
    }

    private func read(
        _ actions: [[String: Any]], devices: [(id: String, architecture: String)] = [("M", "arm64")]
    ) throws -> Read {
        try read(log: ["title": "Action Log", "subsections": actions], devices: devices)
    }

    private func read(
        log: [String: Any], devices: [(id: String, architecture: String)] = [("M", "arm64")]
    ) throws -> Read {
        let faults = FaultCollector()
        let result = try XCTUnwrap(ModernResultReader(
            client: CraftedClient(
                log: JSONSerialization.data(withJSONObject: log),
                tests: JSONSerialization.data(withJSONObject: [
                    "devices": devices.map {
                        [
                            "deviceId": $0.id, "deviceName": "My Mac",
                            "architecture": $0.architecture, "osVersion": "27.3",
                        ]
                    },
                    "testNodes": [],
                ])
            ),
            payloadStore: nil, faultCollector: faults
        ).read())
        return Read(
            isMacCatalyst: result.runs.map(\.destination.isMacCatalyst),
            spans: result.actionSpans?.count,
            faults: faults.faults
        )
    }

    private func mac(
        _ architecture: String = "arm64", isMacCatalyst: Bool = false, osVersion: String = "27.3",
        testables: [ParsedTestable] = SyntheticResult.parsedRun.testables
    ) -> ParsedRun {
        ParsedRun(
            destination: ParsedDestination(
                displayName: "My Mac", deviceIdentifier: "M", modelName: "MacBook Pro",
                operatingSystemVersion: osVersion, architecture: architecture,
                isMacCatalyst: isMacCatalyst
            ),
            logReference: SyntheticResult.logReference,
            testables: testables
        )
    }

    private func summary(_ runs: [ParsedRun]) -> Summary {
        Summary(
            parsedRuns: runs, payloads: SyntheticResult.payloads, renderingMode: .linking,
            downsizeImagesEnabled: false, downsizeScaleFactor: 0.5, bundleNames: ["Synthetic"]
        )
    }

    private func names(_ summary: Summary) -> [String] {
        summary.runs.map(\.runDestination.name)
    }
}
