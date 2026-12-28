//
//  IssueDescriptionTests.swift
//
//  A failure can say more than its message, such as the call stack of an uncaught
//  exception. The report shows it folded below the failure (#656).
//
//  The legacy format has the text in the failure itself. `xcresulttool` gives it to
//  the modern reader as an exported file that does not say which failure it is of,
//  so the crafted documents here pin when it is certain. They have the shape Xcode
//  27.1 gave macOS unit tests.
//

import XCResultKit
import XCTest
@testable import XCTestHTMLReportCore

final class IssueDescriptionTests: XCTestCase {
    /// Whatever the order of the texts, which is not always that of the rows: threads
    /// that record at once can do so in another order than that of the times.
    func testATextThatNamesItsFailureIsShown() throws {
        let stack = "failed: caught \"Name\", \"why (so)\"\n(\n\t0 main\n)"
        let rows = run([
            failure("a", at: 1), step(at: 2, [failure("why (so) (Name)", at: 3)]),
            plainFailure("none", at: 4), failure("b", at: 5),
        ])
        for texts in [["a\n1", stack, "b\n2"], ["b\n2", "a\n1", stack]] {
            let read = try read([rows], texts: texts.map { text($0) })
            XCTAssertEqual(read.details, ["a: a\n1", "why (so) (Name): \(stack)", "b: b\n2"])
            XCTAssertEqual(read.faults, [])
        }
    }

    /// The order of the texts may be another than that of the failures, and nothing
    /// says so. A text that merely contains a message does not name it.
    func testTextsThatNameNoFailureAreNotShown() throws {
        let read = try read(
            [run([failure("g1", at: 1), failure("g2", at: 1.001), failure("g3", at: 9)])],
            texts: [text("Tg1"), text("Tg3"), text("g2 T")]
        )

        XCTAssertEqual(read.details, [])
        XCTAssertEqual(read.faults, [])
    }

    func testTheOnlyTextBesidesAnExceptionIsThatOfTheOtherFailure() throws {
        let stack = "failed: caught \"Name\", \"why\"\n(\n\t0 main\n)"
        let read = try read(
            [run([failure("why (Name)", at: 1), failure("b", at: 2)])],
            texts: [text("other"), text(stack)]
        )

        XCTAssertEqual(read.details, ["why (Name): \(stack)", "b: other"])
    }

    /// Here the text of "Upload failed" quotes the message of the other failure.
    func testATextThatBeginsWithAMessageIsNotCertainIfAnotherNamesNone() throws {
        let read = try read(
            [run([failure("Error", at: 1), failure("Upload failed", at: 2)])],
            texts: [text("timeout"), text("Error\ncode 500")]
        )

        XCTAssertEqual(read.details, [])
    }

    func testFailuresWithOneMessageOnlyHaveATextIfItIsTheSame() throws {
        let rows = run([failure("a", at: 1), failure("a", at: 2)])
        for (texts, details) in [
            (["a\n1", "a\n2"], []), (["a\n1", "x"], []), (["x", "x"], ["a: x", "a: x"]),
        ] {
            XCTAssertEqual(try read([rows], texts: texts.map { text($0) }).details, details)
        }
    }

    /// The first line of one message can be another message.
    func testATextThatNamesTwoFailuresIsNotShown() throws {
        let read = try read(
            [run([failure("a", at: 1), failure("a\nb", at: 2)])],
            texts: [text("a\nb\n1"), text("x")]
        )

        XCTAssertEqual(read.details, [])
    }

    /// The runs are in the order of the texts, so the only failure of each is certain.
    func testEachRepetitionHasItsOwnText() throws {
        let read = try read(
            [run([failure("a", at: 1)]), run([failure("a", at: 2)])],
            texts: [text("one"), text("two")]
        )

        XCTAssertEqual(read.details, ["a: one", "a: two"])
    }

    /// Xcode lists a description for an expected failure but exports none.
    func testAnExpectedFailureTakesNoText() throws {
        let read = try read(
            [run([issue("known", at: 1, isFailure: false), failure("real", at: 2)])],
            texts: [text("one")]
        )

        XCTAssertEqual(read.details, ["real: one"])
    }

    /// The description of a long warning is the warning, wherever it is listed.
    func testAWarningTakesNoText() throws {
        let long = String(repeating: "x", count: 257)
        let rows = run([issue(long, at: 1, isFailure: false), failure("real", at: 2)])
        for texts in [[long, "one"], ["one", long]] {
            let read = try read([rows], texts: texts.map { text($0) })
            XCTAssertEqual(read.details, ["real: one"])
        }
    }

    /// Then either of the two equal texts can be the warning's, which decides which
    /// run the others are of.
    func testATextThatEqualsALongWarningLeavesNoneCertain() throws {
        let long = String(repeating: "x", count: 257)
        let warned = run([failure("a", at: 1), issue(long, at: 2, isFailure: false)])
        let read = try read(
            [warned, run([failure("b", at: 3)])], texts: [text(long), text(long), text("Tb")]
        )

        XCTAssertEqual(read.details, [])
        XCTAssertEqual(read.faults, [])
    }

    /// A short warning is not its own description, so the text that equals it is of
    /// the failure, and the other one is not.
    func testATextThatReadsLikeAShortWarningIsNotTakenForItsOwn() throws {
        let read = try read(
            [run([failure("real", at: 1), issue("warning", at: 2, isFailure: false)])],
            texts: [text("warning"), text("stack of the warning")]
        )

        XCTAssertEqual(read.details, [])
    }

    func testAnyOtherNumberOfTextsIsNotShown() throws {
        let rows = run([
            issue("warning", at: 1, isFailure: false), failure("a", at: 2), failure("b", at: 3),
        ])
        for texts in [[], ["one"], ["one", "two", "three"]] {
            let read = try read([rows], texts: texts.map { text($0) })
            XCTAssertEqual(read.details, [], "\(texts)")
            XCTAssertEqual(read.faults, [], "\(texts)")
        }
    }

    /// A message of more than 256 characters has itself as its description.
    func testATextThatOnlyRepeatsTheMessageIsNotShown() throws {
        let read = try read(
            [run([failure("long", at: 1), failure("b", at: 2)])],
            texts: [text("b\n2"), text("long")]
        )

        XCTAssertEqual(read.details, ["b: b\n2"])
    }

    /// The manifest does not list the arguments in the order of their runs.
    func testEachArgumentHasItsOwnText() throws {
        let runs = ["1", "2"].map { value in
            run([failure("boom \(value)", at: 1)])
                .merging(["arguments": [["value": value]]]) { $1 }
        }
        let read = try read(runs, texts: ["2", "1"].map {
            text("text \($0)").merging(["arguments": [$0]]) { $1 }
        })

        XCTAssertEqual(read.details, ["boom 1: text 1", "boom 2: text 2"])
    }

    /// Only the texts of the test itself count, not those of one with the same
    /// name in another target.
    func testATestWithTheSameNameInAnotherTargetLendsNoText() throws {
        let read = try read(
            [run([failure("boom", at: 1)])], texts: [text("one")], url: "test://p/Other/S/t"
        )

        XCTAssertEqual(read.details, [])
    }

    /// An attachment a test names like that has the time it was added.
    func testAnAttachmentOfTheSameNameIsNoText() throws {
        let read = try read(
            [run([failure("boom", at: 1)])], texts: [text("own").merging(["timestamp": 1]) { $1 }]
        )

        XCTAssertEqual(read.details, [])
    }

    // MARK: Legacy

    func testTheLegacyReaderReadsTheText() throws {
        XCTAssertEqual(try legacyDetails("stack"), "stack")
        XCTAssertNil(try legacyDetails(nil))
        XCTAssertNil(try legacyDetails(" \n"))
        XCTAssertNil(try legacyDetails("boom"), "it only repeats the message")
    }

    // MARK: Report

    func testTheTextIsFoldedAndEscaped() {
        var row = ParsedActivity(
            title: "boom", isFailure: true, start: nil, attachments: [], subActivities: []
        )
        XCTAssertFalse(html(row).contains("<details"))

        row.details = "\n0 <b>\"a\" & [[TITLE]]</b>\n\t1 main"
        XCTAssertTrue(html(row).contains("<details class=\"activity-details\""))
        XCTAssertTrue(html(row).contains(
            "<pre>\n\n0 &lt;b&gt;&quot;a&quot; &amp; [[TITLE]]&lt;/b&gt;\n\t1 main</pre>"
        ))
    }

    /// `SampleAppUnitTests.testFailure` records two failures whose texts begin with
    /// their messages. This fails if an Xcode changes how it hands them out.
    ///
    /// An Xcode whose activities do not list descriptions gives the modern reader
    /// nothing to show. Xcode 27.1 lists them, so from Xcode 27 on they must be there.
    func testTheReadersShowTheTextsOfARealBundleInTheHTMLOnly() throws {
        let url = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "TestResults", withExtension: "xcresult")
        )
        let texts = ["Test failed with details\n\t&lt;1&gt;", "Test failed again\nSecond details"]
        XCTAssertEqual(try drawnTexts(of: url, .legacy), texts)

        let activities = try XCResultToolClient(bundleURL: url).run([
            "get", "test-results", "activities", "--test-id", "SampleAppUnitTests/testFailure()",
        ])
        let isListed = try XCTUnwrap(String(data: activities, encoding: .utf8))
            .contains(Self.description)
        if try xcodeMajorVersion() >= 27 {
            XCTAssertTrue(isListed, "This Xcode lists no descriptions, or under another name")
        }
        XCTAssertEqual(try drawnTexts(of: url, .modern), isListed ? texts : [])
    }

    /// The texts in the HTML report of a bundle, which no other report may have.
    private func drawnTexts(of bundle: URL, _ backend: ResultBackend) throws -> [String] {
        let summary = Summary(
            resultPaths: [bundle.path], renderingMode: .linking, downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5, backend: backend
        )
        XCTAssertFalse(summary.generatedJsonReport().contains("Second details"))
        XCTAssertFalse(
            summary.generatedJunitReport(includeRunDestinationInfo: false)
                .contains("Second details")
        )
        return summary.generatedHtmlReport()
            .components(separatedBy: "<summary>Details</summary>").dropFirst()
            .compactMap { $0.components(separatedBy: "</pre>").first }
            .compactMap { $0.components(separatedBy: "<pre>\n").last }
    }

    private func xcodeMajorVersion() throws -> Int {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["xcodebuild", "-version"]
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        process.waitUntilExit()
        // "Xcode 27.1", then the build.
        return try XCTUnwrap(
            text.split(whereSeparator: { " .\n".contains($0) }).dropFirst().first
                .flatMap { Int($0) },
            text
        )
    }
}

// MARK: - Crafted documents

private extension IssueDescriptionTests {
    typealias JSON = [String: Any]

    static let description = "Complete Issue Description.txt"
    static let device = "D"
    static let configuration = "Default"

    struct CraftedClient: XCResultToolInvoking {
        let tests: JSON
        let activities: JSON
        let url: String
        /// The entries of the manifest, each with the content of its file.
        let texts: [JSON]

        var bundleDescription: String {
            "Crafted.xcresult"
        }

        func run(_ arguments: [String]) throws -> Data {
            if arguments.contains("summary") {
                return Data(#"{"totalTestCount": 1}"#.utf8)
            }
            guard arguments.first == "export", let path = arguments.last else {
                return try JSONSerialization.data(
                    withJSONObject: arguments.contains("activities") ? activities : tests
                )
            }
            let directory = URL(fileURLWithPath: path)
            let attachments = try texts.enumerated().map { index, text -> JSON in
                var text = text
                let content = text.removeValue(forKey: "content") as? String ?? ""
                text["exportedFileName"] = "made-up-\(index).txt"
                try Data(content.utf8)
                    .write(to: directory.appendingPathComponent("made-up-\(index).txt"))
                return text
            }
            let manifest: [JSON] = [["testIdentifierURL": url, "attachments": attachments]]
            try JSONSerialization.data(withJSONObject: manifest)
                .write(to: directory.appendingPathComponent("manifest.json"))
            return Data()
        }

        func run(_ arguments: [String], schemaVersion _: String) throws -> Data {
            try run(arguments)
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: run(arguments))
        }
    }

    func text(_ content: String) -> JSON {
        [
            "content": content, "suggestedHumanReadableName": Self.description,
            "deviceId": Self.device, "configurationName": Self.configuration,
            "isAssociatedWithFailure": true,
        ]
    }

    func run(_ rows: [JSON]) -> JSON {
        [
            "activities": rows, "device": ["deviceId": Self.device],
            "testPlanConfiguration": [
                "configurationId": "1", "configurationName": Self.configuration,
            ],
        ]
    }

    func step(at start: Double, _ rows: [JSON]) -> JSON {
        [
            "title": "step", "startTime": start, "activityType": "userCreated",
            "isAssociatedWithFailure": true, "childActivities": rows,
        ]
    }

    func plainFailure(_ title: String, at start: Double) -> JSON {
        ["title": title, "startTime": start, "isAssociatedWithFailure": true]
    }

    func failure(_ title: String, at start: Double) -> JSON {
        issue(title, at: start, isFailure: true)
    }

    /// The row of an issue with a description.
    func issue(_ title: String, at start: Double, isFailure: Bool) -> JSON {
        [
            "title": title, "startTime": start, "isAssociatedWithFailure": isFailure,
            "attachments": [["uuid": "listed \(title)", "name": Self.description, "lifetime": ""]],
            "childActivities": [["title": "Complete Issue Description"], ["title": ""]],
        ]
    }

    /// Each failure of the bundle's one test that has a text, with it.
    func read(
        _ runs: [JSON], texts: [JSON], url: String = "test://p/T/S/t"
    ) throws -> (details: [String], faults: [String]) {
        func node(_ type: String, _ children: [JSON]) -> JSON {
            ["nodeType": type, "name": type, "children": children, "result": "Failed"]
        }
        let argumentNodes = runs.compactMap { run -> JSON? in
            guard let value = (run["arguments"] as? [[String: String]])?.first?["value"] else {
                return nil
            }
            return node("Arguments", []).merging(["name": value]) { $1 }
        }
        let repetitions = runs.indices.map { index in
            node("Repetition", []).merging(["nodeIdentifier": "\(index + 1)"]) { $1 }
        }
        let test = node(
            "Test Case", argumentNodes.isEmpty && runs.count > 1 ? repetitions : argumentNodes
        ).merging(["nodeIdentifier": "S/t"]) { $1 }
        let bundle = node("Unit test bundle", [node("Test Suite", [test])])
        let client = CraftedClient(
            tests: [
                "devices": [["deviceId": Self.device]], "testNodes": [node("Test Plan", [bundle])],
            ],
            activities: ["testIdentifierURL": "test://p/T/S/t", "testRuns": runs],
            url: url, texts: texts
        )
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchr-descriptions-\(UUID().uuidString)")
        let faults = FaultCollector()
        let store = ModernPayloadStore(client: client, bundleURL: directory, faultCollector: faults)
        defer { store.removeTemporaryFiles() }
        let reader = ModernResultReader(client: client, payloadStore: store, faultCollector: faults)
        let suite = try XCTUnwrap(reader.read()?.runs.first?.testables.first?.groups.first)
        let steps = try XCTUnwrap(suite.allTestCases.first).iterations.flatMap(\.steps)

        func details(_ steps: [ParsedActivity]) -> [String] {
            steps.flatMap { step in
                (step.details.map { ["\(step.title): \($0)"] } ?? []) + details(step.subActivities)
            }
        }
        return (details(steps), faults.faults.map(\.detail))
    }

    func legacyDetails(_ text: String?) throws -> String? {
        func value(_ type: String, _ raw: String) -> AnyObject {
            ["_type": ["_name": type], "_value": raw] as AnyObject
        }
        var failure: [String: AnyObject] = [
            "_type": ["_name": "ActionTestFailureSummary"] as AnyObject,
            "message": value("String", "boom"),
            "uuid": value("String", "failure"),
        ]
        failure["detailedDescription"] = text.map { value("String", $0) }
        let summary = try XCTUnwrap(ActionTestSummary([
            "testStatus": value("String", "Failure"),
            "failureSummaries": [
                "_type": ["_name": "Array"], "_values": [failure],
            ] as AnyObject,
        ]))
        let reader = LegacyResultReader(file: ResultFile(
            url: URL(fileURLWithPath: "/nonexistent.xcresult"), faultCollector: FaultCollector()
        ))
        return try XCTUnwrap(
            reader.iteration(from: summary, status: .failed, duration: 1).steps.first
        ).details
    }

    func html(_ row: ParsedActivity) -> String {
        SyntheticResult.activities([row]).map(\.html).joined()
    }
}
