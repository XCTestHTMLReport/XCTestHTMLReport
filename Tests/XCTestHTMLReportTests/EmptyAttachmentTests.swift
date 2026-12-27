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
                in: bundle, payload: .emptied, storedSize: "0", mode: mode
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
    func testAnAttachmentThatLostItsBytesIsAFault() throws {
        for mode in modes {
            for size in ["5", nil] {
                let (attachment, faults) = try legacyAttachment(
                    payload: .emptied, storedSize: size, mode: mode
                )
                XCTAssertEqual(faults, [.payloadExportFailed], "\(mode), size \(size ?? "-")")
                XCTAssertTrue(attachment.failedToResolve, "\(mode), size \(size ?? "-")")
            }
        }
    }

    /// Attachments with the same content share a payload. If they do not agree on
    /// its size, one of them has lost bytes.
    func testAPayloadIsOnlyEmptyIfAllItsAttachmentsSaySo() throws {
        let bundle = try scratchFixture("SanityResults")
        let healthy = ResultFile(url: bundle, faultCollector: FaultCollector())
        let reference = try XCTUnwrap(
            XCTUnwrap(LegacyResultReader(file: healthy).read()).attachments
                .lazy.compactMap(\.payloadReference).first
        )
        try Data().write(to: bundle.appendingPathComponent("Data/data.\(reference)"))

        let cases: [(sizes: [Int?], isEmpty: Bool)] = [
            ([0, 0], true), ([0, 5], false), ([5, 0], false), ([0, nil], false), ([nil, 0], false),
        ]
        for (sizes, isEmpty) in cases {
            let faults = FaultCollector()
            let file = ResultFile(url: bundle, faultCollector: faults)
            sizes.forEach { file.noteSize($0, ofPayload: reference) }

            XCTAssertEqual(file.exportPayloadData(reference: reference) != nil, isEmpty, "\(sizes)")
            XCTAssertEqual(
                faults.faults.map(\.kind), isEmpty ? [] : [.payloadExportFailed], "\(sizes)"
            )
        }
    }

    /// A failed export writes no file, whatever size the bundle states.
    func testAFailedExportIsAFaultForAnEmptyAttachmentToo() throws {
        for mode in modes {
            for size in ["0", "5"] {
                let (attachment, faults) = try legacyAttachment(
                    payload: .removed, storedSize: size, mode: mode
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

    // MARK: - Images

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
}

// MARK: - Support

private extension EmptyAttachmentTests {
    typealias JSON = [String: Any]

    enum Payload {
        case emptied, removed
    }

    /// An attachment of a real bundle as the report draws it, after its payload
    /// and the size stored for it were changed, and what was wrong with it.
    func legacyAttachment(
        in bundle: URL? = nil, payload: Payload, storedSize: String?,
        mode: Summary.RenderingMode
    ) throws -> (attachment: Attachment, faults: [Fault.Kind]) {
        let bundle = try bundle ?? scratchFixture("SanityResults")
        let healthy = ResultFile(url: bundle, faultCollector: FaultCollector())
        let reference = try XCTUnwrap(
            XCTUnwrap(LegacyResultReader(file: healthy).read()).attachments
                .lazy.compactMap(\.payloadReference).first
        )
        let stored = bundle.appendingPathComponent("Data/data.\(reference)")
        switch payload {
        case .emptied: try Data().write(to: stored)
        case .removed: try FileManager.default.removeItem(at: stored)
        }

        let faults = FaultCollector()
        let file = ResultFile(
            url: bundle, faultCollector: faults,
            toolClient: SizeEditingTool(
                client: XCResultToolClient(bundleURL: bundle), reference: reference,
                size: storedSize
            )
        )
        let parsed = try XCTUnwrap(
            XCTUnwrap(LegacyResultReader(file: file).read()).attachments
                .first { $0.payloadReference == reference }
        )
        let attachment = Attachment(
            attachment: parsed, file: file, renderingMode: mode,
            downsizeImagesEnabled: false, downsizeScaleFactor: 0.5
        )
        return (attachment, faults.faults.map(\.kind))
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

    /// The real tool, which states another size for one payload.
    struct SizeEditingTool: XCResultToolInvoking {
        let client: XCResultToolClient
        let reference: String
        /// `nil` leaves the size out.
        let size: String?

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
            object["payloadSize"] = size.map { ["_type": ["_name": "Int"], "_value": $0] }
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
