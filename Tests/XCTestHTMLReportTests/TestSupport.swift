//
//  TestSupport.swift
//
//
//  Created by Guillermo Ignacio Enriquez Gutierrez on 2020/09/22.
//

import class Foundation.Bundle
import SwiftSoup
import XCTest
@testable import XCTestHTMLReportCore

func XCTAssertContains(
    _ targetCosure: @autoclosure () throws -> String,
    _ substringClosure: @autoclosure () -> String,
    file: StaticString = #filePath,
    line: UInt = #line
) throws {
    let target = try targetCosure()
    let substring = substringClosure()
    XCTAssertTrue(
        target.contains(substring),
        "String <\(target)> does not contain substring <\(substring)>",
        file: file,
        line: line
    )
}

func urlFromXCHtmlreportStdout(_ stdOut: String) -> URL? {
    let regex = try? NSRegularExpression(pattern: ".*successfully created at (.+)$", options: [])
    guard let match = regex?.firstMatch(
        in: stdOut,
        options: [],
        range: NSRange(location: 0, length: stdOut.count)
    ) else {
        return nil
    }
    let htmlPath = (stdOut as NSString).substring(with: match.range(at: 1))
    return URL(fileURLWithPath: htmlPath)
}

extension String {
    /// Return content of the firs group in the pattern. Pattern is supposed to have a group like:
    /// `"What ever here is ok(.+)Also here. anything is ok."`
    func groupMatch(_ pattern: String) -> String? {
        let regex = try? NSRegularExpression(pattern: pattern, options: [])
        guard let match = regex?.firstMatch(
            in: self,
            options: [],
            range: NSRange(location: 0, length: count)
        ) else {
            return nil
        }
        if match.numberOfRanges > 0 {
            return (self as NSString).substring(with: match.range(at: 1))
        }
        return (self as NSString).substring(with: match.range(at: 0))
    }

    /// Return content of the first int group in the pattern. Pattern is supposed to have a group of
    /// ints like:
    /// `"What ever here is ok(\\d+)Also here. anything is ok."`
    func intGroupMatch(_ pattern: String) -> Int? {
        let str = groupMatch(pattern) ?? ""
        return Int(str)
    }
}

extension Bundle {
    /// Every fixture is looked up through here, so this is also where their
    /// databases are built: see `buildFixtureDatabases(in:)`.
    static let testBundle: Bundle = {
        let bundle = resourceBundle
        buildFixtureDatabases(in: bundle)
        return bundle
    }()

    private static var resourceBundle: Bundle {
        #if compiler(>=5.7)
            // Fixed in Xcode 14 beta 4
            return Bundle.module
        #else
            // This is needed because `Bundle.module` will not work in tests.
            // https://roundwallsoftware.com/swift-package-testing/
            let baseBundle = Bundle(for: CoreTests.classForCoder())
            return Bundle(
                path: baseBundle
                    .bundlePath + "/../XCTestHTMLReport_XCTestHTMLReportTests.bundle"
            )!
        #endif
    }
}

/// Builds the `database.sqlite3` of every fixture that has none yet.
///
/// A test run does not write that file: `xcresulttool` builds it inside the
/// bundle on the first read. Under `swift test --parallel` the first reads come
/// from several processes at once, and all but one of them fail because the
/// file is there by the time they move theirs into place. So one process builds
/// it, holding a lock on the fixture's `Info.plist`, and the others wait.
///
/// A fixture that cannot be read is left for the tests that read it to report.
private func buildFixtureDatabases(in bundle: Bundle) {
    for fixture in bundle.urls(forResourcesWithExtension: "xcresult", subdirectory: nil) ?? [] {
        let database = fixture.appendingPathComponent("database.sqlite3").path
        guard !FileManager.default.fileExists(atPath: database) else {
            continue
        }
        let lock = open(fixture.appendingPathComponent("Info.plist").path, O_RDONLY | O_CLOEXEC)
        guard lock >= 0 else {
            continue
        }
        // Closing the file releases the lock.
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0, !FileManager.default.fileExists(atPath: database) else {
            continue
        }
        _ = try? XCResultToolClient(bundleURL: fixture).run(["get", "test-results", "summary"])
    }
}

/// Copies a fixture bundle without anything this tool wrote into it.
///
/// The fixtures are shared by every test, and `swift test --parallel` runs each
/// test in a process of its own. Tests that render a fixture in place leave
/// payloads and logs at the top of the bundle, and replace them as they go: a
/// plain `copyItem` fails when one vanishes under it, and otherwise hands the
/// copy exports its own run never made.
func copyFixture(at source: URL, to destination: URL) throws {
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
    for name in ["Info.plist", "Data", "database.sqlite3"] {
        let item = source.appendingPathComponent(name)
        // `xcresulttool` builds the database on the first read of a bundle, so
        // one that has never been read has none, and a copy can do without.
        if name == "database.sqlite3", !fileManager.fileExists(atPath: item.path) {
            continue
        }
        try fileManager.copyItem(at: item, to: destination.appendingPathComponent(name))
    }
}

extension XCTestCase {
    /// A copy of a fixture bundle in a directory of its own, removed when the
    /// test ends. Use it for any run that writes: without `-o` the tool puts
    /// `index.html` beside the bundle, and `-z` replaces images inside it, so
    /// two tests doing that to the shared fixture break each other (#580).
    func scratchFixture(_ resource: String) throws -> URL {
        let source = try XCTUnwrap(
            Bundle.testBundle.url(forResource: resource, withExtension: "xcresult"),
            "\(resource).xcresult not found; run ./prepareTestResults.sh"
        )
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchr-fixture-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let copy = root.appendingPathComponent(source.lastPathComponent)
        try copyFixture(at: source, to: copy)
        return copy
    }

    /// Returns path to the built products directory.
    var productsDirectory: URL {
        #if os(macOS)
            for bundle in Bundle.allBundles where bundle.bundlePath.hasSuffix(".xctest") {
                return bundle.bundleURL.deletingLastPathComponent()
            }
            fatalError("couldn't find the products directory")
        #else
            return Bundle.main.bundleURL
        #endif
    }

    /// Helper function to execute xchtmlreport command
    /// Int32 is status
    /// String? is string std out
    /// String? is string std err
    func xchtmlreportCmd(args: [String]) throws -> (Int32, String?, String?) {
        let binaryUrl = productsDirectory.appendingPathComponent("xchtmlreport")

        let process = Process()
        process.executableURL = binaryUrl
        process.arguments = args

        let pipeOut = Pipe()
        process.standardOutput = pipeOut

        let pipeErr = Pipe()
        process.standardError = pipeErr

        try process.run()

        // Drain both pipes concurrently, and before waiting on the process.
        // Waiting first deadlocks as soon as either stream outgrows its pipe
        // buffer: the child blocks in write() and this thread never gets to the
        // read. xchtmlreport passes its own stdout to the `xcresulttool`
        // processes it spawns, so the amount at stake is not under its control.
        var dataErr = Data()
        let errorDrained = DispatchGroup()
        errorDrained.enter()
        DispatchQueue.global().async {
            dataErr = pipeErr.fileHandleForReading.readDataToEndOfFile()
            errorDrained.leave()
        }
        let dataOut = pipeOut.fileHandleForReading.readDataToEndOfFile()
        errorDrained.wait()

        process.waitUntilExit()

        let outputOut = String(data: dataOut, encoding: .utf8)
        let outputErr = String(data: dataErr, encoding: .utf8)

        return (process.terminationStatus, outputOut, outputErr)
    }

    func parseReportDocument(xchtmlreportArgs: [String]) throws -> Document {
        try XCTContext.runActivity(named: #function) { _ in
            let (
                status,
                maybeStdOut,
                maybeStdErr
            ) = try xchtmlreportCmd(args: xchtmlreportArgs)

            // Exit 3 means the tool collected faults. Previously this harness
            // only checked stderr, and only in release builds — so `swift test`
            // (always debug) could never see degradation at all.
            let stdOut = try XCTUnwrap(maybeStdOut)
            let stdErr = maybeStdErr ?? ""
            XCTAssertEqual(
                status, 0,
                "xchtmlreport exited \(status).\nstdout:\n\(stdOut)\nstderr:\n\(stdErr)"
            )

            // Degradation is reported through `Logger.warning`, which writes to
            // stderr. Check both streams so this keeps working whichever stream
            // the diagnostics end up on.
            let combinedOutput = stdOut + stdErr
            XCTAssertFalse(
                combinedOutput.contains("Report is degraded"),
                "Report was degraded:\n\(combinedOutput)"
            )

            let htmlUrl = try XCTUnwrap(urlFromXCHtmlreportStdout(stdOut))
            let htmlString = try String(contentsOf: htmlUrl, encoding: .utf8)
            return try SwiftSoup.parse(htmlString)
        }
    }
}

/// The `message` of every `<failure>` in a JUnit report, as a conforming XML
/// parser reads it. Not SwiftSoup, which leaves attribute whitespace alone.
func parsedFailureMessages(in xml: String) throws -> [String] {
    final class Collector: NSObject, XMLParserDelegate {
        var messages: [String] = []

        func parser(
            _: XMLParser,
            didStartElement element: String,
            namespaceURI _: String?,
            qualifiedName _: String?,
            attributes: [String: String]
        ) {
            if element == "failure" {
                messages.append(attributes["message"] ?? "")
            }
        }
    }
    let collector = Collector()
    let parser = XMLParser(data: Data(xml.utf8))
    parser.delegate = collector
    guard parser.parse() else {
        throw parser.parserError ?? CocoaError(.fileReadCorruptFile)
    }
    return collector.messages
}
