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

    /// A report is opened from where `index.html` really is, and that is
    /// where its links are computed from. An output directory reached through
    /// a symlink whose target sits deeper than the link still gets links
    /// that resolve from the target, which is also what survives the two
    /// directories moving together (#543 review). Opened through the link's
    /// own spelling, a browser's textual `..` would miss: that is the
    /// accepted cost, named in `ReportLinks.canonicalComponents`.
    func testSymlinkedOutputDirectoryLinksFromItsRealLocation() throws {
        let root = try scratchDirectory()
        let deep = root.appendingPathComponent("deep/a/b")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let report = root.appendingPathComponent("report")
        try FileManager.default.createSymbolicLink(at: report, withDestinationURL: deep)
        let bundle = try makeBundle(at: root.appendingPathComponent("inputs/R.xcresult"))

        let prefix = ReportLinks.bundlePrefix(bundleURL: bundle, outputDirectory: report)
        XCTAssertEqual(prefix, "../../../inputs/R.xcresult")
        try assertPrefix(prefix, from: report, reaches: bundle)
    }

    /// Review finding 1: `-o alias/../out` writes `index.html` where the
    /// filesystem resolves that path (`deep/a/out`), not where textual `..`
    /// removal points (`out`), so links must be computed from the former.
    func testOutputPathThroughSymlinkThenParentLinksFromWhereTheReportLands() throws {
        let root = try scratchDirectory()
        let deep = root.appendingPathComponent("deep/a/b")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: deep)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("deep/a/out"), withIntermediateDirectories: true
        )
        let bundle = try makeBundle(at: root.appendingPathComponent("inputs/R.xcresult"))

        let output = URL(fileURLWithPath: alias.path + "/../out")
        let prefix = ReportLinks.bundlePrefix(bundleURL: bundle, outputDirectory: output)
        XCTAssertEqual(prefix, "../../../inputs/R.xcresult")
        try assertPrefix(prefix, from: output, reaches: bundle)
    }

    /// Review finding 2: `/tmp` and `/private/tmp` are one directory. With
    /// the output spelled one way and the bundle the other, the link must not
    /// climb to `/` and back down, which breaks when the page is opened
    /// through the other spelling and after a joint move.
    func testDifferentSymlinkSpellingsOfOneTreeDoNotClimbToTheRoot() throws {
        let name = "xchr-links-\(UUID().uuidString)"
        let real = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(name)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: real) }
        let bundle = try makeBundle(at: real.appendingPathComponent("in/R.xcresult"))
        let output = URL(fileURLWithPath: "/tmp").appendingPathComponent(name)
            .appendingPathComponent("out")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        XCTAssertEqual(
            ReportLinks.bundlePrefix(bundleURL: bundle, outputDirectory: output),
            "../in/R.xcresult"
        )
    }

    /// Review finding 3: `%`, `#` and `?` would end or corrupt the link.
    /// Nothing else is escaped, so ordinary names keep their bytes.
    func testLinksEscapePercentHashAndQuestionMarkOnly() {
        XCTAssertEqual(
            ReportLinks.encodedPath("../a #1?/b%c/R é \"x\".xcresult/0~id.png"),
            "../a %231%3F/b%25c/R é \"x\".xcresult/0~id.png"
        )
        // A delimiter followed by a combining mark is one grapheme cluster;
        // it must still be escaped, and the mark kept.
        XCTAssertEqual(
            ReportLinks.encodedPath("a#\u{0301}?\u{0301}%\u{0301}/b"),
            "a%23\u{0301}%3F\u{0301}%25\u{0301}/b"
        )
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
}

// MARK: - End to end

extension OutputDirectoryLinkTests {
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

    /// Review finding 3 end to end: every character that needs escaping,
    /// plus a space and non-ASCII that must not be, in the directory between
    /// the output and the bundle.
    func testLegacyReaderLinksSurviveHashQuestionMarkAndPercentInDirectories() throws {
        try requireLegacy()
        try assertEveryLinkResolves(reader: "legacy", bundleDirectory: "runs/a #1?b%20 é")
    }

    func testModernReaderLinksSurviveHashQuestionMarkAndPercentInDirectories() throws {
        try assertEveryLinkResolves(reader: "modern", bundleDirectory: "runs/a #1?b%20 é")
    }

    /// Review finding 1 end to end: `-o` through a symlink, then `..`.
    func testModernReaderLinksResolveWhenOutputRunsThroughSymlinkThenParent() throws {
        try assertEveryLinkResolves(reader: "modern", output: { root in
            let deep = root.appendingPathComponent("deep/a/b")
            try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
            let alias = root.appendingPathComponent("alias")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: deep)
            return alias.path + "/../out"
        })
    }

    /// Review finding 2 end to end: output under `/tmp`, bundle under
    /// `/private/tmp`.
    func testModernReaderLinksResolveAcrossTmpAndPrivateTmpSpellings() throws {
        try assertEveryLinkResolves(
            reader: "modern",
            root: URL(fileURLWithPath: "/private/tmp"),
            output: { root in
                "/tmp/" + root.lastPathComponent + "/reports/nested"
            }
        )
    }

    // MARK: Helpers

    /// Renders a copy of `TestResults.xcresult` kept at
    /// `<root>/<bundleDirectory>/` into `output(root)` (by default
    /// `<root>/reports/nested/`), then checks that every `src`, `href` and
    /// `data` link naming a local file resolves, as a browser resolves it, to
    /// a file that exists — and still does after `<root>` is moved whole.
    private func assertEveryLinkResolves(
        reader: String,
        extraArgs: [String] = [],
        root parent: URL? = nil,
        bundleDirectory: String = "runs/out",
        output: (URL) throws -> String = { $0.appendingPathComponent("reports/nested").path },
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let source = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "TestResults", withExtension: "xcresult")
        )
        let root = try scratchDirectory(in: parent)
        let bundle = root.appendingPathComponent(bundleDirectory)
            .appendingPathComponent("TestResults.xcresult")
        try FileManager.default.createDirectory(
            at: bundle.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        // A copy: linking mode exports into the bundle, and `-z` replaces
        // images in it, which must not leak into the shared fixture.
        try FileManager.default.copyItem(at: source, to: bundle)
        let outputPath = try output(root)

        let (status, stdOut, stdErr) = try xchtmlreportCmd(
            args: ["--result-reader", reader, "-o", outputPath, bundle.path] + extraArgs
        )
        XCTAssertEqual(
            status, 0,
            "exited \(status).\nstdout:\n\(stdOut ?? "")\nstderr:\n\(stdErr ?? "")",
            file: file, line: line
        )

        // Where `index.html` really is: the page is opened from there.
        let reportDirectory = try XCTUnwrap(Self.realPath(outputPath))
        let html = try String(
            contentsOfFile: reportDirectory + "/index.html", encoding: .utf8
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
            local.contains { $0.contains("TestResults.xcresult/") && $0.hasPrefix("..") },
            "No link was rebased onto the output directory: \(local)",
            file: file, line: line
        )
        Self.assertResolve(local, from: reportDirectory, file: file, line: line)

        // Moved whole, the report and the bundle keep their relationship.
        let realRoot = try XCTUnwrap(Self.realPath(root.path))
        let moved = realRoot + "-moved"
        try FileManager.default.moveItem(atPath: realRoot, toPath: moved)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: moved) }
        let movedReport = moved + reportDirectory.dropFirst(realRoot.count)
        Self.assertResolve(local, from: movedReport, file: file, line: line)
    }

    /// Resolves each link the way a browser does — textually against the
    /// page's directory, then percent-decoded — and checks a file is there.
    private static func assertResolve(
        _ links: [String], from directory: String, file: StaticString, line: UInt
    ) {
        for link in links {
            XCTAssertFalse(
                link.contains("#") || link.contains("?"),
                "\(link) would be cut short at a fragment or query",
                file: file, line: line
            )
            guard let decoded = link.removingPercentEncoding else {
                XCTFail("\(link) is not valid percent-encoding", file: file, line: line)
                continue
            }
            let resolved = URL(fileURLWithPath: directory).appendingPathComponent(decoded)
                .standardized
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: resolved.path),
                "\(link) does not resolve from \(directory)",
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

    /// An empty directory standing in for a bundle, with a marker file the
    /// prefix checks below look for.
    private func makeBundle(at url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("bundle".utf8).write(to: url.appendingPathComponent("marker"))
        return url
    }

    /// Joins `prefix` onto the real location of `output`, as a browser
    /// resolves it from a page opened there, and checks it reaches `bundle`.
    private func assertPrefix(
        _ prefix: String, from output: URL, reaches bundle: URL,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let page = try XCTUnwrap(Self.realPath(output.path))
        let resolved = URL(fileURLWithPath: page).appendingPathComponent(prefix)
            .appendingPathComponent("marker").standardized
        XCTAssertEqual(
            try? String(contentsOf: resolved, encoding: .utf8), "bundle",
            "\(prefix) from \(page) does not reach \(bundle.path)",
            file: file, line: line
        )
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else {
            return nil
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private func scratchDirectory(in parent: URL? = nil) throws -> URL {
        let root = (parent ?? URL(fileURLWithPath: NSTemporaryDirectory()))
            .appendingPathComponent("xchr-links-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
}
