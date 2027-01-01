//
//  DeviceCountTests.swift
//
//  The number of devices in the summary header (#354). It was the number of
//  runs, so three runs on one Mac were "3 devices".
//

import SwiftSoup
import XCTest
@testable import XCTestHTMLReportCore

final class DeviceCountTests: XCTestCase {
    // MARK: Internal

    func testRunsOnOneDeviceAreOneDevice() throws {
        XCTAssertEqual(try header(["A"]), "1 device")
        XCTAssertEqual(try header(["A", "A", "A"]), "1 device · 3 runs")
    }

    /// Two simulators can have the same name, model and OS version.
    func testDevicesOfTheSameNameAreCountedByTheirIdentifier() throws {
        XCTAssertEqual(try header(["A", "B"]), "2 devices")
        XCTAssertEqual(try header(["A", "B", "A"]), "2 devices · 3 runs")
    }

    /// GitHub gives every Intel macOS runner the same identifier.
    func testMacsSharingAnIdentifierAreToldApartByTheirOSVersion() throws {
        let runs = ["14.7.6", "15.6", "15.6"].map { run(on: "M", osVersion: $0) }

        XCTAssertEqual(try deviceCount(in: summary(Array(runs.prefix(2)))), "2 devices")
        XCTAssertEqual(try deviceCount(in: summary(runs)), "2 devices · 3 runs")
    }

    /// One Mac tested as arm64 and as x86_64 has two names in the report, and
    /// is still one Mac.
    func testArchitecturesOfOneDeviceAreOneDevice() throws {
        let summary = summary([run(on: "M", "arm64"), run(on: "M", "x86_64")])

        XCTAssertEqual(
            summary.runs.map(\.runDestination.name), ["Phone (arm64)", "Phone (x86_64)"]
        )
        XCTAssertEqual(try deviceCount(in: summary), "1 device · 2 runs")
    }

    func testMacOSAndMacCatalystOnOneMacAreOneDevice() throws {
        let summary = summary([
            run(on: "M", macPlatform: .macOS), run(on: "M", macPlatform: .macCatalyst),
        ])

        XCTAssertEqual(summary.runs.map(\.runDestination.name), ["Phone", "Phone (Mac Catalyst)"])
        XCTAssertEqual(try deviceCount(in: summary), "1 device · 2 runs")
    }

    /// A bundle can lack the identifier. Nothing tells then whether two runs
    /// had the same device, so each counts as one, like before #354.
    func testARunWithoutAnIdentifierIsADeviceOfItsOwn() throws {
        XCTAssertEqual(try header(["", ""]), "2 devices")
        XCTAssertEqual(try header(["A", "", "A"]), "2 devices · 3 runs")
    }

    /// Only the number changed: every run can still be chosen.
    func testTheDeviceListStillHasEveryRun() throws {
        let document = try SwiftSoup.parse(
            summary(["A", "A", "A"].map { run(on: $0) }).generatedHtmlReport()
        )

        XCTAssertEqual(
            try document.select(".device-option .device-row-run").array().map { try $0.text() },
            ["Run 1", "Run 2", "Run 3"]
        )
    }

    // MARK: Private

    private func run(
        on identifier: String, _ architecture: String? = nil,
        osVersion: String = "1.0", macPlatform: MacPlatform? = nil
    ) -> ParsedRun {
        ParsedRun(
            destination: ParsedDestination(
                displayName: "Phone",
                deviceIdentifier: identifier,
                modelName: "Phone",
                operatingSystemVersion: osVersion,
                architecture: architecture,
                macPlatform: macPlatform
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

    private func header(_ identifiers: [String]) throws -> String {
        try deviceCount(in: summary(identifiers.map { run(on: $0) }))
    }
}

extension DifferentialTests {
    /// The fixtures are made one after another on one simulator.
    func testBundlesOfOneDeviceAreOneDeviceOnBothReaders() throws {
        try requireBothBackends()
        let paths = try ["SanityResults", "RetryResults"].map { resource in
            try XCTUnwrap(
                Bundle.testBundle.url(forResource: resource, withExtension: "xcresult")
            ).path
        }
        var devices: [[[String]]] = []
        for backend in [ResultBackend.legacy, .modern] {
            let summary = summary(of: paths, backend)
            XCTAssertEqual(try deviceCount(in: summary), "1 device · 2 runs", "\(backend)")
            devices.append(summary.runs.map(\.runDestination.targetDevice).map {
                [$0.identifier, $0.osVersion]
            })
        }
        XCTAssertEqual(devices[0], devices[1])
        XCTAssertFalse(devices[0].joined().contains(""))
    }

    /// Of a merged bundle the modern reader makes one run for each device, the
    /// legacy reader one for each run. The number of devices is the same.
    func testAMergedBundleOfOneDeviceIsOneDeviceOnBothReaders() throws {
        try requireBothBackends()
        let merged = try mergedFixture(["SanityResults", "RetryResults"])
        defer { try? FileManager.default.removeItem(at: merged.deletingLastPathComponent()) }

        XCTAssertEqual(
            try deviceCount(in: summary(of: [merged.path], .legacy)), "1 device · 2 runs"
        )
        XCTAssertEqual(try deviceCount(in: summary(of: [merged.path], .modern)), "1 device")
    }
}

/// What the header says after the times.
private func deviceCount(in summary: Summary) throws -> String {
    let meta = try SwiftSoup.parse(summary.generatedHtmlReport())
        .select("#run-summary-heading .summary-meta").text()
    return try String(meta[XCTUnwrap(meta.range(
        of: #"\d+ devices?\b.*"#,
        options: .regularExpression
    ))])
}
