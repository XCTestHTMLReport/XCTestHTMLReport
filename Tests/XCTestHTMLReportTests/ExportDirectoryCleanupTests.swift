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

            let run = try runTool(["--rendering-mode", mode] + bundles.map(\.path))

            XCTAssertEqual(run.status, 0, mode)
            XCTAssertEqual(run.exports.count, 2, "\(mode): one export for each bundle")
            XCTAssertEqual(run.exports.filter(exists), [], mode)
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

        let run = try runTool([bundle.path, unreadable.path])

        XCTAssertEqual(run.status, 3, "An unreadable bundle is a fault")
        XCTAssertEqual(run.exports.count, 1)
        XCTAssertEqual(run.exports.filter(exists), [])
    }

    func testRunThatCannotWriteItsReportLeavesNoExport() throws {
        let scratch = try makeScratchDirectory()
        let bundle = try copy("TestResults", into: scratch)
        try FileManager.default.createDirectory(
            at: scratch.appendingPathComponent("index.html"), withIntermediateDirectories: true
        )

        let run = try runTool([bundle.path])

        XCTAssertEqual(run.status, 1, "A directory is in the report's place")
        XCTAssertEqual(run.exports.count, 1)
        XCTAssertEqual(run.exports.filter(exists), [])
    }

    // MARK: Private

    /// Runs the tool and says where it had `xcresulttool` export attachments.
    ///
    /// A stand-in for `xcrun` notes each `--output-path` and passes the call on,
    /// so the test follows the directory itself, whatever its name, and cannot
    /// mistake another run's for it. The stand-in does not answer `--find`,
    /// which has the tool send every call through `xcrun`.
    private func runTool(_ arguments: [String]) throws -> (status: Int32, exports: [String]) {
        let developer = try makeScratchDirectory()
        let list = developer.appendingPathComponent("exports")
        let xcrun = developer.appendingPathComponent("usr/bin/xcrun")
        try FileManager.default.createDirectory(
            at: xcrun.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        var environment = ProcessInfo.processInfo.environment
        let restore = environment["DEVELOPER_DIR"]
            .map { "export DEVELOPER_DIR='\($0)'" } ?? "unset DEVELOPER_DIR"
        try """
        #!/bin/sh
        [ "$1" = --find ] && exit 1
        previous=
        for argument; do
            [ "$previous" = --output-path ] && echo "$argument" >> '\(list.path)'
            previous=$argument
        done
        \(restore)
        exec /usr/bin/xcrun "$@"
        """.write(to: xcrun, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: xcrun.path
        )
        environment["DEVELOPER_DIR"] = developer.path

        let process = Process()
        process.executableURL = productsDirectory.appendingPathComponent("xchtmlreport")
        process.arguments = ["--result-reader", "modern"] + arguments
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()

        let exports = try String(contentsOf: list, encoding: .utf8)
            .split(separator: "\n").map(String.init)
        addTeardownBlock {
            exports.forEach { try? FileManager.default.removeItem(atPath: $0) }
        }
        return (process.terminationStatus, exports)
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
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
