//
//  CoverageTests.swift
//
//  Code coverage in the summary (#313): one number per target, and a report
//  without coverage stays as it was. `TemplateSnapshotTests` holds the second
//  part, because its goldens have neither the card nor its styles.
//

import SwiftSoup
import XCTest
@testable import XCTestHTMLReportCore

final class CoverageTests: XCTestCase {
    // MARK: The card

    func testEachTargetHasItsNumberAndTestTargetsComeLast() throws {
        let card = try XCTUnwrap(card(of: [SyntheticResult.coverage]))

        XCTAssertEqual(try card.select(".coverage-targets li").array().map { try $0.text() }, [
            "\(SyntheticResult.hostileTargetName) 33.3% 1 of 3 lines",
            "\(SyntheticResult.longTargetName) 99.9% 12345 of 12346 lines",
            "Package – no lines to run",
            "Shop.app 63.2% 1234 of 1953 lines",
            "AppTests.xctest (test target) 90.0% 90 of 100 lines",
        ])
        XCTAssertEqual(try card.select("summary").text(), "Code Coverage 5 targets")
        XCTAssertEqual(try card.select("h3").size(), 0, "One bundle needs no name")
    }

    func testANameIsTextAndNotMarkup() throws {
        let html = render([
            BundleCoverage(title: "<b>Bundle</b>", targets: SyntheticResult.coverage.targets),
        ])
        let card = try XCTUnwrap(SwiftSoup.parse(html).select(".coverage-card").first())

        XCTAssertEqual(try card.select("img, b").size(), 0)
        XCTAssertEqual(try card.select("h3").text(), "<b>Bundle</b>")
    }

    func testWithoutCoverageThereIsNoTraceOfIt() {
        XCTAssertFalse(render([]).contains("coverage-"))
        XCTAssertFalse(render([]).contains("[[COVERAGE"))
    }

    func testRoundingKeepsNoneAndAllForNoneAndAll() {
        for (covered, executable, expected) in [
            (0, 5000, "0.0%"), (1, 5000, "0.1%"), (4999, 5000, "99.9%"), (5000, 5000, "100.0%"),
            (2, 3, "66.7%"), (0, 0, nil),
        ] {
            XCTAssertEqual(
                SyntheticResult.target("T", covered, of: executable).percentage, expected
            )
        }
    }

    func testEveryBundleKeepsItsOwnNumbers() throws {
        let bundles = ["iPhone", "iPad"].enumerated().map { index, title in
            BundleCoverage(title: title, targets: [
                SyntheticResult.target("App.app", index + 1, of: 4),
            ])
        }
        let card = try XCTUnwrap(card(of: bundles))

        XCTAssertEqual(try card.select("h3").array().map { try $0.text() }, ["iPhone", "iPad"])
        XCTAssertEqual(
            try card.select(".coverage-percentage").array().map { try $0.text() },
            ["25.0%", "50.0%"]
        )
    }

    func testNumbersInNamesSortAsNumbers() {
        let names = ["Kit10", "Kit2Tests", "Kit2", "Kit1"]
        let sorted = BundleCoverage(title: "", targets: names.map {
            SyntheticResult.target($0, 1, of: 2, isTest: $0.hasSuffix("Tests"))
        })
        XCTAssertEqual(sorted.targets.map(\.name), ["Kit1", "Kit2", "Kit10", "Kit2Tests"])
    }

    func testTitlesTellBundlesApart() {
        for (paths, expected) in [
            (["a/One.xcresult"], [""]),
            (["a/One.xcresult", "a/Two.xcresult"], ["One", "Two"]),
            (["a/One.xcresult", "a/../a/One.xcresult"], ["", nil]),
            (
                ["a/One.xcresult", "b/Two.xcresult", "b/One.xcresult"],
                ["One (bundle 1)", "Two", "One (bundle 3)"]
            ),
        ] {
            XCTAssertEqual(BundleCoverage.titles(for: paths), expected)
        }
    }

    // MARK: Bundles

    /// The fixture is one UI test, so what its targets reached is not pinned. That
    /// both readers show what `xccov` says is.
    func testBothReadersShowTheCoverageOfARealBundle() throws {
        let expected = ["SampleApp.app", "SampleAppUITests.xctest", "SampleAppUnitTests.xctest"]
        for backend in try backends() {
            let summary = try summary(["SanityResults"], backend)
            let targets = try XCTUnwrap(summary.coverage.first).targets

            XCTAssertEqual(targets.map(\.name), expected, backend.rawValue)
            XCTAssertEqual(targets.map(\.isTestTarget), [false, true, true], backend.rawValue)
            XCTAssertTrue(targets.allSatisfy { $0.executableLines > 0 }, backend.rawValue)
            XCTAssertGreaterThan(targets[1].coveredLines, 0, "\(backend.rawValue): the test ran")
            XCTAssertEqual(summary.faults, [], backend.rawValue)
            XCTAssertTrue(summary.generatedHtmlReport().contains("coverage-card"), backend.rawValue)
        }
    }

    func testABundleWithoutCoverageHasNoneAndNoFault() throws {
        for backend in try backends() {
            let summary = try summary(["RetryResults"], backend)

            XCTAssertEqual(summary.coverage, [], backend.rawValue)
            XCTAssertEqual(summary.faults, [], backend.rawValue)
        }
    }

    /// `xccov` adds up the runs of a merged bundle by itself, and does not mind one
    /// without coverage.
    func testAMergedBundleShowsTheCoverageItHas() throws {
        let merged = try mergedFixture(["SanityResults", "RetryResults"])
        addTeardownBlock {
            try? FileManager.default.removeItem(at: merged.deletingLastPathComponent())
        }
        for backend in try backends() {
            let alone = try summary(["SanityResults"], backend)
            XCTAssertEqual(
                summary(paths: [merged.path], backend).coverage, alone.coverage, backend.rawValue
            )
        }
    }

    func testOfSeveralBundlesTheOneWithCoverageIsNamed() throws {
        let summary = try summary(["RetryResults", "SanityResults"], .modern)

        XCTAssertEqual(summary.coverage.map(\.title), ["SanityResults"])
        XCTAssertEqual(summary.faults, [])
    }

    // MARK: When xccov fails

    /// The report is there and says what is missing, whatever `xccov` does. One
    /// that hangs also ignores being asked to stop.
    func testTheReportIsWrittenWhenXccovFailsOrHangs() throws {
        for (script, reason) in [
            ("echo 'Error: no such thing' >&2; exit 1", "exited 1: Error: no such thing"),
            ("echo 'not JSON'", "not a list of targets"),
            ("trap '' TERM; while :; do /bin/sleep 0.1; done", "did not finish"),
        ] {
            let reader = try CoverageReader(tool: standIn(script), timeout: 1)
            for backend in try backends() {
                let summary = try summary(["SanityResults"], backend, reader)

                XCTAssertEqual(summary.faults.map(\.kind), [.missingCoverage], script)
                let detail = try XCTUnwrap(summary.faults.first).detail
                XCTAssertTrue(detail.hasPrefix("SanityResults.xcresult: xccov"), detail)
                XCTAssertTrue(detail.contains(reason), detail)
                let html = summary.generatedHtmlReport()
                XCTAssertTrue(html.contains("testOne()"), script)
                XCTAssertFalse(html.contains("coverage-"), script)
            }
        }
    }

    /// Most bundles have no coverage, so `xccov` must not cost them anything, nor
    /// be able to degrade their report.
    func testXccovIsNotAskedAboutABundleWithoutCoverage() throws {
        guard XCResultToolClient.legacyCapability == .available else {
            throw XCTSkip("Only the legacy commands say whether a bundle has coverage")
        }
        let reader = try CoverageReader(tool: standIn("exit 1"))
        for backend in try backends() {
            XCTAssertEqual(try summary(["RetryResults"], backend, reader).faults, [])
        }
    }

    /// Without those commands `xccov` has to say so, as it does here for real.
    func testWithoutTheLegacyCommandsXccovSaysThatThereIsNone() throws {
        for (resource, hasCoverage) in [("SanityResults", true), ("RetryResults", false)] {
            let bundle = try fixture(resource)
            switch CoverageReader().read(NoLegacyCommands(), bundle: bundle) {
            case .targets: XCTAssertTrue(hasCoverage, resource)
            case .absent: XCTAssertFalse(hasCoverage, resource)
            case let .failed(reason): XCTFail("\(resource): \(reason)")
            }
        }
    }

    /// The bundle is a fault already, and a second one would say nothing new.
    func testAnUnreadableBundleIsOneFault() throws {
        let bundle = try makeDirectory().appendingPathComponent("Broken.xcresult")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)

        for backend in try backends() {
            XCTAssertEqual(
                summary(paths: [bundle.path], backend).faults.map(\.kind),
                [.missingInvocationRecord], backend.rawValue
            )
        }
    }

    // MARK: Private

    private struct NoLegacyCommands: XCResultToolInvoking {
        let bundleDescription = ""

        func run(_: [String]) throws -> Data {
            throw CocoaError(.featureUnsupported)
        }

        func json<T: Decodable>(_: [String], as _: T.Type) throws -> T {
            throw CocoaError(.featureUnsupported)
        }
    }

    private func backends() throws -> [ResultBackend] {
        XCResultToolClient.legacyCapability == .available ? [.legacy, .modern] : [.modern]
    }

    private func fixture(_ resource: String) throws -> URL {
        try XCTUnwrap(Bundle.testBundle.url(forResource: resource, withExtension: "xcresult"))
    }

    private func summary(
        _ resources: [String], _ backend: ResultBackend, _ reader: CoverageReader = CoverageReader()
    ) throws -> Summary {
        try summary(paths: resources.map { try fixture($0).path }, backend, reader)
    }

    private func summary(
        paths: [String], _ backend: ResultBackend, _ reader: CoverageReader = CoverageReader()
    ) -> Summary {
        Summary(
            resultPaths: paths,
            renderingMode: .inline,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            faultCollector: FaultCollector(),
            backend: backend,
            coverageReader: reader
        )
    }

    private func render(_ coverage: [BundleCoverage]) -> String {
        Summary(
            parsedRuns: [SyntheticResult.parsedRun],
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            coverage: coverage,
            bundleNames: ["Synthetic"]
        ).generatedHtmlReport()
    }

    private func card(of coverage: [BundleCoverage]) throws -> Element? {
        try SwiftSoup.parse(render(coverage)).select("#run-summary .coverage-card").first()
    }

    private func makeDirectory() throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchr-coverage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func standIn(_ script: String) throws -> URL {
        let file = try makeDirectory().appendingPathComponent("xccov")
        try "#!/bin/sh\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: file.path
        )
        return file
    }
}
