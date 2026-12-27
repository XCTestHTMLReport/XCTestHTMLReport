//
//  EmptyAttachmentTests.swift
//
//  A test may attach nothing at all, such as an empty log. The bundle then has
//  a payload of no bytes, which is no fault (#638). Neither the export's exit
//  status nor the empty file it writes says so: `xcresulttool` answers the same
//  for a payload whose bytes were lost. The bundle does.
//

import XCTest
@testable import XCTestHTMLReportCore

final class EmptyAttachmentTests: XCTestCase {
    private let modes = [Summary.RenderingMode.linking, .inline]

    // MARK: - Legacy reader

    func testAnEmptyAttachmentIsNoFault() throws {
        for mode in modes {
            let bundle = try scratchFixture("SanityResults")
            let (attachment, faults) = try legacyAttachment(
                in: bundle, payload: .empty, storedSize: "0", mode: mode
            )

            XCTAssertEqual(faults, [], "\(mode)")
            XCTAssertFalse(attachment.failedToResolve, "\(mode)")
            switch attachment.content {
            case let .data(data):
                XCTAssertEqual(mode, .inline)
                XCTAssertEqual(data, Data())
            case let .url(link):
                XCTAssertEqual(mode, .linking)
                let exported = bundle.appendingPathComponent(link.lastPathComponent)
                XCTAssertEqual(try Data(contentsOf: exported), Data())
            case .none:
                XCTFail("The attachment has no content: \(mode)")
            }
        }
    }

    /// The export succeeds and writes an empty file, as for an empty attachment.
    /// The id still tells, also where the size is wrong or reads as 0.
    func testAnAttachmentThatLostItsBytesIsAFault() throws {
        for mode in modes {
            for size in ["5", nil, "0", "", "nan"] {
                let (attachment, faults) = try legacyAttachment(
                    payload: .emptied, storedSize: size, mode: mode
                )
                XCTAssertTrue(
                    faults.contains(.payloadExportFailed), "\(mode), size \(size ?? "-")"
                )
                XCTAssertTrue(attachment.failedToResolve, "\(mode), size \(size ?? "-")")
            }
        }
    }

    /// The export succeeds and writes what is left (#654). The report shows it.
    func testAnAttachmentThatLostSomeOfItsBytesIsAFault() throws {
        for mode in modes {
            let (attachment, faults) = try legacyAttachment(
                payload: .cut, storedSize: "5", mode: mode
            )
            XCTAssertEqual(faults, [.payloadExportFailed], "\(mode)")
            XCTAssertFalse(attachment.failedToResolve, "\(mode)")
        }
    }

    /// Xcode exports what is in the file, 14 bytes of 23. Nothing is lost.
    func testAnAttachedZstandardFileIsNoFault() throws {
        for mode in modes {
            let (attachment, faults) = try legacyAttachment(
                payload: .zst, storedSize: "23", mode: mode
            )
            XCTAssertEqual(faults, [], "\(mode)")
            XCTAssertFalse(attachment.failedToResolve, "\(mode)")
        }
    }

    /// Such a part can be left in the bundle by an earlier report. It is linked if
    /// the payload cannot be exported any more, which must not hide the loss. A
    /// `.jpeg` may be smaller because `-z` made it, which is no loss.
    func testAPartThatAnEarlierReportLeftIsAFault() throws {
        // Cut too, and `xcresulttool` cannot export it. Without the stored file
        // nothing is reported.
        for (left, name, stored, isCut) in [
            ("he", "0~gone.txt", 7, true), ("he", "0~gone.txt", 0, false),
            ("hello", "0~gone.txt", 7, false), ("he", "0~gone.jpeg", 7, false),
        ] {
            let bundle = try scratchFixture("SanityResults")
            if stored > 0 {
                try zstdFile(of: "hello").prefix(stored)
                    .write(to: bundle.appendingPathComponent("Data/data.0~gone"))
            }
            try Data(left.utf8).write(to: bundle.appendingPathComponent(name))
            let faults = FaultCollector()
            let file = ResultFile(url: bundle, faultCollector: faults)
            file.noteSize(5, ofPayload: "0~gone")

            XCTAssertNotNil(file.exportPayload(reference: "0~gone", fileName: name), name)
            XCTAssertEqual(faults.faults.map(\.kind), isCut ? [.payloadExportFailed] : [], name)
        }
    }

    /// With `-z` another attachment that shares a `.jpeg` payload replaces the
    /// exported file with a smaller image, at any time after it was moved there. The
    /// thread does that all the time, so measuring that file fails here.
    func testAFileThatDownsizingReplacedIsNotTakenForACutOne() throws {
        let bundle = try scratchFixture("TestResults")
        let probe = ResultFile(url: bundle, faultCollector: FaultCollector())
        let attachments = try XCTUnwrap(LegacyResultReader(file: probe).read()).attachments
        let id = try XCTUnwrap(attachments.compactMap(\.payloadReference).first)
        // 31 times "a", stored compressed. The size of an uncompressed one would
        // tell that it is complete, whatever is measured.
        try Data([0x28, 0xB5, 0x2F, 0xFD, 0x20, 31, 31 << 3 | 0b011, 0, 0, 0x61])
            .write(to: bundle.appendingPathComponent("Data/data.\(id)"))
        XCTAssertEqual(probe.exportPayloadData(reference: id)?.count, 31)

        let faults = FaultCollector()
        let file = ResultFile(url: bundle, faultCollector: faults)
        file.noteSize(31, ofPayload: id)
        let destination = bundle.appendingPathComponent("\(id).jpeg")
        let lock = NSLock()
        var isDone = false
        let stopped = expectation(description: "stopped")
        Thread.detachNewThread {
            while lock.withLock({ !isDone }) {
                truncate(destination.path, 2)
            }
            stopped.fulfill()
        }
        for _ in 0 ..< 20 {
            XCTAssertNotNil(file.exportPayload(reference: id, fileName: "\(id).jpeg"))
        }
        lock.withLock { isDone = true }
        wait(for: [stopped], timeout: 120)
        XCTAssertEqual(faults.faults.map(\.detail), [])
    }

    /// Attachments with the same content share a payload. If they do not agree on
    /// its size, one of them has lost bytes.
    func testAPayloadIsOnlyEmptyIfAllItsAttachmentsSaySo() throws {
        let bundle = try scratchFixture("SanityResults")
        let reference = ParsedAttachment.emptyPayloadID
        try addEmptyPayload(to: bundle)

        let cases: [(sizes: [Int?], isEmpty: Bool)] = [
            ([0, 0], true), ([0, 5], false), ([5, 0], false), ([0, nil], false), ([nil, 0], false),
        ]
        for (sizes, isEmpty) in cases {
            let faults = FaultCollector()
            let file = ResultFile(url: bundle, faultCollector: faults)
            for size in sizes {
                file.noteSize(size, ofPayload: reference)
            }

            XCTAssertEqual(file.exportPayloadData(reference: reference) != nil, isEmpty, "\(sizes)")
            XCTAssertEqual(
                faults.faults.map(\.kind), isEmpty ? [] : [.payloadExportFailed], "\(sizes)"
            )
        }
    }

    /// The image is there, so a wrong size must not keep it from being converted.
    /// With `-z`, the conversion of another attachment that shares it would
    /// otherwise delete the file this one links (#647 review).
    func testAnImageWronglyStatedAsEmptyIsConverted() throws {
        for mode in modes {
            for downsize in [false, true] {
                let bundle = try scratchFixture("SanityResults")
                let (attachment, faults) = try legacyAttachment(
                    in: bundle, payload: .heic, storedSize: "0", mode: mode, downsize: downsize
                )
                XCTAssertEqual(faults, [], "\(mode), downsize: \(downsize)")
                XCTAssertEqual(attachment.type, .jpeg, "\(mode), downsize: \(downsize)")
                if case let .url(link) = attachment.content {
                    XCTAssertEqual(link.pathExtension, "jpeg")
                    XCTAssertTrue(FileManager.default.fileExists(
                        atPath: bundle.appendingPathComponent(link.lastPathComponent).path
                    ))
                }
            }
        }
    }

    /// A failed export writes no file, whatever size the bundle states.
    func testAFailedExportIsAFaultForAnEmptyAttachmentToo() throws {
        for mode in modes {
            for size in ["0", "5"] {
                let (attachment, faults) = try legacyAttachment(
                    payload: .missing, storedSize: size, mode: mode
                )
                XCTAssertEqual(faults, [.payloadExportFailed], "\(mode), size \(size)")
                XCTAssertTrue(attachment.failedToResolve, "\(mode), size \(size)")
            }
        }
    }

    // MARK: - Modern reader

    /// The modern documents hold no size, but the id tells.
    func testTheModernReaderKnowsAnEmptyAttachmentByItsPayloadID() throws {
        // As Xcode 27.1 wrote them for `Data()` and for `hello`.
        let empty = "0~eGoC90IBWQPGxv2FJVLScpEvR0DhWEdhiobiF_cfVBnSXhAxr-5YUxOJZESTTrBLkDpoWxRI"
            + "t1XVb3Aa_pvizg=="
        let hello = "0~5M-jmj03vjHFlgnoB5cHmcqmihm_qhUTXxZQheAdQaZboeGxRq62vQCStJ6sIUwQPM-jo2WV"
            + "S7vlL3Sis2IMlA=="

        let attachments = try modernAttachments(payloadIDs: [empty, hello])

        XCTAssertEqual(attachments.map(\.isEmpty), [true, false])
    }

    /// Xcode exports an empty file for an attachment that lost its bytes, as for
    /// an empty one. Each attachment that shares the payload is affected (#654).
    func testTheModernReaderReportsAnAttachmentThatLostItsBytes() throws {
        for mode in modes {
            let bundle = try scratchFixture("TestResults")
            let healthy = try modernAttachments(in: bundle, mode: mode)
            XCTAssertEqual(healthy.faults, [], "\(mode)")
            // Named after its payload.
            let lost = try XCTUnwrap(healthy.attachments.first { $0.type == .html }).filename
            try replacePayload(of: lost, in: bundle, with: Data())
            try? FileManager.default.removeItem(at: bundle.appendingPathComponent(lost))

            let damaged = try modernAttachments(in: bundle, mode: mode)

            let count = healthy.attachments.filter { $0.filename == lost }.count
            XCTAssertEqual(
                damaged.faults, Array(repeating: .payloadExportFailed, count: count), "\(mode)"
            )
            for attachment in damaged.attachments {
                XCTAssertEqual(attachment.failedToResolve, attachment.filename == lost, "\(mode)")
            }
        }
    }

    /// Xcode exports what is in the file, which is nothing here.
    func testTheModernReaderAcceptsAZstandardFileOfNothing() throws {
        for mode in modes {
            let bundle = try scratchFixture("TestResults")
            let healthy = try modernAttachments(in: bundle, mode: .inline)
            let html = try XCTUnwrap(healthy.attachments.first { $0.type == .html }).filename
            try replacePayload(of: html, in: bundle, with: zstdFile(of: ""))

            let read = try modernAttachments(in: bundle, mode: mode)

            XCTAssertEqual(read.faults, [], "\(mode)")
            XCTAssertFalse(read.attachments.contains(where: \.failedToResolve), "\(mode)")
            // The replaced one is really exported as nothing.
            let attachment = try XCTUnwrap(read.attachments.first { $0.filename == html })
            switch attachment.content {
            case let .data(data):
                XCTAssertEqual(data, Data())
            case let .url(link):
                let exported = bundle.appendingPathComponent(link.lastPathComponent)
                XCTAssertEqual(try Data(contentsOf: exported), Data())
            case .none:
                XCTFail("The attachment has no content")
            }
        }
    }

    /// Only an empty file whose payload had bytes is a loss. Without an id, as
    /// for an attachment nobody noted, nothing says so.
    func testTheModernStoreAsksThePayloadIDAboutAnEmptyFile() {
        let compressed = "0~dvXVJ2zzGOGW8kuYZHkyMCIVSklFfzFayvttIzE24eBEw7Svihv4n6Lg5as4cbdWsky"
            + "AlmU8U4OXEszRGGirHA=="
        let cases: [(id: String?, content: String, isLost: Bool)] = [
            (ParsedAttachment.emptyPayloadID, "", false), (compressed, "", false),
            (nil, "", false), ("0~other", "", true), ("0~other", "x", false),
        ]
        for (id, content, isLost) in cases {
            let faults = FaultCollector()
            let store = ModernPayloadStore(
                client: ExportingClient(content: Data(content.utf8)),
                bundleURL: URL(fileURLWithPath: "/nonexistent/R.xcresult"), faultCollector: faults
            )
            defer { store.removeTemporaryFiles() }
            if let id {
                store.notePayloadID(id, uuid: "a")
            }
            let context = "\(id ?? "no id"), \"\(content)\""
            XCTAssertEqual(
                store.exportPayloadData(reference: "a"), isLost ? nil : Data(content.utf8), context
            )
            XCTAssertEqual(
                faults.faults.map(\.kind), isLost ? [.payloadExportFailed] : [], context
            )
        }
    }
}

// MARK: - Images

extension EmptyAttachmentTests {
    /// There is nothing to convert or to downsize.
    func testAnEmptyImageIsNoFailedConversion() {
        for mode in modes {
            for ext in ["heic", "png"] {
                for downsize in [false, true] {
                    let context = "\(mode), \(ext), downsize: \(downsize)"
                    let attachment = Attachment(
                        attachment: ParsedAttachment(
                            name: nil, filename: "empty.\(ext)", filenameExtension: ext,
                            payloadReference: "empty", isEmpty: true
                        ),
                        file: EmptyPayloadProvider(),
                        renderingMode: mode,
                        downsizeImagesEnabled: downsize,
                        downsizeScaleFactor: 0.5
                    )
                    XCTAssertFalse(attachment.imageConversionFailed, context)
                    XCTAssertFalse(attachment.failedToResolve, context)
                    XCTAssertFalse(attachment.replacesOriginal, context)
                }
            }
        }
    }

    /// A browser would draw an image of no bytes as a broken one (#653).
    func testAnEmptyImageIsARowWithoutAPreview() {
        for mode in modes {
            for (ext, label) in [
                ("png", "Screenshot"), ("jpg", "Screenshot"), ("jpeg", "Screenshot"),
                ("heic", "Screenshot"), ("gif", "Image"),
            ] {
                for downsize in [false, true] {
                    let context = "\(mode), \(ext), downsize: \(downsize)"
                    let step = step(
                        attaching: [
                            emptyAttachment(ext), emptyAttachment(ext, name: "<Home>"),
                        ],
                        file: EmptyPayloadProvider(), mode: mode, downsize: downsize
                    )
                    XCTAssertNil(TestScreenshotFlow(activities: [step]), context)
                    XCTAssertTrue(step.html.contains(">\(label) (empty)</span>"), context)
                    XCTAssertTrue(step.html.contains(">&lt;Home&gt; (empty)</span>"), context)
                    XCTAssertFalse(step.html.contains("<img"), context)
                    XCTAssertFalse(step.html.contains("preview-button"), context)
                }
            }
        }
    }

    /// The other images of the test stay in the strip.
    func testOnlyTheEmptyImageIsLeftOutOfTheStrip() throws {
        let step = step(
            attaching: [SyntheticResult.pngAttachment(), emptyAttachment("png")],
            file: SyntheticResult.payloads(addingEmpty: "empty"), mode: .inline, downsize: false
        )
        let flow = try XCTUnwrap(TestScreenshotFlow(activities: [step]))
        XCTAssertEqual(flow.screenshots.map(\.attachment.filename), ["screenshot.png"])
        XCTAssertEqual(flow.screenshotsTail.map(\.attachment.filename), ["screenshot.png"])
    }

    /// An image that lost its bytes, or that could not be exported, is a fault.
    func testALostImageIsNotCalledEmpty() throws {
        for mode in modes {
            for payload in [Payload.emptied, .missing] {
                let (attachment, faults) = try legacyAttachment(
                    payload: payload, storedSize: "0", filename: "image.png", mode: mode
                )
                XCTAssertTrue(faults.contains(.payloadExportFailed), "\(mode), \(payload)")
                XCTAssertFalse(attachment.html.contains("(empty)"), "\(mode), \(payload)")
            }
            let (attachment, faults) = try legacyAttachment(
                payload: .empty, storedSize: "0", filename: "image.png", mode: mode
            )
            XCTAssertEqual(faults, [], "\(mode)")
            XCTAssertTrue(attachment.html.contains("Screenshot (empty)"), "\(mode)")
        }
    }

    /// Other files are offered as before.
    func testAnEmptyFileKeepsItsPreview() {
        for ext in ["txt", "mp4", "zip"] {
            let step = step(
                attaching: [emptyAttachment(ext)],
                file: EmptyPayloadProvider(), mode: .linking, downsize: false
            )
            XCTAssertTrue(step.html.contains("preview-button"), ext)
            XCTAssertFalse(step.html.contains("(empty)"), ext)
        }
    }
}

// MARK: - Support

private extension EmptyAttachmentTests {
    typealias JSON = [String: Any]

    func emptyAttachment(_ ext: String, name: String? = nil) -> ParsedAttachment {
        ParsedAttachment(
            name: name, filename: "empty.\(ext)", filenameExtension: ext,
            payloadReference: "empty", isEmpty: true
        )
    }

    func step(
        attaching attachments: [ParsedAttachment], file: PayloadProviding,
        mode: Summary.RenderingMode, downsize: Bool
    ) -> Activity {
        Activity(
            activity: SyntheticResult.activity(title: "step", attachments: attachments),
            identifierPath: .root, file: file, renderingMode: mode,
            downsizeImagesEnabled: downsize, downsizeScaleFactor: 0.5
        )
    }

    enum Payload {
        /// The payload of an attachment without bytes, with its own id.
        case empty
        /// The same id, but no such payload in the bundle.
        case missing
        /// The bytes are lost and the id remains.
        case emptied
        /// Two bytes are left, and the id remains.
        case cut
        /// A HEIC image.
        case heic
        /// An attached `.zst` file, which is exported decompressed.
        case zst
    }

    /// A `.zst` file with up to 31 bytes: a header, then one uncompressed block.
    func zstdFile(of content: String) -> Data {
        let content = Data(content.utf8)
        return Data([0x28, 0xB5, 0x2F, 0xFD, 0x20, UInt8(content.count)])
            + Data([UInt8(content.count << 3 | 1), 0, 0]) + content
    }

    /// `filename` is that of the exported file, which is named after the payload.
    func replacePayload(of filename: String, in bundle: URL, with data: Data) throws {
        let id = (filename as NSString).deletingPathExtension
        let stored = bundle.appendingPathComponent("Data/data.\(id)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: stored.path))
        try data.write(to: stored)
    }

    /// What Xcode 27.1 stores for `Data()`.
    func addEmptyPayload(to bundle: URL) throws {
        let data = bundle.appendingPathComponent("Data")
        let id = ParsedAttachment.emptyPayloadID
        try Data().write(to: data.appendingPathComponent("data.\(id)"))
        try Data([0]).write(to: data.appendingPathComponent("refs.\(id)"))
    }

    /// An attachment of a real bundle as the report draws it, after its payload
    /// and the size stored for it were changed, and what was wrong with it.
    func legacyAttachment(
        in bundle: URL? = nil, payload: Payload, storedSize: String?, filename: String? = nil,
        mode: Summary.RenderingMode, downsize: Bool = false
    ) throws -> (attachment: Attachment, faults: [Fault.Kind]) {
        let bundle = try bundle ?? scratchFixture("SanityResults")
        let healthy = ResultFile(url: bundle, faultCollector: FaultCollector())
        let reference = try XCTUnwrap(
            XCTUnwrap(LegacyResultReader(file: healthy).read()).attachments
                .lazy.compactMap(\.payloadReference).first
        )
        let stored = bundle.appendingPathComponent("Data/data.\(reference)")
        var edit = AttachmentEdit(size: storedSize, filename: filename)
        switch payload {
        case .empty:
            edit.id = ParsedAttachment.emptyPayloadID
            try addEmptyPayload(to: bundle)
        case .missing:
            edit.id = ParsedAttachment.emptyPayloadID
        case .emptied:
            try Data().write(to: stored)
        case .cut:
            try Data("he".utf8).write(to: stored)
        case .zst:
            try zstdFile(of: "fourteen bytes").write(to: stored)
        case .heic:
            edit.filename = "image.heic"
            try HEICConversionTests.rotatedHEIC.write(to: stored)
        }

        let faults = FaultCollector()
        let file = ResultFile(
            url: bundle, faultCollector: faults,
            toolClient: AttachmentEditingTool(
                client: XCResultToolClient(bundleURL: bundle), reference: reference, edit: edit
            )
        )
        let parsed = try XCTUnwrap(
            XCTUnwrap(LegacyResultReader(file: file).read()).attachments
                .first { $0.payloadReference == edit.id ?? reference }
        )
        let attachment = Attachment(
            attachment: parsed, file: file, renderingMode: mode,
            downsizeImagesEnabled: downsize, downsizeScaleFactor: 0.5
        )
        return (attachment, faults.faults.map(\.kind))
    }

    /// The attachments of a real bundle as the report draws them.
    func modernAttachments(
        in bundle: URL, mode: Summary.RenderingMode
    ) throws -> (attachments: [Attachment], faults: [Fault.Kind]) {
        let faults = FaultCollector()
        let client = XCResultToolClient(bundleURL: bundle)
        let store = ModernPayloadStore(client: client, bundleURL: bundle, faultCollector: faults)
        defer { store.removeTemporaryFiles() }
        let reader = ModernResultReader(client: client, payloadStore: store, faultCollector: faults)
        let attachments = try XCTUnwrap(reader.read()).attachments.map {
            Attachment(
                attachment: $0, file: store, renderingMode: mode,
                downsizeImagesEnabled: false, downsizeScaleFactor: 0.5
            )
        }
        return (attachments, faults.faults.map(\.kind))
    }

    func modernAttachments(payloadIDs: [String]) throws -> [ParsedAttachment] {
        func node(_ type: String, _ children: [JSON]) -> JSON {
            ["nodeType": type, "name": type, "children": children, "result": "Passed"]
        }
        let test = node("Test Case", []).merging(["nodeIdentifier": "S/t()"]) { $1 }
        let bundle = node("Unit test bundle", [node("Test Suite", [test])])
        let client = CraftedClient(
            tests: ["devices": [["deviceId": "D"]], "testNodes": [node("Test Plan", [bundle])]],
            activities: ["testRuns": [["activities": [[
                "title": "step", "startTime": 1, "activityType": "userCreated",
                "attachments": payloadIDs.map {
                    ["uuid": $0, "payloadId": $0, "name": "a.txt", "timestamp": 1]
                },
            ]]]]]
        )
        let reader = ModernResultReader(
            client: client, payloadStore: nil, faultCollector: FaultCollector()
        )
        return try XCTUnwrap(reader.read()).attachments
    }

    struct AttachmentEdit {
        /// `nil` leaves the size out.
        let size: String?
        /// `nil` keeps what is stored, here and below.
        var id: String?
        var filename: String?
    }

    /// The real tool, which describes the attachments of one payload otherwise.
    struct AttachmentEditingTool: XCResultToolInvoking {
        let client: XCResultToolClient
        let reference: String
        let edit: AttachmentEdit

        var bundleDescription: String {
            client.bundleDescription
        }

        func runUnversioned(_ arguments: [String]) throws -> Data {
            let answer = try client.runUnversioned(arguments)
            return try JSONSerialization.data(
                withJSONObject: edited(JSONSerialization.jsonObject(with: answer))
            )
        }

        func run(_ arguments: [String]) throws -> Data {
            try client.run(arguments)
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try client.json(arguments, as: type)
        }

        private func edited(_ value: Any) -> Any {
            if let array = value as? [Any] {
                return array.map(edited)
            }
            guard var object = value as? JSON else {
                return value
            }
            let id = ((object["payloadRef"] as? JSON)?["id"] as? JSON)?["_value"] as? String
            guard id == reference else {
                return object.mapValues(edited)
            }
            func stored(_ type: String, _ value: String) -> JSON {
                ["_type": ["_name": type], "_value": value]
            }
            object["payloadSize"] = edit.size.map { stored("Int", $0) }
            if let id = edit.id {
                object["payloadRef"] = ["_type": ["_name": "Reference"], "id": stored("String", id)]
            }
            if let filename = edit.filename {
                object["filename"] = stored("String", filename)
            }
            return object
        }
    }

    struct CraftedClient: XCResultToolInvoking {
        let tests: JSON
        let activities: JSON

        var bundleDescription: String {
            "Crafted.xcresult"
        }

        func run(_ arguments: [String]) throws -> Data {
            if arguments.contains("summary") {
                return Data(#"{"totalTestCount": 1}"#.utf8)
            }
            return try JSONSerialization.data(
                withJSONObject: arguments.contains("activities") ? activities : tests
            )
        }

        func run(_ arguments: [String], schemaVersion _: String) throws -> Data {
            try run(arguments)
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: run(arguments))
        }
    }

    /// Exports one attachment, `a`.
    struct ExportingClient: XCResultToolInvoking {
        let content: Data

        var bundleDescription: String {
            "Exporting.xcresult"
        }

        func run(_ arguments: [String]) throws -> Data {
            let path = try XCTUnwrap(arguments.last)
            let directory = URL(fileURLWithPath: path)
            try content.write(to: directory.appendingPathComponent("a.txt"))
            try Data(#"[{"attachments": [{"exportedFileName": "a.txt"}]}]"#.utf8)
                .write(to: directory.appendingPathComponent("manifest.json"))
            return Data()
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: run(arguments))
        }
    }

    /// Exports an empty file, which is in no bundle.
    struct EmptyPayloadProvider: PayloadProviding {
        let url = URL(fileURLWithPath: "/nonexistent/R.xcresult")

        func exportPayload(reference _: String, fileName: String?) -> URL? {
            fileName.map { URL(fileURLWithPath: "R.xcresult").appendingPathComponent($0) }
        }

        func exportPayloadData(reference _: String) -> Data? {
            Data()
        }

        func createdExport(named _: String) -> Bool {
            true
        }

        func exportLogs(reference _: String, fileName _: String) -> URL? {
            nil
        }

        func exportLogsData(reference _: String) -> Data? {
            nil
        }
    }
}

private extension ParsedResult {
    /// Those of all steps of all tests.
    var attachments: [ParsedAttachment] {
        func all(_ steps: [ParsedActivity]) -> [ParsedAttachment] {
            steps.flatMap { $0.attachments + all($0.subActivities) }
        }
        return runs.flatMap(\.testables).flatMap(\.groups).flatMap(\.allTestCases)
            .flatMap(\.iterations).flatMap { all($0.activities) }
    }
}
