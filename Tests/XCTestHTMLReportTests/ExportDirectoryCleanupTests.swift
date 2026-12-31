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
@testable import XCTestHTMLReportCore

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
        let cases = [("modern", true), ("modern", false), ("legacy", true), ("legacy", false)]
        let runs = try cases.map { reader, isWritable -> CleanupRun in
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
            return CleanupRun(
                label: "\(reader), writable: \(isWritable)", run: run, temporary: temporary,
                report: scratch.appendingPathComponent("index.html")
            )
        }
        for (item, (_, isWritable)) in zip(runs, cases) {
            item.run.process.waitUntilExit()

            XCTAssertTrue(exists(item.report.path), item.label)
            XCTAssertEqual(try item.temporary.contents(), [], item.label)
            // The modern reader reads nothing from a bundle that `xcresulttool`
            // cannot write to, so it exports nothing either.
            guard isWritable else {
                continue
            }
            // Otherwise the folder is empty because nothing ever used it.
            let exports = try item.run.exports()
            XCTAssertFalse(exports.isEmpty, item.label)
            XCTAssertEqual(
                exports.filter { !$0.hasPrefix(item.temporary.url.path) }, [], item.label
            )
        }
    }

    /// The signal comes just before `xcresulttool` starts to export. It goes to
    /// the tool alone, so the export outlives it, and makes its folder again if
    /// that was deleted too early. What deletes it must not need the `PATH`.
    func testInterruptedRunLeavesNothingOnceItsExportHasEnded() throws {
        let cases = [(SIGINT, nil), (SIGTERM, nil), (SIGKILL, nil), (SIGKILL, "/nonexistent")]
        let runs = try cases.map { signal, path -> CleanupRun in
            let bundle = try copy("TestResults", into: makeScratchDirectory())
            let temporary = try PrivateTemporaryDirectory(for: self)
            let run = try start(
                [bundle.path], reader: "modern", in: temporary, holdingExportsFor: 2, path: path
            )
            return CleanupRun(
                label: "Signal \(signal), PATH \(path ?? "as usual")", run: run,
                temporary: temporary, report: bundle
            )
        }
        for (item, (signal, _)) in zip(runs, cases) {
            XCTAssertTrue(waitUntil { self.exists(item.run.exportList.path) }, item.label)
            kill(item.run.process.processIdentifier, signal)
        }
        for item in runs {
            item.run.process.waitUntilExit()
            XCTAssertEqual(item.run.process.terminationReason, .uncaughtSignal, item.label)
            XCTAssertTrue(
                waitUntil { self.exists(item.run.exportList.path + ".done") }, item.label
            )
            XCTAssertTrue(
                waitUntil { (try? item.temporary.contents()) == [] },
                "\(item.label) left \((try? item.temporary.contents()) ?? [])"
            )
        }
    }

    /// `xcrun` keeps a cache in the temporary directory on macOS 26. With a new one
    /// for each call it took up to 14 times as long.
    func testCallsThroughXcrunKeepTheTemporaryDirectory() throws {
        let bundle = try copy("SanityResults", into: makeScratchDirectory())

        let run = try start([bundle.path], reader: "modern", answersFind: false)
        run.process.waitUntilExit()

        XCTAssertEqual(run.process.terminationStatus, 0)
        let suffixes = try String(contentsOf: run.suffixList, encoding: .utf8)
            .split(separator: "\n")
        XCTAssertFalse(suffixes.isEmpty, "It calls xcrun")
        XCTAssertEqual(suffixes.filter { $0.contains("xcresulttool") }, [])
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

    /// A stand-in for `xcresulttool` notes each `--output-path` and passes the call
    /// on, so the test follows the directory itself, whatever its name, and cannot
    /// mistake another run's for it. A stand-in for `xcrun` leads the tool to it.
    ///
    /// With `holdingExportsFor` it waits that many seconds before an export, and
    /// notes when the export has ended. Without `answersFind` the tool has to send
    /// every call through `xcrun`.
    private func start(
        _ arguments: [String],
        reader: String,
        in temporary: PrivateTemporaryDirectory? = nil,
        holdingExportsFor delay: Int? = nil,
        path: String? = nil,
        answersFind: Bool = true
    ) throws -> StartedRun {
        let developer = try makeScratchDirectory()
        let run = StartedRun(
            process: Process(), exportList: developer.appendingPathComponent("exports"),
            suffixList: developer.appendingPathComponent("suffixes")
        )
        let binaries = developer.appendingPathComponent("usr/bin")
        try FileManager.default.createDirectory(at: binaries, withIntermediateDirectories: true)
        let tool = binaries.appendingPathComponent("xcresulttool")
        try writeStandInTool(at: tool, noting: run, holdingExportsFor: delay)
        try writeScript("""
        if [ "$1" = --find ]; then
            \(answersFind ? "echo '\(tool.path)'; exit" : "exit 1")
        fi
        if [ "$1" = xcresulttool ]; then
            echo "suffix: $DIRHELPER_USER_DIR_SUFFIX" >> '\(run.suffixList.path)'
            shift
            exec '\(tool.path)' "$@"
        fi
        \(restoreDeveloperDirectory)
        exec /usr/bin/xcrun "$@"
        """, to: binaries.appendingPathComponent("xcrun"))

        var environment = ProcessInfo.processInfo.environment
        environment["DEVELOPER_DIR"] = developer.path
        environment.merge(temporary?.environment ?? [:]) { $1 }
        environment["PATH"] = path ?? environment["PATH"]

        let process = run.process
        process.executableURL = productsDirectory.appendingPathComponent("xchtmlreport")
        process.arguments = ["--result-reader", reader] + arguments
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return run
    }

    private var restoreDeveloperDirectory: String {
        ProcessInfo.processInfo.environment["DEVELOPER_DIR"]
            .map { "export DEVELOPER_DIR='\($0)'" } ?? "unset DEVELOPER_DIR"
    }

    private func writeStandInTool(
        at file: URL, noting run: StartedRun, holdingExportsFor delay: Int?
    ) throws {
        let realTool = try XCTUnwrap(XCResultToolClient.resolvedTool).path
        let hold = delay.map {
            """
            if [ -n "$exports" ]; then
                /bin/sleep \($0)
                '\(realTool)' "$@"
                /usr/bin/touch '\(run.exportList.path).done'
                exit
            fi
            """
        } ?? ""
        try writeScript("""
        previous=
        exports=
        for argument; do
            if [ "$previous" = --output-path ]; then
                exports=1
                echo "$argument" >> '\(run.exportList.path)'
            fi
            previous=$argument
        done
        \(restoreDeveloperDirectory)
        \(hold)
        exec '\(realTool)' "$@"
        """, to: file)
    }

    private func writeScript(_ script: String, to file: URL) throws {
        try "#!/bin/sh\n\(script)".write(to: file, atomically: true, encoding: .utf8)
        try setPermissions(0o755, of: file)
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

/// A run of the tool, and the files its stand-ins note in where it exported to and
/// which temporary directory `xcrun` was given.
private struct StartedRun {
    let process: Process
    let exportList: URL
    let suffixList: URL

    func exports() throws -> [String] {
        try String(contentsOf: exportList, encoding: .utf8).split(separator: "\n").map(String.init)
    }
}

/// One of several runs that a test has going at once.
private struct CleanupRun {
    let label: String
    let run: StartedRun
    let temporary: PrivateTemporaryDirectory
    let report: URL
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
