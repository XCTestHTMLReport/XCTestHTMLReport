//
//  ModernPayloadStoreTests.swift
//

import XCTest
@testable import XCTestHTMLReportCore

final class ModernPayloadStoreTests: XCTestCase {
    private func store(
        for resource: String,
        collector: FaultCollector = FaultCollector()
    ) throws -> (ModernPayloadStore, URL) {
        let source = try XCTUnwrap(
            Bundle.testBundle.url(forResource: resource, withExtension: "xcresult")
        )
        // Copy: the store writes exported payloads into the bundle directory.
        let copy = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent(source.lastPathComponent)
        try FileManager.default.createDirectory(
            at: copy.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try copyFixture(at: source, to: copy)
        return (
            ModernPayloadStore(
                client: XCResultToolClient(bundleURL: copy),
                bundleURL: copy,
                faultCollector: collector
            ),
            copy
        )
    }

    private func firstAttachmentUUID(in bundle: URL) throws -> String {
        let document = try XCResultToolClient(bundleURL: bundle).json(
            [
                "get", "test-results", "activities",
                "--test-id", "FirstSuite/testAttachHtmlData()",
            ],
            as: TestActivities.self
        )
        return try XCTUnwrap(
            document.testRuns?.first?.activities?
                .compactMap { $0.attachments?.first?.uuid }.first
        )
    }

    func testResolvesExportedFileNameByUUID() throws {
        let (store, bundle) = try store(for: "TestResults")
        let uuid = try firstAttachmentUUID(in: bundle)
        let name = try XCTUnwrap(store.exportedFileName(uuid: uuid))
        XCTAssertTrue(name.hasPrefix(uuid), "Exported file is named after the uuid")
        XCTAssertTrue(name.hasSuffix(".html"))
    }

    func testExportPayloadWritesNonEmptyFileIntoBundle() throws {
        let (store, bundle) = try store(for: "TestResults")
        let uuid = try firstAttachmentUUID(in: bundle)
        let relative = try XCTUnwrap(
            store.exportPayload(reference: uuid, fileName: "attached.html")
        )
        let written = bundle.appendingPathComponent(relative.lastPathComponent)
        let data = try Data(contentsOf: written)
        XCTAssertFalse(data.isEmpty)
        XCTAssertTrue(
            try XCTUnwrap(String(bytes: data, encoding: .utf8))
                .contains("Sample attachment body")
        )
    }

    func testExportPayloadDataReturnsTheBytes() throws {
        let (store, bundle) = try store(for: "TestResults")
        let uuid = try firstAttachmentUUID(in: bundle)
        let data = try XCTUnwrap(store.exportPayloadData(reference: uuid))
        XCTAssertTrue(
            try XCTUnwrap(String(bytes: data, encoding: .utf8))
                .contains("Sample attachment body")
        )
    }

    func testUnknownReferenceReturnsNil() throws {
        let (store, _) = try store(for: "SanityResults")
        XCTAssertNil(store.exportPayload(reference: "not-a-uuid", fileName: nil))
    }

    /// Destinations are content-addressed, so exporting the same payload to
    /// the same name twice — sequentially or from concurrent attachment
    /// builds — must be one file, no rewrite, and above all no fault. The
    /// predecessor removed-then-copied, which raced concurrent exports of
    /// payloads sharing a destination and intermittently recorded a spurious
    /// `.payloadExportFailed` (#449).
    func testExportPayloadIsIdempotentForTheSameDestination() throws {
        let collector = FaultCollector()
        let (store, bundle) = try store(for: "TestResults", collector: collector)
        let uuid = try firstAttachmentUUID(in: bundle)

        let first = try XCTUnwrap(
            store.exportPayload(reference: uuid, fileName: "0~abc=.html")
        )
        let written = bundle.appendingPathComponent(first.lastPathComponent)
        let bytes = try Data(contentsOf: written)

        let second = try XCTUnwrap(
            store.exportPayload(reference: uuid, fileName: "0~abc=.html")
        )
        XCTAssertEqual(first, second)
        XCTAssertEqual(
            try Data(contentsOf: written), bytes,
            "The second export must not rewrite the destination"
        )
        XCTAssertTrue(
            collector.faults.isEmpty,
            "Re-exporting an already-exported payload is success, not degradation"
        )
    }

    /// Serves nothing: every subcommand fails. The store degrades through
    /// `FaultCollector` rather than aborting, and this is the only way to
    /// prove the degradation is recorded — a real bundle cannot be made to
    /// fail on demand. The protocol seam exists for exactly this test.
    ///
    /// It keeps the output directory it was handed, and whether that existed at
    /// the time, so a test can follow that one directory instead of listing a
    /// temporary directory other processes are using too.
    private final class FailingClient: XCResultToolInvoking {
        private(set) var outputDirectory: String?
        private(set) var outputDirectoryExisted = false

        var bundleDescription: String {
            "Failing.xcresult"
        }

        func run(_ arguments: [String]) throws -> Data {
            if let flag = arguments.firstIndex(of: "--output-path"),
               arguments.indices.contains(flag + 1)
            {
                let path = arguments[flag + 1]
                outputDirectory = path
                outputDirectoryExisted = FileManager.default.fileExists(atPath: path)
            }
            throw XCResultToolError.executionFailed(
                arguments: arguments, status: 1, stderr: "injected failure"
            )
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: run(arguments))
        }
    }

    func testFailedExportRecordsAFaultAndLeaksNoTempDirectory() throws {
        let collector = FaultCollector()
        let client = FailingClient()
        let store = ModernPayloadStore(
            client: client,
            bundleURL: URL(fileURLWithPath: NSTemporaryDirectory()),
            faultCollector: collector
        )
        XCTAssertNil(store.exportPayload(reference: "any-uuid", fileName: nil))
        XCTAssertTrue(
            collector.faults.contains { $0.kind == .payloadExportFailed },
            "A failed one-shot export must reach the degradation path"
        )
        let directory = try XCTUnwrap(client.outputDirectory, "No export was attempted")
        XCTAssertTrue(
            client.outputDirectoryExisted,
            "The store made no directory for the export, so there was none to leak"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: directory),
            "The failed export left its temp directory behind"
        )
    }

    func testActionLogExportsNextToTheBundle() throws {
        let (store, bundle) = try store(for: "SanityResults")
        // "action" is the fixed log reference the modern reader emits; the
        // store forwards it to `xcresulttool get log --type action`.
        let relative = try XCTUnwrap(store.exportLogs(reference: "action", fileName: "action.log"))
        let written = bundle.appendingPathComponent(relative.lastPathComponent)
        let text = try String(contentsOf: written, encoding: .utf8)
        XCTAssertFalse(text.isEmpty)
    }
}
