//
//  ExportDirectoryCleanupTests.swift
//
//  #565: the modern reader exports a full copy of a bundle's attachments into
//  the temporary directory, and every run used to leave it there. All of this
//  goes through the built tool, because cleaning up in `deinit` looks right in
//  process and never happens when the tool exits.
//
//  #723: nor may it leave the folders `xcresulttool` makes, or anything after a
//  signal ended it.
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

    /// The first read of a bundle has `xcresulttool` build its database in a
    /// folder it does not remove. In a bundle that cannot be written to it cannot
    /// even move the database out of there. So these are bundles without one.
    func testFirstReadOfABundleLeavesNothingWithEitherReader() throws {
        for reader in ["modern", "legacy"] {
            for isWritable in [true, false] {
                let scratch = try makeScratchDirectory()
                let bundle = try copy("TestResults", into: scratch)
                try? FileManager.default.removeItem(
                    at: bundle.appendingPathComponent("database.sqlite3")
                )
                if !isWritable {
                    try setPermissions(0o555, of: bundle)
                    addTeardownBlock { try? self.setPermissions(0o755, of: bundle) }
                }
                let temporary = try PrivateTemporaryDirectory(for: self)

                let run = try start(
                    ["-i", "--json", "-j", "-o", scratch.path, bundle.path],
                    reader: reader, in: temporary
                )
                run.process.waitUntilExit()

                let label = "\(reader), writable: \(isWritable)"
                XCTAssertTrue(exists(scratch.path + "/index.html"), label)
                XCTAssertEqual(try temporary.contents(), [], label)
                // The modern reader reads nothing from a bundle that
                // `xcresulttool` cannot write to, so it exports nothing either.
                guard isWritable else {
                    continue
                }
                // Otherwise the folder is empty because nothing ever used it.
                let exports = try run.exports()
                XCTAssertFalse(exports.isEmpty, label)
                XCTAssertEqual(exports.filter { !$0.hasPrefix(temporary.url.path) }, [], label)
            }
        }
    }

    /// The signal comes just before `xcresulttool` starts to export. It goes to
    /// the tool alone, so the export outlives it, and makes its folder again if
    /// that was deleted too early.
    func testInterruptedRunLeavesNothingOnceItsExportHasEnded() throws {
        for signal in [SIGINT, SIGTERM, SIGKILL] {
            let bundle = try copy("TestResults", into: makeScratchDirectory())
            let temporary = try PrivateTemporaryDirectory(for: self)
            let run = try start(
                [bundle.path], reader: "modern", in: temporary, holdingExportsFor: 2
            )
            XCTAssertTrue(waitUntil { self.exists(run.exportList.path) }, "It exports")

            kill(run.process.processIdentifier, signal)
            run.process.waitUntilExit()

            XCTAssertEqual(run.process.terminationReason, .uncaughtSignal)
            XCTAssertTrue(waitUntil { self.exists(run.exportList.path + ".done") }, "It ends")
            XCTAssertTrue(
                waitUntil { (try? temporary.contents()) == [] },
                "Signal \(signal) left \((try? temporary.contents()) ?? [])"
            )
        }
    }

    // MARK: Private

    /// Runs the tool with the modern reader and says where it had `xcresulttool`
    /// export attachments.
    private func runTool(_ arguments: [String]) throws -> (status: Int32, exports: [String]) {
        let run = try start(arguments, reader: "modern")
        run.process.waitUntilExit()
        let exports = try run.exports()
        addTeardownBlock {
            exports.forEach { try? FileManager.default.removeItem(atPath: $0) }
        }
        return (run.process.terminationStatus, exports)
    }

    /// A stand-in for `xcrun` notes each `--output-path` and passes the call on,
    /// so the test follows the directory itself, whatever its name, and cannot
    /// mistake another run's for it. The stand-in does not answer `--find`,
    /// which has the tool send every call through `xcrun`.
    ///
    /// With `holdingExportsFor` it waits that many seconds before an export, and
    /// notes when the export has ended.
    private func start(
        _ arguments: [String],
        reader: String,
        in temporary: PrivateTemporaryDirectory? = nil,
        holdingExportsFor delay: Int? = nil
    ) throws -> StartedRun {
        let developer = try makeScratchDirectory()
        let list = developer.appendingPathComponent("exports")
        let xcrun = developer.appendingPathComponent("usr/bin/xcrun")
        try FileManager.default.createDirectory(
            at: xcrun.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        var environment = ProcessInfo.processInfo.environment
        let restore = environment["DEVELOPER_DIR"]
            .map { "export DEVELOPER_DIR='\($0)'" } ?? "unset DEVELOPER_DIR"
        let hold = delay.map {
            """
            if [ -n "$exports" ]; then
                sleep \($0)
                /usr/bin/xcrun "$@"
                touch '\(list.path).done'
                exit
            fi
            """
        } ?? ""
        try """
        #!/bin/sh
        [ "$1" = --find ] && exit 1
        previous=
        exports=
        for argument; do
            if [ "$previous" = --output-path ]; then
                exports=1
                echo "$argument" >> '\(list.path)'
            fi
            previous=$argument
        done
        \(restore)
        \(hold)
        exec /usr/bin/xcrun "$@"
        """.write(to: xcrun, atomically: true, encoding: .utf8)
        try setPermissions(0o755, of: xcrun)
        environment["DEVELOPER_DIR"] = developer.path
        environment.merge(temporary?.environment ?? [:]) { $1 }

        let process = Process()
        process.executableURL = productsDirectory.appendingPathComponent("xchtmlreport")
        process.arguments = ["--result-reader", reader] + arguments
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return StartedRun(process: process, exportList: list)
    }

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: 30)
        while !condition() {
            guard Date() < end else {
                return false
            }
            usleep(50000)
        }
        return true
    }

    private func setPermissions(_ permissions: Int, of item: URL) throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: permissions], ofItemAtPath: item.path
        )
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

/// A run of the tool, and the file its stand-in for `xcrun` notes exports in.
private struct StartedRun {
    let process: Process
    let exportList: URL

    func exports() throws -> [String] {
        try String(contentsOf: exportList, encoding: .utf8).split(separator: "\n").map(String.init)
    }
}

/// A temporary directory for one run of the tool, which `TMPDIR` is not: see
/// `docs/learnings/tmpdir-does-not-isolate.md`.
private struct PrivateTemporaryDirectory {
    let url: URL
    let environment: [String: String]

    /// Removed again when `test` ends.
    init(for test: XCTestCase) throws {
        let variable = "DIRHELPER_USER_DIR_SUFFIX"
        var parent = URL(fileURLWithPath: NSTemporaryDirectory())
        var name = "xchr-private-\(UUID().uuidString)"
        // The suite may run in such a directory too. They cannot be nested.
        if let own = ProcessInfo.processInfo.environment[variable], !own.isEmpty {
            parent.deleteLastPathComponent()
            name = "\(own).\(name)"
        }
        url = parent.appendingPathComponent(name)
        environment = [variable: name]
        // The tool must find it there: macOS would make one nobody can delete.
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        test.addTeardownBlock { [self] in
            for item in (try? items()) ?? [] {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    /// What is in it, and what was made beside it for a child process. Not the
    /// file that `xcrun` keeps its answers in, which macOS 26 has there.
    func contents() throws -> [String] {
        let inside = try FileManager.default.contentsOfDirectory(atPath: url.path)
            .filter { $0 != "xcrun_db" }
        let beside = try items().map(\.lastPathComponent).filter { $0 != url.lastPathComponent }
        return (inside + beside).sorted()
    }

    private func items() throws -> [URL] {
        let parent = url.deletingLastPathComponent()
        return try FileManager.default.contentsOfDirectory(atPath: parent.path)
            .filter { $0 == url.lastPathComponent || $0.hasPrefix(url.lastPathComponent + ".") }
            .map(parent.appendingPathComponent)
    }
}
