//
//  AttachmentDownloadTests.swift
//
//  How the report opens attached files. What a browser makes of this markup is
//  checked in `visual/tests/attachments.spec.ts`.
//

import SwiftSoup
import XCTest
@testable import XCTestHTMLReportCore

final class AttachmentDownloadTests: XCTestCase {
    private func attachment(
        name: String?,
        filename: String,
        mode: Summary.RenderingMode = .linking
    ) -> Attachment {
        Attachment(
            attachment: ParsedAttachment(
                name: name,
                filename: filename,
                filenameExtension: (filename as NSString).pathExtension,
                payloadReference: SyntheticResult.textReference
            ),
            file: SyntheticResult.payloads,
            renderingMode: mode,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5
        )
    }

    /// `allow-scripts` and nothing else: any further token gives attached
    /// pages more than running their own scripts.
    func testAttachedPagesOpenInAFrameOfTheirOwn() throws {
        let frame = try SwiftSoup.parse(HTMLTemplates.index).select("iframe#text-attachment")
        XCTAssertEqual(frame.count, 1)
        XCTAssertEqual(try frame.attr("sandbox"), "allow-scripts")
    }

    func testTheDownloadLinkSavesItsFile() throws {
        let link = try SwiftSoup.parse(HTMLTemplates.index).select("#file-attachment a")
        XCTAssertEqual(link.count, 1)
        XCTAssertTrue(link.hasAttr("download"))
    }

    /// The page puts this after the name it shows; the browser tests check
    /// the result.
    func testPreviewsAndLinksCarryTheExtensionOfTheirFile() throws {
        let cases = [
            "0~id==.txt": "txt",
            "0~id==.svg": "svg",
            "0~id==.c++": "c++",
            "0~id==": "",
            // What an unnamed `XCTAttachment(data:)` is exported as.
            "0~id==.data_0_8dde6558-3b99-4954-a0c0-b7144cddba23": "",
        ]
        for (filename, expected) in cases {
            let html = attachment(name: "Name", filename: filename).html
            let button = try SwiftSoup.parse(html).select("button.preview-button")
            XCTAssertTrue(button.hasAttr("data-extension"), filename)
            XCTAssertEqual(try button.attr("data-extension"), expected, filename)
        }
    }

    /// A type the report has no name for used to have no source inline, so its
    /// link pointed at the report itself.
    func testInlineFileOfAnUnknownTypeKeepsItsContents() {
        XCTAssertEqual(
            attachment(name: nil, filename: "0~id==.svg", mode: .inline).source,
            "data:application/octet-stream;base64,"
                + StubPayloadProvider.plainText.base64EncodedString()
        )
    }
}
