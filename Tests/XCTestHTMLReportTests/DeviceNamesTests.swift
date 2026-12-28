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

    /// The two readers must take the same one of the bundle's architectures: a
    /// device's own, which the legacy format has too, is `arm64e` on any recent
    /// Mac, also for the tests that ran as x86_64.
    func testReadersAgreeOnTheArchitecture() throws {
        guard case .use(.legacy) = ResultBackend.legacy.resolve() else {
            throw XCTSkip("Toolchain has no legacy commands.")
        }
        let url = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "SanityResults", withExtension: "xcresult")
        )
        let file = ResultFile(url: url, faultCollector: FaultCollector())
        let legacy = try XCTUnwrap(LegacyResultReader(file: file).read())
        let modern = try XCTUnwrap(ModernResultReader(
            client: XCResultToolClient(bundleURL: url),
            payloadStore: nil, faultCollector: FaultCollector()
        ).read())

        let architectures = legacy.runs.map(\.destination.architecture)
        XCTAssertEqual(architectures, modern.runs.map(\.destination.architecture))
        XCTAssertFalse(architectures.contains { $0?.isEmpty ?? true }, "\(architectures)")
    }

    // MARK: Private

    private func mac(
        _ architecture: String?, name: String = "My Mac", osVersion: String = "27.3"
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
            testables: SyntheticResult.parsedRun.testables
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
