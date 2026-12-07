//
//  RunSummaryDurationTests.swift
//
//  The header's Duration (#541) read from real bundles, in an extension
//  because `RunSummaryTests` is at the length the linter allows. Everything
//  else about the header is pinned there, on synthetic data.
//

import XCTest
@testable import XCTestHTMLReportCore

extension RunSummaryTests {
    /// A bundle that cannot be read at all drops Duration too: its time is
    /// unknown, and a Duration over the bundles that did read would
    /// understate the run. The fault it records is a separate matter.
    func testAnUnreadableBundleDropsDuration() throws {
        let url = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "SanityResults", withExtension: "xcresult")
        )
        func summary(_ paths: [String]) -> Summary {
            Summary(
                resultPaths: paths,
                renderingMode: .linking,
                downsizeImagesEnabled: false,
                downsizeScaleFactor: 0.5
            )
        }
        XCTAssertNotNil(summary([url.path]).actionSpans, "the fixture must have spans")
        let missing = url.deletingLastPathComponent()
            .appendingPathComponent("NoSuchBundle.xcresult").path
        XCTAssertNil(summary([url.path, missing]).actionSpans)
        XCTAssertNil(summary([missing, url.path]).actionSpans)
    }
}
