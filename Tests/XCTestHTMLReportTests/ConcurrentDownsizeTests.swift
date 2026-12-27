//
//  ConcurrentDownsizeTests.swift
//
//  #570: `-z` writes a `.jpeg` into the bundle and deletes the exported
//  original. A second run over the bundle could find that original gone, link
//  it anyway, and exit 0. `InterruptedProvider` puts a second run exactly
//  between one run's export and its resize, so none of this depends on timing.
//

import Cocoa
import XCTest
@testable import XCTestHTMLReportCore

final class ConcurrentDownsizeTests: XCTestCase {
    private static let scale: CGFloat = 0.25

    // MARK: Real readers

    func testTwoLegacyRunsAtOnceBothLinkAnImageThatLoads() throws {
        try assertInterruptedRunsLinkLoadableImages(backend: .legacy, otherDownsizes: true)
    }

    func testTwoModernRunsAtOnceBothLinkAnImageThatLoads() throws {
        try assertInterruptedRunsLinkLoadableImages(backend: .modern, otherDownsizes: true)
    }

    /// Only the `-z` run is checked: it deletes the original it has exported,
    /// even when a run without `-z` that started meanwhile links it (#628).
    func testARunWithoutDownsizingDoesNotDisturbOneWithIt() throws {
        for backend in [ResultBackend.legacy, .modern] {
            try assertInterruptedRunsLinkLoadableImages(backend: backend, otherDownsizes: false)
        }
    }

    private func assertInterruptedRunsLinkLoadableImages(
        backend: ResultBackend, otherDownsizes: Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let bundle = try scratchFixture("TestResults")
        let faults = FaultCollector()
        let first = try run(over: bundle, backend: backend, faults: faults)
        let second = try run(over: bundle, backend: backend, faults: faults)
        let parsed = try XCTUnwrap(
            Self.attachments(in: XCTUnwrap(first.reader.read()))
                .first { $0.filenameExtension == "png" },
            "the fixture holds a PNG screenshot"
        )
        // `second` needs no read of its own: over one bundle, both runs refer
        // to a payload in the same way.
        let original = try XCTUnwrap(
            first.payloads.exportPayloadData(reference: XCTUnwrap(parsed.payloadReference))
        )
        let expected = try pixelWidth(of: original) * Self.scale

        var others: [Attachment] = []
        let interrupted = InterruptedProvider(base: first.payloads) {
            others.append(Self.attachment(
                parsed, provider: second.payloads, downsize: otherDownsizes
            ))
        }
        var downsized = [Self.attachment(parsed, provider: interrupted)]
        XCTAssertEqual(others.count, 1, file: file, line: line)
        if otherDownsizes {
            downsized += others
        }
        // And once more after both have finished.
        try downsized.append(Self.attachment(
            parsed, provider: run(over: bundle, backend: backend, faults: faults).payloads
        ))

        for attachment in downsized {
            let image = try linkedFile(attachment, in: bundle, file: file, line: line)
            XCTAssertEqual(image.pathExtension, "jpeg", file: file, line: line)
            XCTAssertEqual(
                try pixelWidth(of: Data(contentsOf: image)), expected, accuracy: 1,
                file: file, line: line
            )
        }
        XCTAssertEqual(faults.faults, [], file: file, line: line)
        let exported = try bundle.appendingPathComponent(XCTUnwrap(parsed.filename))
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: exported.path),
            "-z replaces the original", file: file, line: line
        )
    }

    // MARK: Any provider

    /// The original can also vanish between being read and being deleted. No
    /// provider call falls in that gap, so many runs at once cover it.
    func testManyRunsAtOnceAllLinkAnImageThatLoads() throws {
        for ext in ["png", "jpeg"] {
            let bundle = try scratchBundle()
            let provider = try DiskProvider(url: bundle, payload: Self.image(ext))
            let parsed = Self.parsedAttachment(ext: ext)
            var attachments = [Attachment?](repeating: nil, count: 200)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: attachments.count) { index in
                let attachment = Self.attachment(parsed, provider: provider)
                lock.lock()
                defer { lock.unlock() }
                attachments[index] = attachment
            }
            // The set below leaves out attachments that have no source.
            XCTAssertEqual(attachments.filter { $0?.source != nil }.count, 200, ext)
            XCTAssertEqual(
                Set(attachments.compactMap { $0?.source }), ["../in/R.xcresult/0~image.jpeg"], ext
            )
            XCTAssertEqual(
                try FileManager.default.contentsOfDirectory(atPath: bundle.path), ["0~image.jpeg"]
            )
        }
    }

    /// An original already called `.jpeg` is replaced under its own name, so
    /// what is there may be another run's result, not the original.
    func testAJPEGIsNeverDownsizedTwice() throws {
        let bundle = try scratchBundle()
        let provider = try DiskProvider(url: bundle, payload: Self.image("jpeg"))
        let parsed = Self.parsedAttachment(ext: "jpeg")
        let interrupted = InterruptedProvider(base: provider) {
            _ = Self.attachment(parsed, provider: provider)
        }

        let attachment = Self.attachment(parsed, provider: interrupted)

        let data = try Data(contentsOf: linkedFile(attachment, in: bundle))
        XCTAssertEqual(try pixelWidth(of: data), 400 * Self.scale, accuracy: 1)
    }

    /// The modern store leaves a file that is already in the bundle alone, so
    /// a later run finds the first one's result there.
    func testALaterModernRunDoesNotDownsizeAJPEGAgain() throws {
        let bundle = try scratchBundle()
        let payload = try Self.image("jpeg")
        for _ in 0 ..< 2 {
            let store = ModernPayloadStore(
                client: OneAttachmentClient(fileName: "0~image.jpeg", payload: payload),
                bundleURL: bundle,
                faultCollector: FaultCollector()
            )
            let attachment = Self.attachment(Self.parsedAttachment(ext: "jpeg"), provider: store)
            let data = try Data(contentsOf: linkedFile(attachment, in: bundle))
            XCTAssertEqual(try pixelWidth(of: data), 400 * Self.scale, accuracy: 1)
        }
    }

    /// With no way left to get the image, a link to nothing must not pass.
    func testAnImageThatCannotBeRecoveredIsAFault() throws {
        let bundle = try scratchBundle()
        let provider = try DiskProvider(url: bundle, payload: Self.image("png"), hasData: false)
        let interrupted = InterruptedProvider(base: provider) {
            try? FileManager.default.removeItem(at: bundle.appendingPathComponent("0~image.png"))
        }

        let attachment = Self.attachment(Self.parsedAttachment(ext: "png"), provider: interrupted)

        // What `Summary.validate()` turns into `.unresolvedAttachment`, exit 3.
        XCTAssertTrue(attachment.failedToResolve)
        XCTAssertNil(attachment.source)
    }

    /// As before: an image that cannot be resized is linked as it is.
    func testAnUnreadableImageKeepsItsOriginal() throws {
        let bundle = try scratchBundle()
        let payload = Data("not an image".utf8)
        let provider = DiskProvider(url: bundle, payload: payload)

        let attachment = Self.attachment(Self.parsedAttachment(ext: "png"), provider: provider)

        XCTAssertEqual(attachment.source, "../in/R.xcresult/0~image.png")
        XCTAssertEqual(try Data(contentsOf: linkedFile(attachment, in: bundle)), payload)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: bundle.path), ["0~image.png"]
        )
    }

    // MARK: Helpers

    private func run(
        over bundle: URL, backend: ResultBackend, faults: FaultCollector
    ) throws -> (reader: ResultReader, payloads: PayloadProviding) {
        guard backend == .modern else {
            let file = ResultFile(url: bundle, faultCollector: faults)
            return (LegacyResultReader(file: file), file)
        }
        let client = XCResultToolClient(bundleURL: bundle)
        let store = ModernPayloadStore(client: client, bundleURL: bundle, faultCollector: faults)
        return (
            ModernResultReader(client: client, payloadStore: store, faultCollector: faults), store
        )
    }

    /// The file in the bundle that the attachment's link points at.
    private func linkedFile(
        _ attachment: Attachment, in bundle: URL,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> URL {
        guard case let .url(link) = attachment.content else {
            XCTFail("linking mode should produce a link", file: file, line: line)
            throw CocoaError(.fileNoSuchFile)
        }
        let linked = bundle.appendingPathComponent(link.lastPathComponent)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: linked.path),
            "broken link to \(link.lastPathComponent)", file: file, line: line
        )
        return linked
    }

    private func pixelWidth(of data: Data) throws -> CGFloat {
        try CGFloat(XCTUnwrap(NSBitmapImageRep(data: data)).pixelsWide)
    }

    private func scratchBundle() throws -> URL {
        let bundle = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchr-downsize-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: bundle) }
        return bundle
    }

    private static func image(_ ext: String) throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 200,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try XCTUnwrap(
            bitmap.representation(using: ext == "png" ? .png : .jpeg, properties: [:])
        )
    }

    private static func parsedAttachment(ext: String) -> ParsedAttachment {
        ParsedAttachment(
            name: nil,
            filename: "0~image.\(ext)",
            filenameExtension: ext,
            payloadReference: "0~image"
        )
    }

    private static func attachment(
        _ parsed: ParsedAttachment, provider: PayloadProviding, downsize: Bool = true
    ) -> Attachment {
        Attachment(
            attachment: parsed,
            file: provider,
            renderingMode: .linking,
            downsizeImagesEnabled: downsize,
            downsizeScaleFactor: scale
        )
    }

    private static func attachments(in result: ParsedResult) -> [ParsedAttachment] {
        func collect(_ activity: ParsedActivity) -> [ParsedAttachment] {
            activity.attachments + activity.subActivities.flatMap(collect)
        }
        func collect(_ node: ParsedNode) -> [ParsedAttachment] {
            switch node {
            case let .group(group):
                return group.children.flatMap(collect)
            case let .testCase(testCase):
                return testCase.iterations.flatMap(\.activities).flatMap(collect)
            }
        }
        return result.runs.flatMap(\.testables).flatMap(\.groups).flatMap(\.children)
            .flatMap(collect)
    }
}

/// Lets another run happen right after this one has exported a payload.
private struct InterruptedProvider: PayloadProviding {
    let base: PayloadProviding
    let afterExport: () -> Void

    var url: URL {
        base.url
    }

    func exportPayload(reference: String, fileName: String?) -> URL? {
        let link = base.exportPayload(reference: reference, fileName: fileName)
        afterExport()
        return link
    }

    func createdExport(named fileName: String) -> Bool {
        base.createdExport(named: fileName)
    }

    func exportPayloadData(reference: String) -> Data? {
        base.exportPayloadData(reference: reference)
    }

    func exportLogs(reference: String, fileName: String) -> URL? {
        base.exportLogs(reference: reference, fileName: fileName)
    }

    func exportLogsData(reference: String) -> Data? {
        base.exportLogsData(reference: reference)
    }
}

/// Exports one payload into the bundle in one step, as the readers do.
private struct DiskProvider: PayloadProviding {
    let url: URL
    let payload: Data
    var hasData = true
    let bundleExports = BundleExports()

    func exportPayload(reference _: String, fileName: String?) -> URL? {
        guard let fileName else {
            return nil
        }
        let destination = url.appendingPathComponent(fileName)
        bundleExports.willExport(to: destination)
        try? payload.write(to: destination, options: .atomic)
        return URL(fileURLWithPath: "../in/R.xcresult").appendingPathComponent(fileName)
    }

    func createdExport(named fileName: String) -> Bool {
        bundleExports.created(fileName)
    }

    func exportPayloadData(reference _: String) -> Data? {
        hasData ? payload : nil
    }

    func exportLogs(reference _: String, fileName _: String) -> URL? {
        nil
    }

    func exportLogsData(reference _: String) -> Data? {
        nil
    }
}

/// Answers `export attachments` with a single file.
struct OneAttachmentClient: XCResultToolInvoking {
    let fileName: String
    let payload: Data
    let bundleDescription = "one attachment"

    func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: run(arguments))
    }

    func run(_ arguments: [String]) throws -> Data {
        let flag = try XCTUnwrap(arguments.firstIndex(of: "--output-path"))
        let directory = URL(fileURLWithPath: arguments[flag + 1])
        try payload.write(to: directory.appendingPathComponent(fileName))
        try Data(#"[{"attachments":[{"exportedFileName":"\#(fileName)"}]}]"#.utf8)
            .write(to: directory.appendingPathComponent("manifest.json"))
        return Data()
    }
}
