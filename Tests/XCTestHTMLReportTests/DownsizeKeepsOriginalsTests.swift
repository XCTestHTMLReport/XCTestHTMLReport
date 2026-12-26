//
//  DownsizeKeepsOriginalsTests.swift
//
//  #628: `-z` deleted every original it had linked a smaller copy for, also
//  those an earlier report without `-z` links. It now deletes only what it
//  exported itself.
//

import Cocoa
import SwiftSoup
import XCTest
@testable import XCTestHTMLReportCore

final class DownsizeKeepsOriginalsTests: XCTestCase {
    private let fileManager = FileManager.default

    // MARK: Real readers

    func testLegacyRunWithDownsizingKeepsAnEarlierReportsImages() throws {
        try assertEarlierReportKeepsItsImages(backend: .legacy)
    }

    func testModernRunWithDownsizingKeepsAnEarlierReportsImages() throws {
        try assertEarlierReportKeepsItsImages(backend: .modern)
    }

    private func assertEarlierReportKeepsItsImages(backend: ResultBackend) throws {
        let bundle = try scratchFixture("TestResults")
        let full = try render(bundle, backend: backend)
        let originals = try linkedImages(in: full, of: bundle)
        XCTAssertFalse(originals.isEmpty, "the fixture holds screenshots")
        XCTAssertEqual(Set(originals.keys.map { ($0 as NSString).pathExtension }), ["png"])

        var previousSize = Int.max
        for scale in [0.5, 0.5, 0.25] {
            let small = try render(bundle, backend: backend, scale: scale)
            let copies = try linkedImages(in: small, of: bundle)
            XCTAssertEqual(Set(copies.keys), Set(originals.keys.map(Self.jpegName)))
            let size = copies.values.reduce(0) { $0 + $1.count }
            XCTAssertLessThanOrEqual(size, previousSize)
            previousSize = size

            XCTAssertEqual(try linkedImages(in: full, of: bundle), originals)
        }

        // An inlined report exports nothing, so it changes nothing.
        let before = try exportedFiles(in: bundle)
        _ = try render(bundle, backend: backend, mode: .inline, scale: 0.25)
        XCTAssertEqual(try exportedFiles(in: bundle), before)
    }

    func testAFreshBundleHoldsOnlyTheSmallCopies() throws {
        for backend in [ResultBackend.legacy, .modern] {
            let bundle = try scratchFixture("TestResults")
            for _ in 0 ..< 2 {
                let html = try render(bundle, backend: backend, scale: 0.25)
                let images = try exportedFiles(in: bundle).filter {
                    ["png", "jpeg"].contains(($0 as NSString).pathExtension)
                }
                XCTAssertEqual(images, try Set(linkedImages(in: html, of: bundle).keys))
                XCTAssertFalse(images.contains { $0.hasSuffix(".png") })
            }
        }
    }

    // MARK: Any image

    /// The original is `<name>.<ext>`, the small copy `<name>.jpeg`.
    func testOriginalsOfEveryImageTypeAreKept() throws {
        for ext in ["png", "jpg", "heic"] {
            let store = try makeStore(ext)
            let original = try XCTUnwrap(store.exportPayload(
                reference: Self.reference, fileName: Self.name(ext)
            ))
            let file = store.url.appendingPathComponent(original.lastPathComponent)
            let bytes = try Data(contentsOf: file)

            let summary = try summary(ext, bundle: store.url)

            XCTAssertEqual(
                try exportedFiles(in: store.url), [Self.name(ext), Self.name("jpeg")], ext
            )
            XCTAssertEqual(try Data(contentsOf: file), bytes, ext)
            XCTAssertEqual(
                summary.runs.flatMap(\.allAttachments).compactMap(\.source),
                Array(repeating: "R.xcresult/\(Self.name("jpeg"))", count: 2), ext
            )
        }
    }

    /// Two attachments with one payload, as retried tests have, leave no
    /// original behind. `testManyRunsAtOnceAllLinkAnImageThatLoads` covers one
    /// being exported while the other's file is still there.
    func testASharedOriginalIsStillDeletedFromAFreshBundle() throws {
        for ext in ["png", "jpg", "heic"] {
            let bundle = try scratchBundle()
            _ = try summary(ext, bundle: bundle)
            XCTAssertEqual(try exportedFiles(in: bundle), [Self.name("jpeg")], ext)
        }
    }

    /// The small copy has the original's name, so an earlier report shows it.
    func testAnOriginalNamedJPEGIsReplacedByTheSmallCopy() throws {
        let store = try makeStore("jpeg")
        _ = store.exportPayload(reference: Self.reference, fileName: Self.name("jpeg"))
        let file = store.url.appendingPathComponent(Self.name("jpeg"))
        XCTAssertEqual(try pixelWidth(of: file), 400)

        _ = try summary("jpeg", bundle: store.url)

        XCTAssertEqual(try exportedFiles(in: store.url), [Self.name("jpeg")])
        XCTAssertEqual(try pixelWidth(of: file), 200)
    }

    // MARK: - d

    /// `-d` promises to delete exports the report does not link, and under
    /// `-z` that includes originals from an earlier run.
    func testDeletingUnattachedFilesDeletesTheKeptOriginals() throws {
        for ext in ["png", "jpg", "heic"] {
            let store = try makeStore(ext)
            _ = store.exportPayload(reference: Self.reference, fileName: Self.name(ext))

            try summary(ext, bundle: store.url).deleteUnattachedFiles()

            XCTAssertEqual(try exportedFiles(in: store.url), [Self.name("jpeg")], ext)
        }
    }

    /// An image that cannot be downsized is linked as it is, so it stays.
    func testDeletingUnattachedFilesKeepsAnOriginalTheReportLinks() throws {
        for ext in ["png", "heic"] {
            let bundle = try scratchBundle()

            try summary(ext, bundle: bundle, payload: Data("not an image".utf8))
                .deleteUnattachedFiles()

            XCTAssertEqual(try exportedFiles(in: bundle), [Self.name(ext)], ext)
        }
    }

    // MARK: Helpers

    private static let reference = "0~image"

    private static func name(_ ext: String) -> String {
        "\(reference).\(ext)"
    }

    private static func jpegName(for name: String) -> String {
        (name as NSString).deletingPathExtension + ".jpeg"
    }

    private func render(
        _ bundle: URL,
        backend: ResultBackend,
        mode: Summary.RenderingMode = .linking,
        scale: Double? = nil
    ) throws -> String {
        let summary = Summary(
            resultPaths: [bundle.path],
            renderingMode: mode,
            downsizeImagesEnabled: scale != nil,
            downsizeScaleFactor: CGFloat(scale ?? 1),
            backend: backend
        )
        let html = summary.generatedHtmlReport()
        summary.validate()
        XCTAssertEqual(summary.faults, [])
        return html
    }

    /// The bytes of every image the report shows, by file name. Fails on a
    /// link to nothing.
    private func linkedImages(in html: String, of bundle: URL) throws -> [String: Data] {
        let prefix = bundle.lastPathComponent + "/"
        let sources = try SwiftSoup.parse(html).select("img[src]").array()
            .map { try $0.attr("src") }.filter { $0.hasPrefix(prefix) }
        return try Dictionary(
            uniqueKeysWithValues: Set(sources).map { source in
                let name = String(source.dropFirst(prefix.count))
                return try (name, Data(contentsOf: bundle.appendingPathComponent(name)))
            }
        )
    }

    private func exportedFiles(in bundle: URL) throws -> Set<String> {
        try Set(fileManager.contentsOfDirectory(atPath: bundle.path).filter(isOwnExportFileName))
    }

    private func pixelWidth(of file: URL) throws -> Int {
        try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: file))).pixelsWide
    }

    private func scratchBundle() throws -> URL {
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("xchr-originals-\(UUID().uuidString)")
        let bundle = root.appendingPathComponent("R.xcresult")
        try fileManager.createDirectory(at: bundle, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return bundle
    }

    /// A store of its own for every run, as every run has.
    private func makeStore(
        _ ext: String, bundle: URL? = nil, payload: Data? = nil
    ) throws -> ModernPayloadStore {
        try ModernPayloadStore(
            client: OneAttachmentClient(
                fileName: Self.name(ext), payload: payload ?? Self.image(ext)
            ),
            bundleURL: bundle ?? scratchBundle(),
            faultCollector: FaultCollector()
        )
    }

    /// A `-z` run over one test with two attachments that share one payload.
    private func summary(
        _ ext: String, bundle: URL, payload: Data? = nil
    ) throws -> Summary {
        let attachment = ParsedAttachment(
            name: nil,
            filename: Self.name(ext),
            filenameExtension: ext,
            payloadReference: Self.reference
        )
        let testCase = SyntheticResult.testCase(name: "testShot()", iterations: [
            SyntheticResult.iteration(number: nil, status: .passed, activities: [
                SyntheticResult.activity(title: "Screens", attachments: [attachment, attachment]),
            ]),
        ])
        return try Summary(
            parsedRuns: [ParsedRun(
                destination: SyntheticResult.parsedRun.destination,
                logReference: nil,
                testables: [ParsedTestable(targetName: "Tests", groups: [
                    ParsedGroup(
                        name: "Suite", identifier: "Suite", duration: 1,
                        children: [.testCase(testCase)]
                    ),
                ])]
            )],
            payloads: makeStore(ext, bundle: bundle, payload: payload),
            renderingMode: .linking,
            downsizeImagesEnabled: true,
            downsizeScaleFactor: 0.5,
            bundleNames: ["R"]
        )
    }

    private static func image(_ ext: String) throws -> Data {
        guard ext != "heic" else {
            return HEICConversionTests.rotatedHEIC
        }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 200,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try XCTUnwrap(
            bitmap.representation(using: ext == "png" ? .png : .jpeg, properties: [:])
        )
    }
}
