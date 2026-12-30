//
//  LeftOutAttachmentTests.swift
//
//  `xcresulttool export attachments` leaves out the attachments of an expected
//  failure, while the activities still list them. That is no fault (#614). An
//  attachment that is missing for any other reason still is one.
//
//  Nor does it export the "Complete Issue Description.txt" that Xcode itself adds to
//  an issue, such as an uncaught `NSException` or a long runtime warning, under the
//  id it is listed with (#633).
//
//  The crafted documents have the shape Xcode 27.1 gave macOS unit tests that
//  recorded an `XCTIssue` with an attachment inside `XCTExpectFailure`, and that
//  raised an `NSException`.
//

import XCTest
@testable import XCTestHTMLReportCore

final class LeftOutAttachmentTests: XCTestCase {
    func testAnExpectedFailureWithoutAReasonIsNoFault() throws {
        let read = try read(
            [message("F.swift:9: boom")], [run([known("Expected failure", "x")])],
            result: "Expected Failure"
        )

        XCTAssertEqual(read.faults, [])
        XCTAssertEqual(read.rows, [])
    }

    /// Without its attachment, the row is known for that of the expected
    /// failure, and the report hides it as the legacy reader does.
    func testAnExpectedFailureBesideARealOneIsNoFault() throws {
        for hasNewerSchema in [true, false] {
            let read = try read(
                [message("real", line: 7), knownIssue("known")],
                [run([known("known", "x"), failure("real", "real")])],
                exported: ["real"], hasNewerSchema: hasNewerSchema
            )

            XCTAssertEqual(read.faults, [])
            XCTAssertEqual(read.rows, ["F.swift:7: real [real]"])
        }
    }

    func testAnExpectedFailureInAStepIsNoFault() throws {
        let step: JSON = [
            "title": "step", "startTime": 1, "activityType": "userCreated",
            "attachments": [attachment("own").merging(["timestamp": 0]) { $1 }],
            "childActivities": [known("Expected failure", "x", "y")],
        ]
        let read = try read(
            [message("F.swift:9: boom")], [run([step])],
            result: "Expected Failure", exported: ["own"]
        )

        XCTAssertEqual(read.faults, [])
        XCTAssertEqual(read.rows, ["step [own]"])
    }

    func testAnExpectedFailureInSeveralConfigurationsIsNoFault() throws {
        let children = ["1", "2"].map { id in
            node("Test Plan Configuration", [message("real", line: 7), knownIssue("known")])
                .merging(["nodeIdentifier": id]) { $1 }
        }
        let runs = ["1", "2"].map { id in
            run([known("known", "x\(id)"), failure("real", "real\(id)")])
                .merging(["testPlanConfiguration": ["configurationId": id]]) { $1 }
        }
        for hasNewerSchema in [true, false] {
            let read = try read(
                children, runs, exported: ["real1", "real2"], hasNewerSchema: hasNewerSchema
            )

            XCTAssertEqual(read.faults, [])
            XCTAssertEqual(read.rows, ["F.swift:7: real [real1]", "F.swift:7: real [real2]"])
        }
    }

    /// Should a later Xcode export them, they are shown.
    func testAnExportedAttachmentOfAnExpectedFailureStays() throws {
        let read = try read(
            [message("F.swift:9: boom")], [run([known("Expected failure", "x")])],
            result: "Expected Failure", exported: ["x"]
        )

        XCTAssertEqual(read.faults, [])
        XCTAssertEqual(read.rows, ["Expected failure [x]"])
    }

    // MARK: The description Xcode adds

    func testTheDescriptionXcodeAddsToAFailureIsNoFault() throws {
        let read = try read(
            [message("boom", line: 7)], [run([described(failure("boom", "own"))])],
            exported: ["own"]
        )

        XCTAssertEqual(read.faults, [])
        XCTAssertEqual(read.rows, ["F.swift:7: boom [own]"])
    }

    func testTheDescriptionOfAFailureInAStepIsNoFault() throws {
        let step: JSON = [
            "title": "step", "startTime": 1, "activityType": "userCreated",
            "isAssociatedWithFailure": true,
            "childActivities": [described(failure("boom"))],
        ]
        let read = try read([message("boom", line: 7)], [run([step])])

        XCTAssertEqual(read.faults, [])
        XCTAssertEqual(read.rows, ["step", "F.swift:7: boom"])
    }

    /// The description must not keep the attachment beside it from being
    /// excused, as that of an expected failure.
    func testTheDescriptionOfAnExpectedFailureIsNoFault() throws {
        let read = try read(
            [message("F.swift:9: boom")], [run([described(known("Expected failure", "x"))])],
            result: "Expected Failure"
        )

        XCTAssertEqual(read.faults, [])
        XCTAssertEqual(read.rows, [])
    }

    /// Should a later Xcode export it, it is shown.
    func testAnExportedDescriptionStays() throws {
        let read = try read(
            [message("boom", line: 7)], [run([described(failure("boom"))])],
            exported: ["description"]
        )

        XCTAssertEqual(read.faults, [])
        XCTAssertEqual(read.rows, ["F.swift:7: boom [description]"])
    }

    /// An attachment a test added can have the same name, and one that lost its
    /// payload can have no `payloadId` either. Only Xcode's has no timestamp.
    func testAMissingAttachmentLikeTheDescriptionIsAFault() throws {
        let likes: [String: JSON] = [
            "no payload": ["timestamp": 1],
            "a payload": ["payloadId": "x"],
            "a payload and a timestamp": ["payloadId": "x", "timestamp": 1],
            "another name": ["name": "Screenshot.jpeg"],
        ]
        for (name, fields) in likes {
            let own = issueDescription.merging(["uuid": "x"]) { $1 }.merging(fields) { $1 }
            var row = described(failure("boom"))
            row["attachments"] = [issueDescription, own]
            let read = try read([message("boom", line: 7)], [run([row])])
            XCTAssertEqual(read.faults, ["attachment x"], name)
        }
    }

    // MARK: Still a fault

    /// Each has an expected failure in the same test, which must not excuse it.
    func testAnyOtherMissingAttachmentIsAFault() throws {
        let messages = [knownIssue("known"), message("real", line: 7)]
        let step = known("known", "x").merging(["activityType": "userCreated"]) { $1 }
        let rows: [String: JSON] = [
            "a real failure": failure("real", "x"),
            "a real failure with the same text": failure("known", "x"),
            "a step with the same name": step,
            "a step with the same name and no type": known("known", "x")
                .merging(["childActivities": []]) { $1 },
            "a row no message names": known("other", "x"),
            "one of two is there": known("known", "x", "there"),
        ]
        for (name, row) in rows {
            for hasNewerSchema in [true, false] {
                let read = try read(
                    messages, [run([row])], exported: ["there"], hasNewerSchema: hasNewerSchema
                )
                XCTAssertEqual(read.faults, ["attachment x"], name)
            }
        }
    }

    func testAMissingAttachmentOfATestWithoutExpectedFailuresIsAFault() throws {
        let read = try read(
            [message("real", line: 7)], [run([known("Expected failure", "x")])]
        )

        XCTAssertEqual(read.faults, ["attachment x"])
    }

    /// Then nothing says what Xcode left out.
    func testAFailedExportIsAFault() throws {
        let read = try read(
            [message("F.swift:9: boom")], [run([known("Expected failure", "x")])],
            result: "Expected Failure", exported: nil
        )

        XCTAssertEqual(read.faults, ["attachment export", "attachment x"])
    }

    /// A real bundle, whose tests include expected failures, without one of its
    /// payloads. The export says nothing of it and exits 0.
    func testAPayloadMissingFromTheBundleExitsThree() throws {
        let bundle = try scratchFixture("TestResults")
        let client = XCResultToolClient(bundleURL: bundle)
        let name = "testAttachScreenshot"
        let document = try client.json(["get", "test-results", "tests"], as: TestResultsTests.self)
        func tests(in nodes: [TestNode]) -> [TestNode] {
            nodes.flatMap { $0.nodeType == "Test Case" ? [$0] : tests(in: $0.children ?? []) }
        }
        let test = try XCTUnwrap(tests(in: document.testNodes ?? []).first {
            $0.nodeIdentifier?.contains(name) == true
        }?.nodeIdentifier)
        let activities = try client.json(
            ["get", "test-results", "activities", "--test-id", test], as: TestActivities.self
        )
        func attachments(in nodes: [ActivityNode]) -> [ActivityAttachment] {
            nodes.flatMap { ($0.attachments ?? []) + attachments(in: $0.childActivities ?? []) }
        }
        let payload = try XCTUnwrap(
            attachments(in: activities.testRuns?.first?.activities ?? [])
                .compactMap(\.payloadId).first
        )
        try FileManager.default.removeItem(
            at: bundle.appendingPathComponent("Data/data.\(payload)")
        )

        let (status, _, output) = try xchtmlreportCmd(
            args: ["--result-reader", "modern", bundle.path]
        )

        XCTAssertEqual(status, 3)
        try XCTAssertContains(XCTUnwrap(output), "payloadExportFailed")
    }
}

// MARK: - Crafted documents

private extension LeftOutAttachmentTests {
    typealias JSON = [String: Any]

    struct CraftedClient: XCResultToolInvoking {
        /// As the newer schema has it, see `knownIssue(_:)`.
        let tests: JSON
        let activities: JSON
        let hasNewerSchema: Bool
        /// The ids of the exported attachments, `nil` if the export fails.
        let exported: [String]?

        var bundleDescription: String {
            "Crafted.xcresult"
        }

        func run(_ arguments: [String]) throws -> Data {
            if arguments.contains("summary") {
                return Data(#"{"totalTestCount": 1}"#.utf8)
            }
            guard arguments.first == "export" else {
                let document = try JSONSerialization.data(
                    withJSONObject: arguments.contains("activities") ? activities : tests
                )
                return try Data(
                    XCTUnwrap(String(bytes: document, encoding: .utf8))
                        .replacingOccurrences(
                            of: #""nodeType":"Expected Failure""#,
                            with: #""nodeType":"Failure Message""#
                        ).utf8
                )
            }
            guard let exported, let path = arguments.last else {
                throw XCResultToolError.executionFailed(
                    arguments: arguments, status: 1, stderr: "crafted"
                )
            }
            let directory = URL(fileURLWithPath: path)
            for id in exported {
                try Data(id.utf8).write(to: directory.appendingPathComponent("\(id).txt"))
            }
            let manifest = [["attachments": exported.map { ["exportedFileName": "\($0).txt"] }]]
            try JSONSerialization.data(withJSONObject: manifest)
                .write(to: directory.appendingPathComponent("manifest.json"))
            return Data()
        }

        func run(_ arguments: [String], schemaVersion _: String) throws -> Data {
            guard hasNewerSchema else {
                throw XCResultToolError.executionFailed(
                    arguments: arguments, status: 64, stderr: "crafted"
                )
            }
            return try JSONSerialization.data(withJSONObject: tests)
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: run(arguments))
        }
    }

    func node(_ type: String, _ children: [JSON], _ result: String = "Failed") -> JSON {
        ["nodeType": type, "name": type, "children": children, "result": result]
    }

    func message(_ text: String, line: Int? = nil) -> JSON {
        var message: JSON = ["nodeType": "Failure Message", "name": text]
        message["sourceLocation"] = line.map { ["filePath": "/src/F.swift", "lineNumber": $0] }
        return message
    }

    /// The message of a known issue as the newer schema has it. The pinned one
    /// calls it a `Failure Message`.
    func knownIssue(_ text: String) -> JSON {
        ["nodeType": "Expected Failure", "name": text]
    }

    func run(_ rows: [JSON]) -> JSON {
        ["activities": rows]
    }

    func attachment(_ id: String) -> JSON {
        ["uuid": id, "payloadId": id, "name": "\(id).txt", "timestamp": 1]
    }

    /// The row of an expected failure. Below it are its frame and a row for
    /// each attachment.
    func known(_ title: String, _ attachments: String...) -> JSON {
        known(title, attachments)
    }

    func known(_ title: String, _ attachments: [String]) -> JSON {
        [
            "title": title, "startTime": 1,
            "attachments": attachments.map(attachment),
            "childActivities": attachments.map { ["title": $0, "startTime": 1] }
                + [["title": ""]],
        ]
    }

    func failure(_ title: String, _ attachments: String...) -> JSON {
        known(title, attachments).merging(["isAssociatedWithFailure": true]) { $1 }
    }

    /// The attachment Xcode adds to an issue with a detailed description or a long
    /// message. The bundle has no payload for it.
    var issueDescription: JSON {
        ["uuid": "description", "name": "Complete Issue Description.txt", "lifetime": ""]
    }

    /// `row` with that attachment and the untimed row Xcode gives it.
    func described(_ row: JSON) -> JSON {
        var row = row
        row["attachments"] = [issueDescription] + (row["attachments"] as? [JSON] ?? [])
        row["childActivities"] = [["title": "Complete Issue Description"]]
            + (row["childActivities"] as? [JSON] ?? [])
        return row
    }

    /// What the report draws of the bundle's one test, each row with its
    /// attachments, and what was wrong with these.
    func read(
        _ children: [JSON], _ runs: [JSON], result: String = "Failed", exported: [String]? = [],
        hasNewerSchema: Bool = true
    ) throws -> (rows: [String], faults: [String]) {
        let test = node("Test Case", children, result)
            .merging(["nodeIdentifier": "S/t()"]) { $1 }
        let bundle = node("Unit test bundle", [node("Test Suite", [test])])
        let client = CraftedClient(
            tests: ["devices": [["deviceId": "D"]], "testNodes": [node("Test Plan", [bundle])]],
            activities: ["testRuns": runs],
            hasNewerSchema: hasNewerSchema,
            exported: exported
        )
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchr-left-out-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }

        let faults = FaultCollector()
        let store = ModernPayloadStore(client: client, bundleURL: directory, faultCollector: faults)
        defer { store.removeTemporaryFiles() }
        let reader = ModernResultReader(client: client, payloadStore: store, faultCollector: faults)
        let suite = try XCTUnwrap(reader.read()?.runs.first?.testables.first?.groups.first)
        let steps = try XCTUnwrap(suite.allTestCases.first).iterations.flatMap(\.steps)

        func rows(_ steps: [ParsedActivity]) -> [String] {
            steps.flatMap { step -> [String] in
                let names = step.attachments.compactMap(\.payloadReference)
                // As the report does for each attachment it draws.
                names.forEach { _ = store.exportPayloadData(reference: $0) }
                let list = names.isEmpty ? "" : " [\(names.joined(separator: ", "))]"
                return [step.title + list] + rows(step.subActivities)
            }
        }
        return (rows(steps), faults.faults.map(\.detail))
    }
}
