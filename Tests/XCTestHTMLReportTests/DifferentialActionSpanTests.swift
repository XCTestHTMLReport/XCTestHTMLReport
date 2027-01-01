//
//  DifferentialActionSpanTests.swift
//
//  The multi-action case for the header's Duration (#541), in an extension
//  for the reason `DifferentialSummaryHeaderTests` gives.
//
//  Every generated fixture is one test action, and that is how the first
//  version of Duration got through: modern read `get test-results summary`,
//  whose span is the *first* action's, and on a one-action bundle that is
//  the whole bundle. On a bundle of two actions it halved the figure.
//
//  The bundle here is made, not generated: `xcresulttool merge` of two
//  fixtures the suite already has, so it costs about a second and no test
//  run, and needs nothing new in the fixture cache. It is two actions one
//  after another on one simulator, which is also the case where the two
//  readers cut runs differently — legacy makes two runs, modern one — so
//  only the bundle-level spans can agree.
//

import XCTest
@testable import XCTestHTMLReportCore

extension DifferentialTests {
    func testActionSpansAgreeOnAMergedBundle() throws {
        try requireBothBackends()
        let merged = try mergedFixture(["SanityResults", "RetryResults"])
        defer { try? FileManager.default.removeItem(at: merged.deletingLastPathComponent()) }

        let legacy = mergedSummary(merged, .legacy)
        let modern = mergedSummary(merged, .modern)
        assertActionSpansAgree(
            fixture: "SanityResults+RetryResults", legacy: legacy, modern: modern,
            expectedActions: 2
        )

        // The two runs were generated one after the other, so their spans are
        // disjoint and the Duration is their sum — the figure the first
        // version of this header halved.
        let spans = try XCTUnwrap(modern.actionSpans)
        XCTAssertEqual(
            try XCTUnwrap(RunSummary.wallClock(of: spans)),
            spans.reduce(0) { $0 + $1.duration }, accuracy: 0.001,
            "two actions one after another must add up"
        )
    }

    /// Not cached with the other summaries: the bundle is this test's own,
    /// and is deleted when it ends.
    private func mergedSummary(_ url: URL, _ backend: ResultBackend) -> Summary {
        Summary(
            resultPaths: [url.path],
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            backend: backend
        )
    }
}

extension XCTestCase {
    /// Several fixtures as one bundle, in a directory of its own for the caller to delete.
    func mergedFixture(_ resources: [String]) throws -> URL {
        let inputs = try resources.map { resource in
            try XCTUnwrap(
                Bundle.testBundle.url(forResource: resource, withExtension: "xcresult")
            )
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("XCHTMLReportMerged-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let output = directory.appendingPathComponent("Merged.xcresult")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["xcresulttool", "merge"] + inputs.map(\.path)
            + ["--output-path", output.path]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "xcresulttool merge failed")
        return output
    }
}
