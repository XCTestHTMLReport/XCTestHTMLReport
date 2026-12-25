//
//  ExportDirectoryCleanupTests.swift
//
//  #565: the modern reader exports a full copy of a bundle's attachments into
//  the temporary directory, and every run used to leave it there. All of this
//  goes through the built tool, because cleaning up in `deinit` looks right in
//  process and never happens when the tool exits.
//

import SwiftSoup
import XCTest

final class ExportDirectoryCleanupTests: XCTestCase {
    /// Two bundles, because each has an export of its own.
    func testCleanRunLeavesNoExportAndKeepsEveryLinkedAttachment() throws {
        for mode in ["linking", "inline"] {
            let scratch = try makeScratchDirectory()
            let bundles = try ["TestResults", "RetryResults"].map { try copy($0, into: scratch) }

            let run = try start(["--rendering-mode", mode] + bundles.map(\.path))
            run.waitUntilExit()

            XCTAssertEqual(run.terminationStatus, 0, mode)
            XCTAssertEqual(try exports(of: run), [], mode)
            if mode == "linking" {
                try assertEveryLinkedAttachmentIsThere(in: scratch, bundles: bundles)
            }
        }
    }

    func testDegradedRunLeavesNoExport() throws {
        let scratch = try makeScratchDirectory()
        let bundle = try copy("TestResults", into: scratch)
        let unreadable = scratch.appendingPathComponent("Unreadable.xcresult")
        try FileManager.default.createDirectory(at: unreadable, withIntermediateDirectories: true)

        let run = try start([bundle.path, unreadable.path])
        run.waitUntilExit()

        XCTAssertEqual(run.terminationStatus, 3, "An unreadable bundle is a fault")
        XCTAssertEqual(try exports(of: run), [])
    }

    func testRunThatCannotWriteItsReportLeavesNoExport() throws {
        let scratch = try makeScratchDirectory()
        let bundle = try copy("TestResults", into: scratch)
        try FileManager.default.createDirectory(
            at: scratch.appendingPathComponent("index.html"), withIntermediateDirectories: true
        )

        let run = try start([bundle.path])
        run.waitUntilExit()

        XCTAssertEqual(run.terminationStatus, 1, "A directory is in the report's place")
        XCTAssertEqual(try exports(of: run), [])
    }

    func testInterruptedRunLeavesNoExportAndStillDiesOfTheSignal() throws {
        let scratch = try makeScratchDirectory()
        let bundle = try copy("TestResults", into: scratch)

        for number in [SIGINT, SIGTERM, SIGHUP] {
            // A signal this process was started ignoring would be ignored by
            // the tool as well, which is right and not what is tested here.
            let previous = signal(number, SIG_DFL)
            defer { signal(number, previous) }

            // The same bundle many times over, so there is plenty of run left
            // to interrupt once the first export shows up.
            let run = try start(Array(repeating: bundle.path, count: 20))
            var sawExport = false
            while run.isRunning, !sawExport {
                sawExport = try !exports(of: run).isEmpty
            }
            kill(run.processIdentifier, number)
            run.waitUntilExit()

            XCTAssertTrue(sawExport, "Signal \(number): there was no export to interrupt")
            XCTAssertEqual(run.terminationReason, .uncaughtSignal, "Signal \(number)")
            XCTAssertEqual(run.terminationStatus, number)
            XCTAssertEqual(try exports(of: run), [], "Signal \(number)")
        }
    }

    // MARK: Private

    private func start(_ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = productsDirectory.appendingPathComponent("xchtmlreport")
        process.arguments = ["--result-reader", "modern"] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    /// The exports `run` has in the temporary directory, by process id, so
    /// another run on this machine cannot show up here.
    private func exports(of run: Process) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory())
            .filter { $0.hasPrefix("xchtmlreport-attachments-\(run.processIdentifier)-") }
    }

    private func assertEveryLinkedAttachmentIsThere(in directory: URL, bundles: [URL]) throws {
        let page = directory.appendingPathComponent("index.html")
        let links = try SwiftSoup.parse(String(contentsOf: page, encoding: .utf8))
            .select("[src]").map { try $0.attr("src") }
        for bundle in bundles {
            let own = links.filter { $0.hasPrefix(bundle.lastPathComponent + "/") }
            XCTAssertFalse(own.isEmpty, "\(bundle.lastPathComponent) has linked attachments")
            for link in own {
                let file = directory.appendingPathComponent(link)
                XCTAssertFalse(try Data(contentsOf: file).isEmpty, link)
            }
        }
    }

    private func makeScratchDirectory() throws -> URL {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchr-exports-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: scratch) }
        return scratch
    }

    /// Only what Xcode wrote: other tests render the shared fixture in place,
    /// and what they leave there can vanish halfway through a copy.
    private func copy(_ resource: String, into directory: URL) throws -> URL {
        let source = try XCTUnwrap(
            Bundle.testBundle.url(forResource: resource, withExtension: "xcresult")
        )
        let bundle = directory.appendingPathComponent(source.lastPathComponent)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        for name in ["Info.plist", "Data", "database.sqlite3"] {
            let item = source.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: item.path) {
                try FileManager.default.copyItem(at: item, to: bundle.appendingPathComponent(name))
            }
        }
        return bundle
    }
}
