import Cocoa
import ImageIO
import XCTest
@testable import XCTestHTMLReportCore

/// #322: HEIC images were converted to a format browsers show only under `-z`.
/// They are now always converted, at full size, in both rendering modes.
final class HEICConversionTests: XCTestCase {
    private static let reference = "0~heic"

    // MARK: Conversion

    func testInlineHEICBecomesFullSizeJPEG() throws {
        let attachment = try makeAttachment(Self.rotatedHEIC, mode: .inline)

        guard case let .data(data) = attachment.content else {
            return XCTFail("inline rendering should produce data")
        }
        try assertRotatedJPEG(data)
        XCTAssertEqual(attachment.source?.hasPrefix("data:image/jpeg;base64,"), true)
        XCTAssertFalse(attachment.imageConversionFailed)
    }

    func testLinkedHEICBecomesFullSizeJPEGAndKeepsTheOriginal() throws {
        let bundle = try scratchBundle()
        let attachment = try makeAttachment(Self.rotatedHEIC, mode: .linking, bundle: bundle)

        // The link keeps the prefix the provider gave it (#538).
        XCTAssertEqual(attachment.source, "../in/R.xcresult/0~heic.jpeg")
        try assertRotatedJPEG(Data(contentsOf: bundle.appendingPathComponent("0~heic.jpeg")))
        // `report.json` names this file.
        XCTAssertEqual(
            try Data(contentsOf: bundle.appendingPathComponent("0~heic.heic")), Self.rotatedHEIC
        )
        XCTAssertEqual(attachment.htmlTemplate, HTMLTemplates.screenshot)
    }

    func testDownsizingScalesTheConvertedImage() throws {
        let bundle = try scratchBundle()
        let linked = try makeAttachment(
            Self.rotatedHEIC, mode: .linking, bundle: bundle, downsize: true
        )
        XCTAssertEqual(linked.source, "../in/R.xcresult/0~heic.jpeg")
        let inline = try makeAttachment(Self.rotatedHEIC, mode: .inline, downsize: true)
        guard case let .data(inlineData) = inline.content else {
            return XCTFail("inline rendering should produce data")
        }

        let linkedData = try Data(contentsOf: bundle.appendingPathComponent("0~heic.jpeg"))
        for data in [linkedData, inlineData] {
            let size = try XCTUnwrap(NSImage(data: data)).size
            // Upright size 40x60, halved.
            XCTAssertEqual(size.width, 20, accuracy: 1)
            XCTAssertEqual(size.height, 30, accuracy: 1)
        }
    }

    /// ImageIO turns transparent pixels black when it writes a JPEG.
    func testTransparentPixelsBecomeWhite() throws {
        let jpeg = try jpegData(fromHEIC: Self.transparentHEIC)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: jpeg))
        let color = try XCTUnwrap(
            bitmap.colorAt(x: bitmap.pixelsWide - 3, y: 3)?.usingColorSpace(.sRGB)
        )
        for component in [color.redComponent, color.greenComponent, color.blueComponent] {
            XCTAssertEqual(component, 1, accuracy: 0.05)
        }
    }

    /// Retried tests share payloads, and attachments are built concurrently.
    func testAttachmentsSharingAPayloadAllConvert() throws {
        let bundle = try scratchBundle()
        for downsize in [false, true] {
            let provider = DiskPayloadProvider(url: bundle, payload: Self.rotatedHEIC)
            let lock = NSLock()
            var failures = 0
            DispatchQueue.concurrentPerform(iterations: 32) { _ in
                let attachment = Self.attachment(
                    provider: provider, ext: "heic", mode: .linking, downsize: downsize
                )
                lock.lock()
                defer { lock.unlock() }
                failures += attachment.imageConversionFailed ? 1 : 0
            }
            XCTAssertEqual(failures, 0, "downsize: \(downsize)")
            let jpeg = try Data(contentsOf: bundle.appendingPathComponent("0~heic.jpeg"))
            // Never downsized twice.
            XCTAssertEqual(
                try XCTUnwrap(NSImage(data: jpeg)).size.width, downsize ? 20 : 40, accuracy: 1
            )
        }
    }

    /// `report.json` names the original, so `-d` has to leave it there.
    func testDeletingUnattachedFilesKeepsTheOriginal() throws {
        let bundle = try scratchBundle()
        let summary = Summary(
            parsedRuns: [Self.parsedRun],
            payloads: DiskPayloadProvider(url: bundle, payload: Self.rotatedHEIC),
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["R"]
        )
        try Self.rotatedHEIC.write(to: bundle.appendingPathComponent("0~stale.heic"))

        summary.deleteUnattachedFiles()

        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: bundle.path).sorted(),
            ["0~heic.heic", "0~heic.jpeg"]
        )
    }

    // MARK: Failure

    /// The second payload is cut short: ImageIO reports success for it while
    /// writing a JPEG that holds no image.
    func testUnconvertibleHEICKeepsTheOriginalAndIsAFault() throws {
        for payload in [Data("not an image".utf8), Self.rotatedHEIC.dropLast(40)] {
            for mode in [Summary.RenderingMode.linking, .inline] {
                for downsize in [false, true] {
                    try assertKeptAndReported(Data(payload), mode: mode, downsize: downsize)
                }
            }
        }
    }

    private func assertKeptAndReported(
        _ payload: Data, mode: Summary.RenderingMode, downsize: Bool
    ) throws {
        let context = "\(payload.count) bytes, \(mode), downsize: \(downsize)"
        let bundle = try scratchBundle()
        let summary = Summary(
            parsedRuns: [Self.parsedRun],
            payloads: DiskPayloadProvider(url: bundle, payload: payload),
            renderingMode: mode,
            downsizeImagesEnabled: downsize,
            downsizeScaleFactor: 0.5,
            bundleNames: ["R"]
        )
        summary.validate()
        summary.validate()

        let conversions = summary.faults.filter { $0.kind == .imageConversionFailed }
        XCTAssertEqual(conversions.count, 1, context)
        XCTAssertEqual(conversions.first?.detail.hasPrefix("0~heic.heic "), true, context)
        XCTAssertFalse(summary.faults.contains { $0.kind == .unresolvedAttachment }, context)

        let source: String
        switch mode {
        case .linking:
            source = "../in/R.xcresult/0~heic.heic"
            XCTAssertEqual(
                try Data(contentsOf: bundle.appendingPathComponent("0~heic.heic")),
                payload, context
            )
            XCTAssertFalse(FileManager.default.fileExists(
                atPath: bundle.appendingPathComponent("0~heic.jpeg").path
            ), context)
        case .inline:
            source = "data:image/heic;base64,\(payload.base64EncodedString())"
        }
        let html = summary.generatedHtmlReport()
        XCTAssertTrue(
            html.contains("class=\"file-attachment-link\" href=\"\(source)\""),
            "the original is not offered as a download: \(context)"
        )
        XCTAssertFalse(html.contains("src=\"\(source)\""), context)
    }

    // MARK: Other images

    func testOtherImagesAreUntouchedWithoutDownsizing() throws {
        let png = StubPayloadProvider.onePixelPNG
        let bundle = try scratchBundle()

        let linked = try makeAttachment(png, ext: "png", mode: .linking, bundle: bundle)
        XCTAssertEqual(linked.source, "../in/R.xcresult/0~heic.png")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: bundle.path), [
            "0~heic.png",
        ])
        XCTAssertEqual(try Data(contentsOf: bundle.appendingPathComponent("0~heic.png")), png)

        let inline = try makeAttachment(png, ext: "png", mode: .inline)
        XCTAssertEqual(inline.source, "data:image/png;base64,\(png.base64EncodedString())")
    }

    // MARK: Helpers

    /// 60x40 pixels stored, shown as 40x60: the orientation has to survive.
    private func assertRotatedJPEG(
        _ data: Data, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(
            CGImageSourceGetType(source) as String?,
            "public.jpeg",
            file: file,
            line: line
        )
        let properties = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        )
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 60, file: file, line: line)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 40, file: file, line: line)
        XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int, 6, file: file, line: line)
    }

    private func scratchBundle() throws -> URL {
        let bundle = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchr-heic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: bundle) }
        return bundle
    }

    private func makeAttachment(
        _ payload: Data,
        ext: String = "heic",
        mode: Summary.RenderingMode,
        bundle: URL? = nil,
        downsize: Bool = false
    ) throws -> Attachment {
        let provider = try DiskPayloadProvider(url: bundle ?? scratchBundle(), payload: payload)
        return Self.attachment(provider: provider, ext: ext, mode: mode, downsize: downsize)
    }

    private static func parsedAttachment(ext: String) -> ParsedAttachment {
        ParsedAttachment(
            name: nil,
            filename: ParsedAttachment.exportFileName(
                payloadId: reference, filenameExtension: ext
            ),
            filenameExtension: ext,
            payloadReference: reference
        )
    }

    private static func attachment(
        provider: PayloadProviding, ext: String, mode: Summary.RenderingMode, downsize: Bool
    ) -> Attachment {
        Attachment(
            attachment: parsedAttachment(ext: ext),
            file: provider,
            renderingMode: mode,
            downsizeImagesEnabled: downsize,
            downsizeScaleFactor: 0.5
        )
    }

    /// One passing test holding one HEIC attachment.
    private static var parsedRun: ParsedRun {
        let activity = SyntheticResult.activity(
            title: "Screens", attachments: [parsedAttachment(ext: "heic")]
        )
        let testCase = SyntheticResult.testCase(name: "testShot()", iterations: [
            SyntheticResult.iteration(number: nil, status: .passed, activities: [activity]),
        ])
        return ParsedRun(
            destination: SyntheticResult.parsedRun.destination,
            logReference: nil,
            testables: [ParsedTestable(targetName: "Tests", groups: [
                ParsedGroup(
                    name: "Suite", identifier: "Suite", duration: 1,
                    children: [.testCase(testCase)]
                ),
            ])]
        )
    }
}

extension HEICConversionTests {
    // Constants rather than encoded here, so the tests need only a HEIC decoder.

    /// 60x40 pixels with EXIF orientation 6.
    static let rotatedHEIC = Data(base64Encoded: """
    AAAAJGZ0eXBoZWljAAAAAG1pZjFNaVBybWlhZk1pSEJoZWljAAAD1G1ldGEAAAAAAAAAIWhkbHIA
    AAAAAAAAAHBpY3QAAAAAAAAAAAAAAAAAAAAAJGRpbmYAAAAcZHJlZgAAAAAAAAABAAAADHVybCAA
    AAABAAAADnBpdG0AAAAAAAEAAAA4aWluZgAAAAAAAgAAABVpbmZlAgAAAAABAABodmMxAAAAABVp
    bmZlAgAAAQACAABFeGlmAAAAABppcmVmAAAAAAAAAA5jZHNjAAIAAQABAAAC92lwcnAAAALWaXBj
    bwAAAiRjb2xycHJvZgAAAhhhcHBsBAAAAG1udHJSR0IgWFlaIAfmAAEAAQAAAAAAAGFjc3BBUFBM
    AAAAAEFQUEwAAAAAAAAAAAAAAAAAAAAAAAD21gABAAAAANMtYXBwbAAAAAAAAAAAAAAAAAAAAAAA
    AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACmRlc2MAAAD8AAAAMGNwcnQAAAEsAAAAUHd0
    cHQAAAF8AAAAFHJYWVoAAAGQAAAAFGdYWVoAAAGkAAAAFGJYWVoAAAG4AAAAFHJUUkMAAAHMAAAA
    IGNoYWQAAAHsAAAALGJUUkMAAAHMAAAAIGdUUkMAAAHMAAAAIG1sdWMAAAAAAAAAAQAAAAxlblVT
    AAAAFAAAABwARABpAHMAcABsAGEAeQAgAFAAM21sdWMAAAAAAAAAAQAAAAxlblVTAAAANAAAABwA
    QwBvAHAAeQByAGkAZwBoAHQAIABBAHAAcABsAGUAIABJAG4AYwAuACwAIAAyADAAMgAyWFlaIAAA
    AAAAAPbVAAEAAAAA0yxYWVogAAAAAAAAg98AAD2/////u1hZWiAAAAAAAABKvwAAsTcAAAq5WFla
    IAAAAAAAACg4AAARCwAAyLlwYXJhAAAAAAADAAAAAmZmAADypwAADVkAABPQAAAKW3NmMzIAAAAA
    AAEMQgAABd7///MmAAAHkwAA/ZD///ui///9owAAA9wAAMBuAAAADGNsbGkAywBAAAAAFGlzcGUA
    AAAAAAAAPAAAACgAAAAJaXJvdAMAAAAQcGl4aQAAAAADCAgIAAAAcWh2Y0MBA3AAAACwAAAAAAAe
    8AD8/fj4AAALA6AAAQAXQAEMAf//A3AAAAMAsAAAAwAAAwAecCShAAEAI0IBAQNwAAADALAAAAMA
    AAMAHqAUIEHBnG4h7kWVTcCAgYAgogABAAlEAcBhcshEU2QAAAAZaXBtYQAAAAAAAAABAAEGgQID
    BYaEAAAALGlsb2MAAAAARAAAAgABAAAAAQAABCwAAADDAAIAAAABAAAECAAAACQAAAABbWRhdAAA
    AAAAAAD3AAAABkV4aWYAAE1NACoAAAAIAAEBEgADAAAAAQAGAAAAAAAAAAAAvygBr6P3gCq0//3H
    /oOsgP/ChvJZsyvncsIC7S6FmpMHaWT//utdpN3ZZyGDp+cIr92KS5c15tB7I3o2Nem4b/UWlVpj
    tjKa0n97IvjfbE5VTNm0NbMchEPzX5LdsblX3NK3gn0IvQuiqsGGAwyQJOszkAq5fmkqR1yy5jAm
    qCm5Zyu2n6F8gQKh/1jEKdgELprtXXutmsRPZNU3H2UsQsKslFzLqu7E/C/1H9cRZq6chMTZSYeO
    m+Y18xKin0o0
    """, options: .ignoreUnknownCharacters)!

    /// 60x40 pixels, transparent except for one opaque red quarter.
    static let transparentHEIC = Data(base64Encoded: """
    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
    aAaya9cKSWIO2SSey66A
    """, options: .ignoreUnknownCharacters)!
}

/// Exports one payload to disk the way both readers do: into the bundle under
/// the given name, replacing what is there, and linked through a prefix.
private struct DiskPayloadProvider: PayloadProviding {
    let url: URL
    let payload: Data
    private let bundleExports = BundleExports()

    func exportPayload(reference: String, fileName: String?) -> URL? {
        let name = fileName ?? reference
        let destination = url.appendingPathComponent(name)
        bundleExports.willExport(to: destination)
        try? FileManager.default.removeItem(at: destination)
        try? payload.write(to: destination)
        return URL(fileURLWithPath: "../in/R.xcresult").appendingPathComponent(name)
    }

    func createdExport(named fileName: String) -> Bool {
        bundleExports.created(fileName)
    }

    func exportPayloadData(reference _: String) -> Data? {
        payload
    }

    func exportLogs(reference _: String, fileName _: String) -> URL? {
        nil
    }

    func exportLogsData(reference _: String) -> Data? {
        nil
    }
}
