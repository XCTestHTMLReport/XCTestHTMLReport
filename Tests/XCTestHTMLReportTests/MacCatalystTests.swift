//
//  MacCatalystTests.swift
//
//  One Mac tested as macOS and as Mac Catalyst is one device to Xcode (#682).
//

import XCTest
@testable import XCTestHTMLReportCore

final class MacCatalystTests: XCTestCase, MacLaunches {
    // MARK: The launch

    func testALaunchSaysWhatTheTestsRanAs() throws {
        for (variable, platform) in [("TERM=dumb", MacPlatform.macOS), (catalyst, .macCatalyst)] {
            let read = try XCTUnwrap(TestLaunch(commandDetails: launch(variable)))
            XCTAssertEqual(read.target, "AppTests")
            XCTAssertEqual(read.deviceIdentifier, "M")
            XCTAssertEqual(read.platform, platform)
        }
    }

    /// Neither a folder, which a project can name, nor another variable.
    func testNothingElseMakesALaunchMacCatalyst() throws {
        for details in [
            launch(folder: "/dd/Debug-maccatalyst"),
            launch("MY_DYLD_FORCE_PLATFORM=6"),
            "Launch arguments:\n\(catalyst)\n\n" + launch(),
        ] {
            XCTAssertEqual(
                try XCTUnwrap(TestLaunch(commandDetails: details)).platform, .macOS, details
            )
        }
    }

    /// With a host app Xcode does not set the variable for Catalyst, and a user who
    /// sets it changes nothing.
    func testALaunchWithAHostAppDoesNotSay() throws {
        for details in [
            hosted(), hosted(variable: catalyst),
            // The runner of UI tests is one too, without a variable of its own.
            hosted().replacingOccurrences(of: "XCInjectBundleInto=unused\n", with: ""),
            launch("XCInjectBundleInto=unused"),
        ] {
            let read = try XCTUnwrap(TestLaunch(commandDetails: details))
            XCTAssertEqual(read.target, "AppTests")
            XCTAssertNil(read.platform, details)
        }
    }

    func testAnyOtherLaunchDoesNotSay() throws {
        for details in [
            launch("DYLD_FORCE_PLATFORM=2"),
            launch("DYLD_FORCE_PLATFORM=66"),
            launch("DYLD_FORCE_PLATFORM=2\n\(catalyst)"),
            launch().replacingOccurrences(of: "platform.macosx", with: "platform.iphonesimulator"),
            launch().replacingOccurrences(of: "RUN_DESTINATION_DEVICE_PLATFORM", with: "OTHER"),
        ] {
            XCTAssertNil(try XCTUnwrap(TestLaunch(commandDetails: details)).platform, details)
        }
    }

    func testOtherCommandsAreNoLaunch() {
        for details in ["", "/b/Session.log", "Environment variables:\n\(catalyst)"] {
            XCTAssertNil(TestLaunch(commandDetails: details), details)
        }
    }

    // MARK: The names

    func testMacCatalystIsNamedBesideTheSameMac() throws {
        let summary = summary([mac(), mac(as: .macCatalyst)])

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
            [mac(as: .macCatalyst)],
            [mac(as: .macCatalyst), mac(as: .macCatalyst)],
            [mac(osVersion: "26.4"), mac(as: .macCatalyst)],
            // A build, which ran no tests.
            [mac(testables: []), mac(as: .macCatalyst)],
        ] {
            XCTAssertEqual(Set(names(summary(runs))), ["My Mac"])
        }
    }

    /// The plain name of a run that may have been Catalyst too would look like macOS.
    func testMacCatalystIsNotNamedBesideARunThatMayBeEither() {
        for runs in [
            [mac(as: nil), mac(as: .macCatalyst)],
            [mac(as: nil), mac(), mac(as: .macCatalyst)],
        ] {
            XCTAssertEqual(Set(names(summary(runs))), ["My Mac"])
        }
    }

    func testMacCatalystAndTheArchitecture() {
        // The architecture tells them apart, but not which one is Mac Catalyst (#729).
        for (macOS, macCatalyst) in [("arm64", "arm64e"), ("x86_64", "arm64"), ("", "arm64")] {
            let plain = macOS.isEmpty ? "My Mac" : "My Mac (\(macOS))"
            let catalyst = macOS.isEmpty ? "Mac Catalyst" : "\(macCatalyst), Mac Catalyst"
            XCTAssertEqual(
                names(summary([mac(macOS), mac(macCatalyst, as: .macCatalyst)])),
                [plain, "My Mac (\(catalyst))"]
            )
        }
        XCTAssertEqual(
            names(summary([mac("x86_64"), mac(), mac(as: .macCatalyst)])),
            ["My Mac (x86_64)", "My Mac (arm64)", "My Mac (arm64, Mac Catalyst)"]
        )
    }

    func testMacCatalystBesideARunOfAnotherArchitectureThatMayBeEither() {
        XCTAssertEqual(
            names(summary([mac(as: nil), mac("arm64e", as: .macCatalyst)])),
            ["My Mac (arm64)", "My Mac (arm64e)"]
        )
        XCTAssertEqual(
            names(summary([mac("x86_64", as: nil), mac(), mac("arm64e", as: .macCatalyst)])),
            ["My Mac (x86_64)", "My Mac (arm64)", "My Mac (arm64e)"]
        )
        // Without the addition, the two as arm64 would have one name.
        XCTAssertEqual(
            names(summary([mac("x86_64", as: nil), mac(), mac(as: .macCatalyst)])),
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
        XCTAssertEqual(read.platforms, [nil])
    }

    func testRunsThatAgreeAreNotReported() throws {
        for (launches, platform) in [
            ([launch(), launch()], MacPlatform.macOS),
            ([launch(catalyst), launch(catalyst)], .macCatalyst),
        ] {
            let read = try read(launches.map { action([$0]) })
            XCTAssertEqual(read.faults.map(\.kind), [])
            XCTAssertEqual(read.platforms, [platform])
        }
    }

    /// The log of a bundle with one action is that action's.
    func testABundleWithOneRun() throws {
        for (launches, platform) in [
            ([launch()], MacPlatform.macOS), ([launch(catalyst)], .macCatalyst),
            ([hosted(variable: catalyst)], nil),
            // A target with a host app does not say what it ran as, but its action
            // has only one destination.
            ([hosted(), launch(target: "Other")], .macOS),
            ([hosted(), launch(catalyst, target: "Other")], .macCatalyst),
            // These cannot both be right.
            ([launch(), launch(catalyst, target: "Other")], nil),
        ] {
            let read = try read(log: action(launches))
            XCTAssertEqual(read.faults.map(\.kind), [])
            XCTAssertEqual(read.platforms, [platform])
        }
    }

    /// Two runs as macOS of a target with a host app, one with the variable set by
    /// the user, or a target of the same name without one in another project.
    func testATargetWithAHostAppIsNotReported() throws {
        for launches in [
            [hosted(), hosted(variable: catalyst)],
            [hosted(), launch(catalyst)],
            [hosted(variable: catalyst), launch()],
        ] {
            let read = try read(launches.map { action([$0]) })
            XCTAssertEqual(read.faults.map(\.kind), [])
            XCTAssertEqual(read.platforms, [nil])
        }
    }

    func testAnActionThatContradictsItselfIsNotReported() throws {
        let read = try read([
            action([launch(), launch(catalyst, target: "Other")]), action([launch(catalyst)]),
        ])

        XCTAssertEqual(read.faults.map(\.kind), [])
        XCTAssertEqual(read.platforms, [nil])
    }

    /// An action that does not say where it ran may have been on this Mac.
    func testAnActionWithoutLaunches() throws {
        let read = try read([action([]), action([launch(catalyst)])])

        XCTAssertEqual(read.faults.map(\.kind), [])
        XCTAssertEqual(read.platforms, [nil])
    }

    func testAnotherMacIsNotCompared() throws {
        let read = try read(
            [action([launch(on: "N")]), action([launch(catalyst)])],
            devices: [("M", "arm64"), ("N", "arm64")]
        )

        XCTAssertEqual(read.faults.map(\.kind), [])
        XCTAssertEqual(read.platforms, [.macCatalyst, .macOS])
    }

    /// Xcode has these as two devices, and this log does not say which a launch was on.
    func testArchitecturesOfOneMacAreNotCompared() throws {
        let read = try read(
            [action([launch()]), action([launch(catalyst)])],
            devices: [("M", "x86_64"), ("M", "arm64")]
        )

        XCTAssertEqual(read.faults.map(\.kind), [])
        XCTAssertEqual(read.platforms, [nil, nil])
    }

    /// The span of the run is from the same document, and must survive.
    func testALogWithOtherCommandDetailsIsStillRead() throws {
        for details: Any in ["text", 1, [String: Any](), ["commandDetails": 1]] {
            let log: [String: Any] = [
                "startTime": 1, "duration": 2, "commandInvocationDetails": details,
            ]
            let read = try read(log: log)
            XCTAssertEqual(read.spans, 1)
            XCTAssertEqual(read.platforms, [nil])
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
        let withoutHost = [
            // The runner of the UI tests in this bundle, which ran on a simulator.
            "XCTestBundlePath=PlugIns": #"XCTestBundlePath=\/PlugIns"#,
            "com.apple.platform.iphonesimulator": "com.apple.platform.macosx",
        ]
        let variable = ["Environment variables:": #"Environment variables:\n\#(catalyst)"#]
        for (edits, platform) in [
            (withoutHost, MacPlatform.macOS),
            (withoutHost.merging(variable) { $1 }, .macCatalyst),
            (variable, nil),
        ] {
            let file = ResultFile(
                url: url, faultCollector: FaultCollector(),
                toolClient: LaunchEditingTool(
                    client: XCResultToolClient(bundleURL: url), edits: edits
                )
            )
            XCTAssertEqual(
                try XCTUnwrap(LegacyResultReader(file: file).read())
                    .runs.map(\.destination.macPlatform),
                [platform]
            )
        }
    }
}

// MARK: - Helpers

extension MacCatalystTests {
    private struct Read {
        let platforms: [MacPlatform?]
        let spans: Int?
        let faults: [Fault]
    }

    /// The real tool, with these texts replaced in what it says of the launches.
    private struct LaunchEditingTool: XCResultToolInvoking {
        let client: XCResultToolClient
        let edits: [String: String]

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
            let text = edits.reduce(String(bytes: answer, encoding: .utf8) ?? "") { text, edit in
                text.replacingOccurrences(of: edit.key, with: edit.value)
            }
            return Data(text.utf8)
        }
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
        let result = try XCTUnwrap(
            CraftedMacBundle(log: log, devices: devices).read(faults: faults)
        )
        return Read(
            platforms: result.runs.map(\.destination.macPlatform),
            spans: result.actionSpans?.count,
            faults: faults.faults
        )
    }

    private func mac(
        _ architecture: String = "arm64", as platform: MacPlatform? = .macOS,
        osVersion: String = "27.3",
        testables: [ParsedTestable] = SyntheticResult.parsedRun.testables
    ) -> ParsedRun {
        ParsedRun(
            destination: ParsedDestination(
                displayName: "My Mac", deviceIdentifier: "M", modelName: "MacBook Pro",
                operatingSystemVersion: osVersion, architecture: architecture,
                macPlatform: platform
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
