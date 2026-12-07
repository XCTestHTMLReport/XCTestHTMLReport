//
//  OutputDirectoryLinkTests.swift
//
//  #538: with `-o` pointing anywhere but the bundle's parent directory, every
//  linked image and file in the report was broken, because links were written
//  relative to the bundle's parent rather than to `index.html`.
//

import SwiftSoup
import XCTest
@testable import XCTestHTMLReportCore

final class OutputDirectoryLinkTests: XCTestCase {
    // MARK: ReportLinks

    /// The byte-identity guarantee: a report written next to its bundle links
    /// through the bundle's bare name, exactly as before #538.
    func testSiblingOutputDirectoryLinksThroughTheBundleName() {
        let bundle = URL(fileURLWithPath: "/a/b/R.xcresult")
        XCTAssertEqual(
            ReportLinks.bundlePrefix(
                bundleURL: bundle, outputDirectory: URL(fileURLWithPath: "/a/b")
            ),
            "R.xcresult"
        )
        XCTAssertEqual(
            ReportLinks.bundlePrefix(bundleURL: bundle, outputDirectory: nil),
            "R.xcresult"
        )
    }

    func testPrefixIsTheBundlePathRelativeToTheOutputDirectory() {
        let bundle = URL(fileURLWithPath: "/a/runs/out/R.xcresult")
        let cases: [(String, String)] = [
            ("/a/runs/out/report", "../R.xcresult"),
            ("/a/reports/x", "../../runs/out/R.xcresult"),
            ("/a", "runs/out/R.xcresult"),
            ("/z", "../a/runs/out/R.xcresult"),
            ("/a/runs/./out/", "R.xcresult"),
        ]
        for (output, expected) in cases {
            XCTAssertEqual(
                ReportLinks.bundlePrefix(
                    bundleURL: bundle, outputDirectory: URL(fileURLWithPath: output)
                ),
                expected,
                "output \(output)"
            )
        }
    }

    /// `/tmp` is a symlink to `/private/tmp`: the same directory spelled two
    /// ways must still count as a sibling, or a report next to its bundle
    /// would change bytes.
    func testSymlinkedSpellingsOfOneDirectoryAreSiblings() throws {
        let root = try scratchDirectory()
        let bundle = root.appendingPathComponent("R.xcresult")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let link = try scratchDirectory().appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)

        XCTAssertEqual(
            ReportLinks.bundlePrefix(bundleURL: bundle, outputDirectory: link),
            "R.xcresult"
        )
    }

    /// Browsers resolve `..` against the page URL textually, so when the
    /// output directory is a symlink the traversal must be computed from the
    /// symlink's own path, not its target: here the target is three levels
    /// deeper than the link, and a link computed from it would climb out of
    /// `root` altogether.
    func testTraversalFollowsTheOutputPathAsGivenNotItsSymlinkTarget() throws {
        let root = try scratchDirectory()
        let deep = root.appendingPathComponent("deep/a/b")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let report = root.appendingPathComponent("report")
        try FileManager.default.createSymbolicLink(at: report, withDestinationURL: deep)
        let bundle = root.appendingPathComponent("inputs/R.xcresult")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)

        let prefix = ReportLinks.bundlePrefix(bundleURL: bundle, outputDirectory: report)
        XCTAssertEqual(prefix, "../inputs/R.xcresult")
        // What a browser does with the link opened through the symlink:
        // textual `..` removal against the page URL, then the filesystem.
        // `standardized` is textual; `standardizedFileURL` may resolve `..`
        // through the symlink, which is not what a browser does.
        let resolved = report.appendingPathComponent(prefix).standardized
        XCTAssertTrue(FileManager.default.fileExists(atPath: resolved.path))
    }

    /// The other direction: the *bundle* path runs through a symlink and
    /// then `..`. The filesystem follows the symlink before applying `..`,
    /// so the readers export into `deep/a/inputs`, and the link must name
    /// that directory, not the `inputs` that textual removal of `alias/..`
    /// would give. A decoy at the textual location makes a wrong link
    /// resolve to the wrong bundle rather than to nothing.
    func testBundlePathThroughSymlinkThenParentLinksWhereTheFilesystemGoes() throws {
        let root = try scratchDirectory()
        let deep = root.appendingPathComponent("deep/a/b")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: deep)
        let real = root.appendingPathComponent("deep/a/inputs/R.xcresult")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try Data("real".utf8).write(to: real.appendingPathComponent("marker"))
        let decoy = root.appendingPathComponent("inputs/R.xcresult")
        try FileManager.default.createDirectory(at: decoy, withIntermediateDirectories: true)
        let output = root.appendingPathComponent("report")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let given = URL(fileURLWithPath: alias.path + "/../inputs/R.xcresult")
        let prefix = ReportLinks.bundlePrefix(bundleURL: given, outputDirectory: output)
        let resolved = output.appendingPathComponent(prefix)
            .appendingPathComponent("marker").standardized
        XCTAssertEqual(
            try? String(contentsOf: resolved, encoding: .utf8), "real",
            "\(prefix) does not reach the directory the readers export into"
        )
    }

    // MARK: End to end

    func testLegacyReaderLinksResolveFromAnotherOutputDirectory() throws {
        try requireLegacy()
        try assertEveryLinkResolves(reader: "legacy")
    }

    func testModernReaderLinksResolveFromAnotherOutputDirectory() throws {
        try assertEveryLinkResolves(reader: "modern")
    }

    /// `-z` rewrites each image to a resized JPEG and re-derives its link,
    /// which is a second place the old bundle-parent assumption lived.
    func testLegacyReaderDownsizedLinksResolveFromAnotherOutputDirectory() throws {
        try requireLegacy()
        try assertEveryLinkResolves(reader: "legacy", extraArgs: ["-z"])
    }

    func testModernReaderDownsizedLinksResolveFromAnotherOutputDirectory() throws {
        try assertEveryLinkResolves(reader: "modern", extraArgs: ["-z"])
    }

    // MARK: Helpers

    /// Renders a copy of `TestResults.xcresult` kept at `<root>/runs/out/`
    /// into `<root>/reports/nested/`, so the report and the bundle share only
    /// `<root>`, then checks that every `src`, `href` and `data` attribute
    /// naming a local file resolves, from the output directory, to a file that
    /// exists.
    private func assertEveryLinkResolves(
        reader: String,
        extraArgs: [String] = [],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let source = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "TestResults", withExtension: "xcresult")
        )
        let root = try scratchDirectory()
        let bundle = root.appendingPathComponent("runs/out/TestResults.xcresult")
        try FileManager.default.createDirectory(
            at: bundle.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        // A copy: linking mode exports into the bundle, and `-z` replaces
        // images in it, which must not leak into the shared fixture.
        try FileManager.default.copyItem(at: source, to: bundle)
        let output = root.appendingPathComponent("reports/nested")

        let (status, stdOut, stdErr) = try xchtmlreportCmd(
            args: ["--result-reader", reader, "-o", output.path, bundle.path] + extraArgs
        )
        XCTAssertEqual(
            status, 0,
            "exited \(status).\nstdout:\n\(stdOut ?? "")\nstderr:\n\(stdErr ?? "")",
            file: file, line: line
        )

        let html = try String(
            contentsOf: output.appendingPathComponent("index.html"), encoding: .utf8
        )
        let document = try SwiftSoup.parse(html)

        let local = try Self.localFileLinks(in: document)
        XCTAssertFalse(
            try document.select("[data-kind=text][data]").isEmpty(),
            "No text attachment rendered, so `data` links went unchecked",
            file: file, line: line
        )

        XCTAssertFalse(
            try document.select("img.screenshot").isEmpty(),
            "No screenshot rendered; the fixture lost its image attachment",
            file: file, line: line
        )
        XCTAssertTrue(
            local.contains { $0.hasPrefix("../../runs/out/TestResults.xcresult/") },
            "No link was rebased onto the output directory: \(local)",
            file: file, line: line
        )
        for link in local {
            let resolved = output.appendingPathComponent(link).standardizedFileURL
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: resolved.path),
                "\(link) does not resolve from \(output.path)",
                file: file, line: line
            )
        }
    }

    /// Every `src`, `href` and link-valued `data` attribute naming a local file.
    ///
    /// `data` is a link only on text previews, which load it into an iframe;
    /// on every other preview button it is an element-id key
    /// (`openAttachment` in the template), not a path.
    private static func localFileLinks(in document: Document) throws -> [String] {
        let selectors = [("[src]", "src"), ("[href]", "href"), ("[data-kind=text][data]", "data")]
        var links: [String] = []
        for (selector, attribute) in selectors {
            for element in try document.select(selector) {
                try links.append(element.attr(attribute))
            }
        }
        return links.filter(isLocalFileLink)
    }

    /// In-page anchors, `data:` URIs, scripts and remote URLs are not files
    /// this tool wrote.
    private static func isLocalFileLink(_ link: String) -> Bool {
        guard !link.isEmpty, !link.hasPrefix("#") else {
            return false
        }
        let schemes = ["data:", "http:", "https:", "javascript:", "mailto:"]
        return !schemes.contains { link.lowercased().hasPrefix($0) }
    }

    private func requireLegacy() throws {
        if case .legacyUnavailable = ResultBackend.legacy.resolve() {
            throw XCTSkip("Toolchain has no legacy commands")
        }
    }

    private func scratchDirectory() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchr-links-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
}
