//
//  DeviceNamesTests.swift
//
//  One Mac tested as arm64 and as x86_64 is two devices with the same name
//  (#635). The report then says which is which, and nowhere else.
//

import XCTest
@testable import XCTestHTMLReportCore

final class DeviceNamesTests: XCTestCase {
    // MARK: Internal

    func testArchitecturesTellDevicesOfTheSameNameApart() throws {
        let summary = summary([mac("arm64"), mac("x86_64")])

        XCTAssertEqual(names(summary), ["My Mac (arm64)", "My Mac (x86_64)"])
        XCTAssertEqual(try jsonNames(summary), ["My Mac (arm64)", "My Mac (x86_64)"])

        let html = summary.generatedHtmlReport()
        for architecture in ["arm64", "x86_64"] {
            XCTAssertTrue(html.contains(
                "My Mac (\(architecture)) <span class=\"device-row-os\">27.3</span>"
            ))
        }

        let junit = summary.junit(includeRunDestinationInfo: true)
        XCTAssertEqual(junit.suites.map(\.name), [
            "SyntheticTests - My Mac (arm64) - 27.3", "SyntheticTests - My Mac (x86_64) - 27.3",
        ])
        for (suite, architecture) in zip(junit.suites, ["arm64", "x86_64"]) {
            XCTAssertFalse(suite.cases.isEmpty)
            for testCase in suite.cases {
                XCTAssertTrue(
                    testCase.classname.hasSuffix(" - My Mac (\(architecture)) - 27.3"),
                    testCase.classname
                )
            }
        }
    }

    /// Without the device in the names, there is nothing to tell apart in them.
    func testJUnitWithoutDevicesIsUnchanged() {
        let junit = summary([mac("arm64"), mac("x86_64")]).junit(includeRunDestinationInfo: false)

        XCTAssertEqual(junit.suites.map(\.name), ["SyntheticTests", "SyntheticTests"])
        XCTAssertFalse(junit.suites.flatMap(\.cases).contains { $0.classname.contains("Mac") })
    }

    /// Merged bundles can hold several runs of each.
    func testEveryRunOfSuchADeviceIsNamedTheSame() {
        XCTAssertEqual(
            names(summary([mac("arm64"), mac("arm64"), mac("x86_64")])),
            ["My Mac (arm64)", "My Mac (arm64)", "My Mac (x86_64)"]
        )
    }

    func testOtherDevicesKeepTheirNames() {
        for others in [
            [mac("arm64")],
            [mac("arm64"), mac("arm64")],
            // The version tells them apart, in every report.
            [mac("arm64"), mac("x86_64", osVersion: "26.4")],
            [mac("arm64"), mac("x86_64", name: "Phone")],
        ] {
            XCTAssertEqual(
                names(summary(others)), others.map(\.destination.displayName)
            )
        }
        XCTAssertEqual(
            names(summary([mac("arm64"), mac("arm64", name: "Phone"), mac("x86_64")])),
            ["My Mac (arm64)", "Phone", "My Mac (x86_64)"]
        )
    }

    /// An unknown architecture is no other architecture, and it is not made up.
    func testAnUnknownArchitectureIsNotNamed() {
        for unknown in [nil, ""] {
            XCTAssertEqual(
                names(summary([mac(unknown), mac("arm64")])), ["My Mac", "My Mac"]
            )
            XCTAssertEqual(
                names(summary([mac(unknown), mac("arm64"), mac("x86_64")])),
                ["My Mac", "My Mac (arm64)", "My Mac (x86_64)"]
            )
        }
    }

    /// Xcode lists each device in full, but a `Device` node in the tests tells
    /// the two apart by nothing.
    func testTheModernReaderReadsTheArchitecture() throws {
        let tests = try JSONDecoder().decode(TestResultsTests.self, from: Data("""
        {"devices": [
          {"architecture": "arm64", "deviceId": "M", "deviceName": "My Mac", "osVersion": "27.3"},
          {"architecture": "x86_64", "deviceId": "M", "deviceName": "My Mac", "osVersion": "27.3"}
        ], "testNodes": []}
        """.utf8))
        let reader = ModernResultReader(
            client: XCResultToolClient(bundleURL: URL(fileURLWithPath: "/none.xcresult")),
            payloadStore: nil, faultCollector: FaultCollector()
        )

        let runs = reader.runs(on: tests.devices ?? [], from: tests) { _ in nil }

        XCTAssertEqual(runs.map(\.destination.architecture), ["arm64", "x86_64"])
    }

    /// For a build merged with a test run, the modern reader has a run without
    /// tests and the legacy reader has none, so it must not change the names.
    func testARunWithoutTestsIsNoOtherDevice() {
        let suite = SyntheticResult.parsedRun.testables
        // Nothing left of the target, or a target in which nothing ran.
        for empty in [[], [ParsedTestable(targetName: "SyntheticTests", nodes: [])]] {
            let build = mac("x86_64", testables: empty)
            XCTAssertEqual(names(summary([mac("arm64"), build])), ["My Mac", "My Mac"])
            XCTAssertEqual(
                names(summary([mac("arm64", testables: empty), build])), ["My Mac", "My Mac"]
            )
            XCTAssertEqual(
                names(summary([mac("arm64"), build, mac("x86_64", testables: suite)])),
                ["My Mac (arm64)", "My Mac (x86_64)", "My Mac (x86_64)"]
            )
        }
    }

    /// The legacy reader has only an empty group of a run that crashed, or whose
    /// tests could not be read. The report shows that as a test.
    func testARunWithOnlyAnEmptyGroupIsAnotherDevice() {
        let crashed = ParsedTestable(targetName: "SyntheticTests", groups: [ParsedGroup(
            name: "System Failures", identifier: "System Failures", duration: 0, children: []
        )])

        XCTAssertEqual(
            names(summary([mac("arm64"), mac("x86_64", testables: [crashed])])),
            ["My Mac (arm64)", "My Mac (x86_64)"]
        )
    }

    /// From the bundles on, as the command-line tool makes a report. In the
    /// second one, the database that the modern reader's documents come from
    /// says that the tests ran as x86_64.
    func testArchitecturesInBundlesAreCompared() throws {
        let arm64 = try scratchFixture("SanityResults")
        let intel = try scratchFixture("SanityResults")
        for (bundle, architecture) in [(arm64, "arm64"), (intel, "x86_64")] {
            // Builds the database if the fixture has none yet.
            _ = try XCResultToolClient(bundleURL: bundle).run(["get", "test-results", "summary"])
            try setArchitecture(architecture, in: bundle)
        }
        func summary(_ bundles: [URL]) -> Summary {
            Summary(
                resultPaths: bundles.map(\.path),
                renderingMode: .inline,
                downsizeImagesEnabled: false,
                downsizeScaleFactor: 0.5,
                backend: .modern
            )
        }
        let plain = try XCTUnwrap(names(summary([arm64])).first)
        XCTAssertEqual(names(summary([intel])), [plain])

        let both = summary([arm64, intel])

        XCTAssertEqual(names(both), ["\(plain) (arm64)", "\(plain) (x86_64)"])
        XCTAssertEqual(try jsonNames(both), ["\(plain) (arm64)", "\(plain) (x86_64)"])
    }

    func testReadersAgreeOnTheArchitecture() throws {
        try requireLegacyCommands()
        let url = try sanityResults()
        let modern = try XCTUnwrap(ModernResultReader(
            client: XCResultToolClient(bundleURL: url),
            payloadStore: nil, faultCollector: FaultCollector()
        ).read())

        let architectures = try legacyArchitectures(XCResultToolClient(bundleURL: url))
        XCTAssertEqual(architectures, modern.runs.map(\.destination.architecture))
        XCTAssertFalse(architectures.contains { $0?.isEmpty ?? true }, "\(architectures)")
    }

    /// The device's own architecture is another field, and is `arm64e` on a
    /// recent Mac also for the tests that ran as x86_64.
    func testTheLegacyReaderReadsWhatTheTestsRanAs() throws {
        try requireLegacyCommands()
        let tool = try RosettaTool(client: XCResultToolClient(bundleURL: sanityResults()))

        XCTAssertEqual(try legacyArchitectures(tool), ["x86_64"])
    }

    // MARK: Private

    /// The real tool, but its record says that a Mac ran the tests under Rosetta.
    private struct RosettaTool: XCResultToolInvoking {
        let client: XCResultToolClient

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
            return try JSONSerialization.data(
                withJSONObject: edited(JSONSerialization.jsonObject(with: answer))
            )
        }

        private func edited(_ value: Any) -> Any {
            if let array = value as? [Any] {
                return array.map(edited)
            }
            guard var object = (value as? [String: Any])?.mapValues(edited) else {
                return value
            }
            for (key, architecture) in [
                "targetArchitecture": "x86_64", "nativeArchitecture": "arm64e",
            ] where object[key] != nil {
                object[key] = ["_type": ["_name": "String"], "_value": architecture]
            }
            return object
        }
    }

    private func requireLegacyCommands() throws {
        guard case .use(.legacy) = ResultBackend.legacy.resolve() else {
            throw XCTSkip("Toolchain has no legacy commands.")
        }
    }

    private func sanityResults() throws -> URL {
        try XCTUnwrap(
            Bundle.testBundle.url(forResource: "SanityResults", withExtension: "xcresult")
        )
    }

    private func legacyArchitectures(_ tool: XCResultToolInvoking) throws -> [String?] {
        let file = try ResultFile(
            url: sanityResults(), faultCollector: FaultCollector(), toolClient: tool
        )
        return try XCTUnwrap(LegacyResultReader(file: file).read())
            .runs.map(\.destination.architecture)
    }

    private func setArchitecture(_ architecture: String, in bundle: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [
            bundle.appendingPathComponent("database.sqlite3").path,
            "UPDATE RunDestinations SET architecture = '\(architecture)'",
        ]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "Xcode has changed the database")
    }

    private func mac(
        _ architecture: String?, name: String = "My Mac", osVersion: String = "27.3",
        testables: [ParsedTestable] = SyntheticResult.parsedRun.testables
    ) -> ParsedRun {
        ParsedRun(
            destination: ParsedDestination(
                displayName: name,
                deviceIdentifier: "M",
                modelName: "MacBook Pro",
                operatingSystemVersion: osVersion,
                architecture: architecture
            ),
            logReference: SyntheticResult.logReference,
            testables: testables
        )
    }

    private func summary(_ runs: [ParsedRun]) -> Summary {
        Summary(
            parsedRuns: runs,
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        )
    }

    private func names(_ summary: Summary) -> [String] {
        summary.runs.map(\.runDestination.name)
    }

    private func jsonNames(_ summary: Summary) throws -> [String?] {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(summary.generatedJsonReport().utf8)
        ) as? [String: Any])
        return try XCTUnwrap(json["runs"] as? [[String: Any]]).map {
            ($0["destination"] as? [String: Any])?["displayName"] as? String
        }
    }
}
