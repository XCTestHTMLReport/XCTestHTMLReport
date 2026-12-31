//
//  ExpectedFailureReasonTests.swift
//
//  The reason of a known issue (`XCTExpectFailure`, `withKnownIssue`) shows at the
//  attempt it belongs to (#695), and the rows that only report the issue are no
//  steps (#581).
//
//  The crafted documents have the shapes the tools of Xcode 27.1 and 26.6 gave
//  for the same bundles. 26.6 has no message for an issue without a reason, and
//  cuts a reason off at its first line feed.
//

import XCTest
@testable import XCTestHTMLReportCore

final class ExpectedFailureReasonTests: XCTestCase {
    // MARK: Real bundles

    func testBothReadersGiveTheReasonsOfARealBundle() throws {
        for backend in ["legacy", "modern"] {
            let output = try scratchFixture("TestResults")
            let (status, _, _) = try xchtmlreportCmd(args: [
                "--result-reader", backend, "--json", "-j", output.path,
            ])
            XCTAssertEqual(status, 0, backend)
            let directory = output.deletingLastPathComponent()
            let json = try JSONSerialization.jsonObject(
                with: Data(contentsOf: directory.appendingPathComponent("report.json"))
            )
            let expected = Self.iterations(in: json).filter {
                $0.iteration["status"] as? String == "expectedFailure"
            }
            let reasons = Dictionary(
                expected.map { ($0.test, $0.iteration["expectedFailureReasons"] as? [String]) },
                uniquingKeysWith: { first, _ in first }
            )
            XCTAssertEqual(reasons, [
                "testExpectedFailure()": ["Intentional expected failure for fixture coverage"],
                "knownIssue()": ["Intentional known issue for fixture coverage"],
            ], backend)
            let titles = expected.flatMap { $0.iteration["activities"] as? [JSON] ?? [] }
                .compactMap { $0["title"] as? String }
            XCTAssertFalse(titles.contains { $0.contains("Intentional") }, "\(backend): \(titles)")
            XCTAssertFalse(titles.contains("Expected failure"), "\(backend): \(titles)")

            let html = try String(
                contentsOf: directory.appendingPathComponent("index.html"), encoding: .utf8
            )
            for reason in reasons.values.compactMap({ $0?.first }) {
                XCTAssertEqual(
                    html.components(separatedBy: "<span class=\"row-name\">\(reason)</span>").count,
                    2, "\(backend): \(reason)"
                )
            }
        }
    }

    // MARK: The modern reader

    func testTheRowOfAReasonIsNoStep() throws {
        let iteration = try read([message("why")], [step("before", 1), known("why", 2)])
        XCTAssertEqual(iteration.status, .expectedFailure)
        XCTAssertEqual(iteration.expectedFailureReasons, ["why"])
        XCTAssertEqual(iteration.steps.map(\.title), ["before"])
        XCTAssertEqual(iteration.activities.map(\.title), ["before"])
    }

    /// Also one in a step, which stays.
    func testReasonsAreInTheOrderOfTheIssuesAndOnlyOnce() throws {
        let holder = step("holder", 1).merging(["childActivities": [known("later", 5)]]) { $1 }
        let iteration = try read(
            ["later", "first", "first"].map { message($0) },
            [holder, known("first", 2), known("first", 3)]
        )
        XCTAssertEqual(iteration.expectedFailureReasons, ["first", "later"])
        XCTAssertEqual(iteration.steps.map(\.title), ["holder"])
        XCTAssertEqual(iteration.steps.first?.subActivities.map(\.title), [])
    }

    /// 27.1 has a message with a location, 26.6 has none.
    func testWithoutAReasonThereIsNothingToShow() throws {
        for messages in [[message("F.swift:9: boom")], []] {
            let iteration = try read(messages, [known("Expected failure", 1), step("after", 2)])
            XCTAssertEqual(iteration.status, .expectedFailure)
            XCTAssertEqual(iteration.expectedFailureReasons, [])
            XCTAssertEqual(iteration.steps.map(\.title), ["after"])
        }
    }

    /// The message then has the title of the row.
    func testAReasonCanBeEmptyOrTheTitleOfARowWithoutOne() throws {
        for reason in ["", "Expected failure"] {
            let expected = reason.isEmpty ? [] : [reason]
            let rows = [known(reason, 1), known("Expected failure", 2)]
            for count in 1 ... 2 {
                let issues = [knownIssue(reason), knownIssue("F.swift:9: boom")].prefix(count)
                let rows = Array(rows.prefix(count))
                let failed = try read(
                    [message("real", line: 7)] + issues, rows + [failure("real", 3)], "Failed"
                )
                XCTAssertEqual(failed.expectedFailureReasons, expected)
                XCTAssertEqual(failed.steps.map(\.title), ["F.swift:7: real"])
                let only = try read(Array(issues), rows)
                XCTAssertEqual(only.expectedFailureReasons, expected)
                XCTAssertEqual(only.steps.map(\.title), [])
            }
        }
    }

    /// 26.6 cuts the message off, and the row has all of it.
    func testAReasonOfSeveralLinesIsWhole() throws {
        for text in ["one\ntwo", "one"] {
            let iteration = try read([message(text)], [known("one\ntwo", 1)])
            XCTAssertEqual(iteration.expectedFailureReasons, ["one\ntwo"])
            XCTAssertEqual(iteration.steps.map(\.title), [])
        }
    }

    /// The row stays for its attachment, but it is as certain whose it is. If two rows
    /// open like the message, it is not.
    func testAReasonOfSeveralLinesIsWholeIfItsRowStays() throws {
        let row = known("one\ntwo", 1).merging(["attachments": [["name": "a.txt"]]]) { $1 }

        let iteration = try read([message("one")], [row])
        XCTAssertEqual(iteration.expectedFailureReasons, ["one\ntwo"])
        XCTAssertEqual(iteration.steps.map(\.title), ["one\ntwo"])

        let uncertain = try read([message("one")], [row, known("one\nthree", 2)])
        XCTAssertEqual(uncertain.expectedFailureReasons, ["one"])
        XCTAssertEqual(uncertain.steps.map(\.title), ["one\ntwo", "one\nthree"])

        // A step with an attachment is never certain, whatever its title.
        let step = step("one", 2).merging(["attachments": [["name": "a.txt"]]]) { $1 }
        let beside = try read([message("one")], [row, step, known("Expected failure", 3)])
        XCTAssertEqual(beside.expectedFailureReasons, ["one\ntwo"])
    }

    /// The row of the issue accounts for the message, so the step has no part in it.
    func testAStepNamedLikeTheFirstLineGivesNoSecondReason() throws {
        let row = known("one\ntwo", 1)
        let attachments: JSON = ["attachments": [["name": "a.txt"]]]
        for row in [row, row.merging(attachments) { $1 }] {
            for step in [step("one", 2), step("one", 2).merging(attachments) { $1 }] {
                let iteration = try read([message("one")], [row, step])
                XCTAssertEqual(iteration.expectedFailureReasons, ["one\ntwo"])
                XCTAssertEqual(iteration.steps.last?.title, "one")
            }
        }
        // With a second message, the other row may be that of an issue.
        let two = try read([message("one"), message("one")], [row, step("one", 2), step("one", 3)])
        XCTAssertEqual(two.expectedFailureReasons, ["one\ntwo", "one"])
    }

    /// A step has no frame, and with 27.1 a type (#574).
    func testAStepWithTheSameTitleStays() throws {
        for title in ["why", "Expected failure"] {
            for type in ["userCreated", nil] {
                let same = step(title, 1).merging(["activityType": type as Any]) { $1 }
                let iteration = try read(
                    [message(title == "why" ? "why" : "F.swift:9: boom")], [same, known(title, 2)]
                )
                XCTAssertEqual(iteration.steps.map(\.title), [title], type ?? "no type")
                XCTAssertEqual(iteration.expectedFailureReasons, title == "why" ? ["why"] : [])
            }
        }
    }

    /// Beside a real failure, both tools: 27.1 says which message is which.
    func testARealFailureStaysAndTheReasonIsShown() throws {
        let messages = [
            message("real", line: 7),
            knownIssue("why"),
        ]
        let rows = [known("why", 1), failure("real", 2)]
        for hasNewerSchema in [true, false] {
            let iteration = try read(messages, rows, "Failed", hasNewerSchema: hasNewerSchema)
            XCTAssertEqual(iteration.status, .failed)
            XCTAssertEqual(iteration.expectedFailureReasons, ["why"])
            XCTAssertEqual(iteration.steps.map(\.title), ["F.swift:7: real"])
        }
    }

    /// The row of a warning looks the same, but no message has its text.
    func testAWarningIsNoReason() throws {
        let iteration = try read(
            [message("real", line: 7)], [known("soft", 1), failure("real", 2)], "Failed"
        )
        XCTAssertEqual(iteration.expectedFailureReasons, [])
        XCTAssertEqual(iteration.steps.map(\.title), ["soft", "F.swift:7: real"])
    }

    /// The text of an issue given no reason mostly opens with a location, but not
    /// if it has none, or if its file has another name than a source file. Nor is it
    /// a reason if a warning has the same text and so the same row.
    func testTheTextOfAnIssueIsNoReason() throws {
        let real = message("real", line: 7)
        for text in ["boom", "Rules:7: inner", "<compiler-generated>:1: inner", "F.swift:9: in"] {
            let issue = knownIssue(text)
            let rows = [known("Expected failure", 1), failure("real", 2)]
            let failed = try read([real, issue], rows, "Failed")
            XCTAssertEqual(failed.expectedFailureReasons, [], text)
            XCTAssertEqual(failed.steps.map(\.title), ["F.swift:7: real"], text)

            // One with a reason beside it.
            let both = try read(
                [real, issue, knownIssue("why")], rows + [known("why", 3)], "Failed"
            )
            XCTAssertEqual(both.expectedFailureReasons, ["why"], text)
            XCTAssertEqual(both.steps.map(\.title), ["F.swift:7: real"], text)

            let warned = try read([real, issue], rows + [known(text, 3)], "Failed")
            XCTAssertEqual(warned.expectedFailureReasons, [], text)
            XCTAssertEqual(
                Set(warned.steps.map(\.title)), ["Expected failure", text, "F.swift:7: real"], text
            )

            let expected = try read([message(text)], [known("Expected failure", 1)])
            XCTAssertEqual(expected.expectedFailureReasons, [], text)
            XCTAssertEqual(expected.steps.map(\.title), [], text)
        }
    }

    /// The row of a failure is flagged, so it is not counted as one of the issue.
    func testAFailureWithTheTextOfAReasonKeepsItsRow() throws {
        let iteration = try read(
            [message("same", line: 7), knownIssue("same")],
            [failure("same", 1), known("same", 2)], "Failed"
        )
        XCTAssertEqual(iteration.expectedFailureReasons, ["same"])
        XCTAssertEqual(iteration.steps.map(\.title), ["F.swift:7: same"])
        XCTAssertEqual(iteration.steps.first?.start, Date(timeIntervalSince1970: 1))
    }

    /// 26.6 has no message for an issue without a reason. So one that has no row is
    /// of a real failure, such as another device's, and its red row stays.
    func testAFailureWithoutARowIsNotTakenForAnIssueWithoutAReason() throws {
        // However many issues there are, none of their rows is a step.
        for count in 1 ... 2 {
            let iteration = try read(
                [message("F.swift:7: real"), message("F.swift:8: boom")],
                (1 ... count).map { known("Expected failure", $0) } + [failure("real", 3)],
                "Failed", hasNewerSchema: false
            )
            XCTAssertEqual(iteration.expectedFailureReasons, [])
            XCTAssertEqual(iteration.steps.map(\.title), ["F.swift:7: real", "F.swift:8: boom"])
            XCTAssertEqual(iteration.steps.map(\.isFailure), [true, true])
        }
    }

    /// 26.6 does not say whether the message is of a known issue or of a failure such
    /// as a crash. Of two rows with its text one is a warning's, and maybe both.
    func testAMessageWithTheTextOfAWarningIsNoReasonInAFailedTest() throws {
        let iteration = try read(
            [message("F.swift:7: real"), message("soft")],
            [known("soft", 1), known("soft", 2), failure("real", 3)], "Failed",
            hasNewerSchema: false
        )
        XCTAssertEqual(iteration.expectedFailureReasons, [])
        XCTAssertEqual(
            iteration.steps.map(\.title), ["soft", "soft", "F.swift:7: real", "soft"]
        )
        XCTAssertEqual(iteration.steps.map(\.isFailure), [false, false, true, true])
    }

    /// As Xcode 27.1 writes an `XCTIssue` without a call stack, expected without a
    /// reason, beside a warning with its text. Only the row "Expected failure" shows
    /// that the text is no reason.
    func testTheTextOfAWarningIsNoReason() throws {
        let warning: JSON = ["nodeType": "Runtime Warning", "name": "boom"]
        let warned = try read(
            [warning, knownIssue("boom")],
            [known("boom", 1), step("Expected failure", 2)]
        )
        XCTAssertEqual(warned.status, .expectedFailure)
        XCTAssertEqual(warned.expectedFailureReasons, [])
        XCTAssertEqual(warned.steps.map(\.title), ["boom", "Expected failure"])

        // The same text as the reason of the issue.
        let reason = try read([warning, knownIssue("boom")], [known("boom", 1), known("boom", 2)])
        XCTAssertEqual(reason.expectedFailureReasons, ["boom"])
    }

    /// With 26.6 a step has no type, so in a test that really failed only a frame
    /// tells the row of a known issue. The issue here has none.
    func testAStepWithTheTextOfAMessageStaysInAFailedTest() throws {
        for count in 1 ... 2 {
            let steps = (1 ... count).map { step("Login", $0) }
            let iteration = try read(
                [message("F.swift:7: real")] + steps.map { _ in message("Login") },
                steps + [failure("real", 5)], "Failed", hasNewerSchema: false
            )
            XCTAssertEqual(iteration.expectedFailureReasons, [])
            let titles = iteration.steps.map { ($0.isFailure ? "! " : "") + $0.title }
            XCTAssertEqual(titles.filter { $0 == "Login" }.count, count)
            XCTAssertEqual(titles.filter { $0 == "! Login" }.count, count)
        }
    }

    /// An issue recorded without a call stack has no frame. The reason is certain
    /// all the same, but which of the rows is a step is not.
    func testAReasonWithoutAFrameIsShown() throws {
        let iteration = try read([message("why")], [step("why", 1), step("why", 2)])
        XCTAssertEqual(iteration.expectedFailureReasons, ["why"])
        XCTAssertEqual(iteration.steps.map(\.title), ["why", "why"])

        // Here one of the messages may be the text of the issue without a reason.
        let unclear = try read(
            [message("why")], [step("why", 1), step("why", 2), known("Expected failure", 3)]
        )
        XCTAssertEqual(unclear.expectedFailureReasons, [])
    }

    /// A message with a location says how many rows are of issues without a reason.
    /// One more is a warning's.
    func testAWarningNamedLikeAnIssueWithoutAReasonStays() throws {
        let rows = [known("Expected failure", 1), known("Expected failure", 2)]
        XCTAssertEqual(try read([message("F.swift:9: boom")], rows).steps.count, 2)
        XCTAssertEqual(
            try read([message("F.swift:9: boom"), message("F.swift:8: b")], rows).steps.count, 0
        )
    }

    /// The message may be the first line of either row: one is a warning's.
    func testAWarningThatOpensLikeTheReasonStays() throws {
        let iteration = try read([message("one")], [known("one", 1), known("one\ntwo", 2)])
        XCTAssertEqual(iteration.expectedFailureReasons, ["one"])
        XCTAssertEqual(iteration.steps.map(\.title), ["one", "one\ntwo"])
    }

    // MARK: The parsed attempt

    func testBlankAndRepeatedReasonsAreLeftOut() {
        XCTAssertEqual(attempt(["b", "", " \n", "a", "b"]).expectedFailureReasons, ["b", "a"])
    }

    // MARK: The reports

    /// In a test that ran once and in an attempt of one that was repeated.
    func testTheReasonIsEscapedAndReadsAsWritten() {
        let reason = "<b>\"x\" & 'y'</b> [[TITLE]] [[UUID]] [[ACTIVITIES]]"
        let shown = "<span class=\"row-name\">\(reason.stringByEscapingXMLChars)</span>"
        for iterations in [[attempt([reason])], [attempt([reason], 1), attempt(["other"], 2)]] {
            let html = summary(iterations).generatedHtmlReport()
            XCTAssertEqual(html.components(separatedBy: shown).count, 2)
            XCTAssertFalse(html.contains("<b>\"x\""))
            XCTAssertEqual(
                html.components(separatedBy: "<p class=\"expected-failure-reason\">").count - 1,
                iterations.count
            )
        }
    }

    func testAnAttemptWithoutAReasonHasNoLine() {
        XCTAssertFalse(
            summary([attempt([])]).generatedHtmlReport()
                .contains("<p class=\"expected-failure-reason\">")
        )
    }

    /// An array even when it is empty, and the attempt is no failure.
    func testTheJSONHasTheReasons() throws {
        let iterations = [attempt(["why", "how"], 1), attempt([], 2)]
        let json = try JSONSerialization.jsonObject(
            with: Data(summary(iterations).generatedJsonReport().utf8)
        )
        XCTAssertEqual((json as? JSON)?["schemaVersion"] as? String, "2.0.0")
        let written = Self.iterations(in: json).map(\.iteration)
        XCTAssertEqual(
            written.map { $0["expectedFailureReasons"] as? [String] }, [["why", "how"], []]
        )
        XCTAssertEqual(
            written.map { $0["status"] as? String }, ["expectedFailure", "expectedFailure"]
        )
    }

    func testJUnitWritesTheReasonAsOutput() throws {
        let suite = try XCTUnwrap(
            summary([attempt(["a < b"])]).junit(includeRunDestinationInfo: false).suites.first
        )
        XCTAssertEqual(suite.failures, 0)
        XCTAssertEqual(
            suite.cases.flatMap(\.results).map(\.xmlString),
            ["    <system-out>Expected failure: a &lt; b</system-out>"]
        )
    }
}

// MARK: - The failures beside known issues

extension ExpectedFailureReasonTests {
    /// 26.6 has no message for the issue without a reason, and says of no message which
    /// failure it is of. So the one of `boom`, which has no row, looked like one of the
    /// issues, and HTML left it out while JSON and JUnit had it (#695).
    func testEveryReportHasTheFailureWithoutARow() throws {
        let iteration = try read(
            [message("F.swift:7: real"), message("why"), message("F.swift:8: boom")],
            [known("why", 1), known("Expected failure", 2), failure("real", 3)],
            "Failed", hasNewerSchema: false
        )

        let agreement = try FormatAgreement(of: summary([iteration]), except: [.init(
            test: "Synthetic/t()", message: "why",
            reason: "26.6 lists it like a failure, so JSON and JUnit keep it (#598)"
        )])
        XCTAssertEqual(agreement.differences, [])
    }
}

// MARK: - Helpers

private extension ExpectedFailureReasonTests {
    typealias JSON = [String: Any]

    /// Every iteration of a JSON report, with the name of its test.
    static func iterations(in json: Any) -> [(test: String, iteration: JSON)] {
        if let list = json as? [Any] {
            return list.flatMap(iterations)
        }
        guard let object = json as? JSON else {
            return []
        }
        if let own = object["iterations"] as? [JSON] {
            return own.map { (object["name"] as? String ?? "", $0) }
        }
        return object.keys.sorted().flatMap { iterations(in: object[$0] ?? []) }
    }

    func attempt(_ reasons: [String], _ number: Int? = nil) -> ParsedIteration {
        ParsedIteration(
            iterationNumber: number, status: .expectedFailure, duration: 1, activities: [],
            expectedFailureReasons: reasons
        )
    }

    func summary(_ iterations: [ParsedIteration]) -> Summary {
        Summary(
            parsedRuns: [ParsedRun(
                destination: SyntheticResult.parsedRun.destination,
                logReference: nil,
                testables: [ParsedTestable(targetName: "T", groups: [ParsedGroup(
                    name: "S", identifier: "S", duration: 0,
                    children: [.testCase(SyntheticResult.testCase(
                        name: "t()", iterations: iterations
                    ))]
                )])]
            )],
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        )
    }

    func message(_ text: String, line: Int? = nil) -> JSON {
        var message: JSON = ["nodeType": "Failure Message", "name": text]
        message["sourceLocation"] = line.map { ["filePath": "/src/F.swift", "lineNumber": $0] }
        return message
    }

    /// Schema 0.2.0 says that it is one, and the pinned one does not.
    func knownIssue(_ text: String) -> JSON {
        message(text).merging(["newerType": "Expected Failure"]) { $1 }
    }

    func step(_ title: String, _ start: Int) -> JSON {
        ["title": title, "startTime": start]
    }

    /// The untimed child is its frame.
    func known(_ title: String, _ start: Int) -> JSON {
        step(title, start).merging(["childActivities": [["title": ""]]]) { $1 }
    }

    func failure(_ title: String, _ start: Int) -> JSON {
        known(title, start).merging(["isAssociatedWithFailure": true]) { $1 }
    }

    struct CraftedClient: XCResultToolInvoking {
        let tests: JSON
        let activities: JSON
        let hasNewerSchema: Bool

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
            guard hasNewerSchema else {
                throw XCResultToolError.executionFailed(
                    arguments: arguments, status: 64, stderr: "crafted"
                )
            }
            return try JSONSerialization.data(withJSONObject: Self.renaming(tests))
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: run(arguments))
        }

        private static func renaming(_ node: JSON) -> JSON {
            var node = node
            node["nodeType"] = node["newerType"] ?? node["nodeType"]
            for key in ["testNodes", "children"] {
                node[key] = (node[key] as? [JSON]).map { $0.map(renaming) }
            }
            return node
        }
    }

    /// The one attempt of a test with these messages and rows.
    func read(
        _ messages: [JSON], _ rows: [JSON], _ result: String = "Expected Failure",
        hasNewerSchema: Bool = true
    ) throws -> ParsedIteration {
        func node(_ type: String, _ name: String, _ children: [JSON]) -> JSON {
            ["nodeType": type, "name": name, "children": children, "result": result]
        }
        let test = node("Test Case", "t()", messages).merging(["nodeIdentifier": "S/t()"]) { $1 }
        let bundle = node("Unit test bundle", "T", [node("Test Suite", "S", [test])])
        let faults = FaultCollector()
        let reader = ModernResultReader(
            client: CraftedClient(
                tests: [
                    "devices": [["deviceId": "D"]],
                    "testNodes": [node("Test Plan", "P", [bundle])],
                ],
                activities: ["testRuns": [["activities": rows]]],
                hasNewerSchema: hasNewerSchema
            ),
            payloadStore: nil, faultCollector: faults
        )
        let suite = try XCTUnwrap(reader.read()?.runs.first?.testables.first?.groups.first)
        let testCase = try XCTUnwrap(suite.allTestCases.first)
        XCTAssertEqual(testCase.iterations.count, 1)
        return try XCTUnwrap(testCase.iterations.first)
    }
}
