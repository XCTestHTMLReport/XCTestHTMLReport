//
//  FailureNestingTests.swift
//
//  A failure is drawn inside the step it happened in (#323).
//
//  Each scenario below is written once and served to both readers in their own
//  format, so a test states the tree once and holds both to it. The two
//  encodings were copied from bundles Xcode 27.1 wrote for a macOS package with
//  these same shapes: modern nests a flagged row in the step, legacy lists the
//  failure separately and names it in the innermost step's `failureSummaryIDs`.
//

import XCResultKit
import XCTest
@testable import XCTestHTMLReportCore

final class FailureNestingTests: XCTestCase {
    // MARK: - Where a failure is drawn

    func testAFailureIsDrawnInTheInnermostStepItHappenedIn() throws {
        try assertSteps(
            [
                .step("Outer", 1, [
                    .step("Before", 2),
                    .step("Inner", 3, [.failure("boom", 3)]),
                    .step("After", 4),
                ]),
                .step("Next", 5),
            ],
            [
                "Outer",
                "  Before",
                "  Inner",
                "    ! boom",
                "  After",
                "Next",
            ]
        )
    }

    /// Same start as the sub-step before it: the sub-step goes first, which is
    /// the tie rule the top level has always had.
    func testSeveralFailuresInOneStepKeepTheirOrderAmongItsSubSteps() throws {
        try assertSteps(
            [.step("Outer", 1, [
                .failure("one", 1),
                .step("Middle", 2, [.failure("two", 2)]),
                .failure("three", 2),
                .failure("same", 3),
                .failure("same", 3),
            ])],
            [
                "Outer",
                "  ! one",
                "  Middle",
                "    ! two",
                "  ! three",
                "  ! same",
                "  ! same",
            ]
        )
    }

    func testAFailureInNoStepStaysAtTheTopLevel() throws {
        try assertSteps(
            [
                .failure("first", 1),
                .step("Step", 2, [.failure("inside", 2)]),
                .failure("last", 3),
            ],
            ["! first", "Step", "  ! inside", "! last"]
        )
    }

    func testFailuresInSetUpAndTearDownAreDrawnInTheirOwnSteps() throws {
        try assertSteps(
            [
                .step("Set Up", 1, [.step("Prepare", 2, [.failure("not ready", 2)])]),
                .step("Body", 3),
                .step("Tear Down", 4, [.failure("left a mess", 5)]),
            ],
            [
                "Set Up",
                "  Prepare",
                "    ! not ready",
                "Body",
                "Tear Down",
                "  ! left a mess",
            ]
        )
    }

    // MARK: - Expected failures

    func testAnExpectedFailureIsNotDrawn() throws {
        try assertSteps(
            [.step("Known bug", 1, [.expected("known", 1)])],
            ["Known bug"],
            result: .expectedFailure
        )
    }

    /// The modern documents list the `XCTExpectFailure` text of a test that
    /// also really failed among its failure messages, with nothing to tell it
    /// apart but an unflagged row of the same title.
    func testAnExpectedFailureBesideARealOneIsNotDrawn() throws {
        try assertSteps(
            [
                .step("Known bug", 1, [.expected("known", 1)]),
                .step("Real bug", 2, [.failure("boom", 2)]),
            ],
            ["Known bug", "Real bug", "  ! boom"]
        )
    }

    /// A step may be named exactly like the expected failure inside it. Only
    /// the failure's own row goes, not the step and the real failure in it.
    func testAStepNamedLikeItsExpectedFailureKeepsItsRealOne() throws {
        try assertSteps(
            [.step("known", 1, [.expected("known", 1), .failure("boom", 2)])],
            ["known", "  ! boom"]
        )
    }

    /// Same name again, and this step holds nothing but an attachment, so
    /// neither its title nor its lack of rows tells it from the failure's row.
    func testAStepWithEvidenceNamedLikeALaterExpectedFailureIsKept() throws {
        try assertSteps(
            [
                .evidence("known", 1),
                .step("S", 2, [.expected("known", 2)]),
                .failure("boom", 3),
            ],
            ["known +attachment", "S", "! boom"]
        )
    }

    /// An attachment also has an empty row of its own, starting when its step's
    /// other content may start. A sub-step emptied by hiding what was in it
    /// looks the same, and must not be dropped for it.
    func testHidingAnExpectedFailureNeverRemovesTheStepItWasIn() throws {
        try assertSteps(
            [
                .step("Checkout", 1, [
                    .step("Pay by card", 1, [.expected("known", 1)]),
                    .step("Pay later", 1, [.step("Confirm", 1, [.expected(nil, 1)])]),
                ], attachment: true),
                .failure("boom", 2),
            ],
            ["Checkout +attachment", "  Pay by card", "  Pay later", "    Confirm", "! boom"]
        )
    }

    /// With no reason given, the row is called "Expected failure" and Xcode 26.6
    /// has no message. That of 27.1 is in `ExpectedFailureReasonTests`.
    func testAnExpectedFailureWithNoReasonBesideARealOneIsNotDrawn() throws {
        try assertSteps(
            [
                .evidence("Expected failure", 1),
                .step("S", 2, [.expected(nil, 2), .expected("known", 2)]),
                .failure("boom", 3),
            ],
            ["Expected failure +attachment", "S", "! boom"]
        )
    }

    /// Rows that do not pair off exactly with the messages are not certain to
    /// be expected failures. All of it stays: an extra row costs less than a
    /// lost step.
    func testRowsThatCannotBeToldApartAreAllKept() throws {
        let rows: [Row] = [
            .step("S", 1, [.expected("known", 1), .expected("known", 2)]),
            .failure("boom", 3),
        ]
        let modern = try modernIteration(rows, result: .failed, droppingLastMessage: true)
        XCTAssertEqual(
            outline(modern.steps), ["S", "  known", "  known", "! boom", "! known"]
        )
    }

    /// The type is stated by newer tools only, and settles it when it is there.
    func testARowWithAnActivityTypeIsNeverAnExpectedFailure() throws {
        let frame = #""childActivities":[{"title":""}]"#
        func isExpected(_ fields: String) throws -> Bool {
            let node = try JSONDecoder().decode(
                ActivityNode.self,
                from: Data("{\"title\":\"known\",\"startTime\":1,\(fields)}".utf8)
            )
            return ModernResultReader(
                client: CraftedClient(tests: [:], activities: [:]), payloadStore: nil,
                faultCollector: FaultCollector()
            ).isExpectedFailureRow(node)
        }
        XCTAssertTrue(try isExpected(frame))
        XCTAssertFalse(try isExpected(#""activityType":"userCreated","# + frame))
        XCTAssertFalse(try isExpected(#""isAssociatedWithFailure":true,"# + frame))
        XCTAssertFalse(try isExpected(#""childActivities":[]"#), "no frame")
        XCTAssertFalse(
            try isExpected(#""attachments":[{"uuid":"A"}],"# + frame),
            "its attachment, and the fault if that has no payload, would go with it"
        )
        XCTAssertFalse(
            try isExpected(
                #""childActivities":[{"title":""},{"title":"sub-step","startTime":2}]"#
            ),
            "holds a row that would be lost with it"
        )
    }

    // MARK: - Retries and arguments

    func testEachRepetitionOfARealRetryNestsItsOwnFailure() throws {
        for backend in [ResultBackend.legacy, .modern] {
            let retried = try iterations(
                of: "RetryTests/testRetryOnFailure()", in: "RetryResults", backend: backend
            )
            XCTAssertEqual(retried.count, 2)
            let step = try XCTUnwrap(
                retried[0].steps.first { $0.title == "Retryable Activity" }
            )
            XCTAssertEqual(step.subActivities.filter(\.isFailure).count, 1, "\(backend)")
            XCTAssertEqual(
                flattened(retried[0].steps).filter(\.isFailure).count, 1,
                "\(backend): the failure is drawn once"
            )
            XCTAssertFalse(flattened(retried[1].steps).contains(where: \.isFailure))
        }
    }

    func testMergingAndRenumberingIterationsKeepTheirSteps() {
        let nested = ParsedIteration(
            iterationNumber: nil, status: .failed, duration: 1,
            activities: [], steps: [SyntheticResult.activity(title: "step")]
        )
        XCTAssertEqual(
            LegacyResultReader.mergingArgumentExecutions([nested, nested])
                .map { $0.steps.map(\.title) },
            [["step", "step"]]
        )
        let numbered = ParsedIteration(
            iterationNumber: 1, status: .failed, duration: 1,
            activities: [], steps: nested.steps
        )
        XCTAssertEqual(
            LegacyResultReader.strippingLoneIterationNumber([numbered])
                .map { $0.steps.map(\.title) },
            [["step"]]
        )
    }

    // MARK: - Rendering

    func testTheReportOpensTheStepsThatHoldAFailureAndOnlyThose() {
        let html = html(rendering: nestedIteration)

        XCTAssertEqual(
            occurrences(of: "boom", in: html), 2,
            "once in the steps, once in the failure digest"
        )
        // Outer and Inner hold the failure, so both are red and both start
        // open; "Before" is neither, and the failure row holds nothing.
        XCTAssertEqual(
            occurrences(of: "<div class=\"activity activity-assertion-failure ", in: html), 3
        )
        XCTAssertEqual(
            occurrences(of: "class=\"sub-activities\" style=\"display: block\"", in: html), 2
        )
        XCTAssertEqual(
            occurrences(of: "class=\"attachments\" style=\"display: block\"", in: html), 2,
            "`toggle` flips both panels, so they must start in the same state"
        )
    }

    /// Line breaks and special characters reach both reports from either reader
    /// (#155). Only the failure's own row is marked to show them: the step
    /// around it is red as well, but its name is not a message.
    func testAMultilineMessageReachesBothReportsWhole() throws {
        let message = "Expected: <100> & \"x\" 'y'\n      Which is: -300\n\tTo be: 400"
        let rows: [Row] = [.step("Outer", 1, [.failure(message, 1)])]
        for iteration in try [
            legacyIteration(rows, result: .failed),
            modernIteration(rows, result: .failed),
        ] {
            let title = try XCTUnwrap(iteration.activities.first(where: \.isFailure)).title
            XCTAssertTrue(title.hasSuffix(message), title)

            let summary = summary(of: iteration)
            XCTAssertEqual(
                try parsedFailureMessages(
                    in: summary.junit(includeRunDestinationInfo: false).xmlString
                ),
                [title]
            )

            let html = summary.generatedHtmlReport()
            let escaped = title.stringByEscapingXMLChars
            XCTAssertTrue(html.contains("<span class=\"digest-message\">\(escaped)</span>"))
            XCTAssertTrue(html.contains("<span class=\"row-name\">\(escaped)</span>"))
            XCTAssertEqual(occurrences(of: " failure-message ", in: html), 1)
        }
    }

    /// `--json` and JUnit are read by other tools and keep the flat timeline.
    func testJsonAndJUnitKeepTheFlatTimeline() {
        let summary = summary(of: nestedIteration)

        let flat = ParsedIteration(
            iterationNumber: nil, status: .failed, duration: 1,
            activities: nestedIteration.activities
        )
        XCTAssertEqual(
            summary.generatedJsonReport(), self.summary(of: flat).generatedJsonReport()
        )
        let junit = summary.junit(includeRunDestinationInfo: false).xmlString
        XCTAssertEqual(
            junit, self.summary(of: flat).junit(includeRunDestinationInfo: false).xmlString
        )
        XCTAssertTrue(junit.contains("<failure message='boom'>"), "not indented under a step")
    }
}

// MARK: - Scenarios

private extension FailureNestingTests {
    /// What a test did, in neither reader's format.
    enum Row {
        case step(String, Int, [Row] = [], attachment: Bool = false)
        case failure(String, Int)
        /// The reason given to `XCTExpectFailure`, if any.
        case expected(String?, Int)

        /// A step holding one attachment and nothing else.
        static func evidence(_ title: String, _ start: Int) -> Row {
            .step(title, start, attachment: true)
        }
    }

    var nestedIteration: ParsedIteration {
        let failure = ParsedActivity(
            title: "boom", isFailure: true, start: nil, attachments: [], subActivities: []
        )
        func outer(_ inner: [ParsedActivity]) -> ParsedActivity {
            SyntheticResult.activity(title: "Outer", subActivities: [
                SyntheticResult.activity(title: "Before"),
                SyntheticResult.activity(title: "Inner", subActivities: inner),
            ])
        }
        return ParsedIteration(
            iterationNumber: nil, status: .failed, duration: 1,
            activities: [outer([]), failure], steps: [outer([failure])]
        )
    }

    func assertSteps(
        _ rows: [Row],
        _ expected: [String],
        result: ParsedStatus = .failed,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let legacy = try legacyIteration(rows, result: result)
        let modern = try modernIteration(rows, result: result)
        XCTAssertEqual(outline(legacy.steps), expected, "legacy", file: file, line: line)
        XCTAssertEqual(outline(modern.steps), expected, "modern", file: file, line: line)

        // The published timeline still has every failure at the top level.
        for iteration in [legacy, modern] {
            XCTAssertFalse(
                flattened(iteration.activities.flatMap(\.subActivities))
                    .contains(where: \.isFailure),
                file: file, line: line
            )
        }
    }

    /// One line per row, `!` for a failure. The readers word a failure's
    /// location differently (a declared loss), so only the message is kept.
    func outline(_ rows: [ParsedActivity], depth: Int = 0) -> [String] {
        rows.flatMap { row -> [String] in
            let message = row.title.components(separatedBy: ":").last ?? ""
            let title = row.isFailure
                ? "! " + message.trimmingCharacters(in: .whitespaces) : row.title
            let evidence = row.attachments.isEmpty ? "" : " +attachment"
            return [String(repeating: "  ", count: depth) + title + evidence]
                + outline(row.subActivities, depth: depth + 1)
        }
    }

    func flattened(_ rows: [ParsedActivity]) -> [ParsedActivity] {
        rows.flatMap { [$0] + flattened($0.subActivities) }
    }

    func iterations(
        of identifier: String, in fixture: String, backend: ResultBackend
    ) throws -> [ParsedIteration] {
        let url = try XCTUnwrap(
            Bundle.testBundle.url(forResource: fixture, withExtension: "xcresult")
        )
        let faults = FaultCollector()
        let reader: ResultReader = backend == .legacy
            ? LegacyResultReader(file: ResultFile(url: url, faultCollector: faults))
            : ModernResultReader(
                client: XCResultToolClient(bundleURL: url), payloadStore: nil,
                faultCollector: faults
            )
        let groups = try XCTUnwrap(reader.read()).runs.flatMap(\.testables).flatMap(\.groups)
        return try XCTUnwrap(
            groups.flatMap(\.allTestCases).first { $0.identifier == identifier }
        ).iterations
    }

    func summary(of iteration: ParsedIteration) -> Summary {
        let test = SyntheticResult.testCase(name: "t()", iterations: [iteration])
        let group = ParsedGroup(
            name: "S", identifier: "S", duration: 1, children: [.testCase(test)]
        )
        return Summary(
            parsedRuns: [ParsedRun(
                destination: SyntheticResult.parsedRun.destination,
                logReference: nil,
                testables: [ParsedTestable(targetName: "T", groups: [group])]
            )],
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        )
    }

    func html(rendering iteration: ParsedIteration) -> String {
        summary(of: iteration).generatedHtmlReport()
    }

    func occurrences(of needle: String, in haystack: String) -> Int {
        haystack.components(separatedBy: needle).count - 1
    }
}

// MARK: - Modern encoding

private extension FailureNestingTests {
    struct CraftedClient: XCResultToolInvoking {
        let tests: Any
        let activities: Any

        var bundleDescription: String {
            "Crafted.xcresult"
        }

        func run(_: [String]) throws -> Data {
            Data()
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            let document = arguments.contains("activities") ? activities : tests
            return try JSONDecoder().decode(
                type, from: JSONSerialization.data(withJSONObject: document)
            )
        }
    }

    func modernIteration(
        _ rows: [Row], result: ParsedStatus, droppingLastMessage: Bool = false
    ) throws -> ParsedIteration {
        var messages: [[String: Any]] = []
        func node(_ row: Row) -> [String: Any] {
            // Every failure carries a childless, untimed row naming its frame.
            let frame: [[String: Any]] = [["title": ""]]
            switch row {
            case let .step(title, start, children, attachment):
                // Only the step a failure happened in is flagged, not the ones
                // around it.
                let failed = children.contains {
                    if case .failure = $0 {
                        return true
                    }
                    return false
                }
                var step: [String: Any] = [
                    "title": title, "startTime": start,
                ]
                var below = children.map(node)
                step["isAssociatedWithFailure"] = failed ? true : nil
                if attachment {
                    // The untitled child is the attachment's shadow.
                    below.insert(["title": "", "startTime": start], at: 0)
                    step["attachments"] = [
                        ["uuid": "A", "payloadId": "P", "timestamp": start] as [String: Any],
                    ]
                }
                step["childActivities"] = below
                return step
            case let .failure(title, start):
                messages.append([
                    "nodeType": "Failure Message", "name": title,
                    "sourceLocation": ["filePath": "/x/F.swift", "lineNumber": 1],
                ])
                return [
                    "title": title, "startTime": start, "isAssociatedWithFailure": true,
                    "childActivities": frame,
                ]
            case let .expected(reason, start):
                // Without schema 0.2.0, as here, there is none without a reason.
                if let reason {
                    messages.append(["nodeType": "Failure Message", "name": reason])
                }
                return [
                    "title": reason ?? "Expected failure", "startTime": start,
                    "childActivities": frame,
                ]
            }
        }
        let activities = rows.map(node)
        if droppingLastMessage {
            let last = messages.lastIndex { $0["sourceLocation"] == nil }
            try messages.remove(at: XCTUnwrap(last))
        }
        let test: [String: Any] = [
            "nodeType": "Test Case", "name": "t()", "nodeIdentifier": "S/t()",
            "result": result == .expectedFailure ? "Expected Failure" : "Failed",
            "children": messages,
        ]
        let suite: [String: Any] = [
            "nodeType": "Test Suite", "name": "S", "children": [test],
        ]
        let bundle: [String: Any] = [
            "nodeType": "Unit test bundle", "name": "B", "children": [suite],
        ]
        let reader = ModernResultReader(
            client: CraftedClient(
                tests: [
                    "devices": [[
                        "deviceId": "D", "deviceName": "Mac", "modelName": "Mac",
                        "osVersion": "1.0",
                    ]],
                    "testNodes": [[
                        "nodeType": "Test Plan", "name": "P", "children": [bundle],
                    ] as [String: Any]],
                ] as [String: Any],
                activities: ["testRuns": [["activities": activities]]]
            ),
            payloadStore: nil,
            faultCollector: FaultCollector()
        )
        let groups = try XCTUnwrap(reader.read()).runs.flatMap(\.testables).flatMap(\.groups)
        return try XCTUnwrap(groups.flatMap(\.allTestCases).first?.iterations.first)
    }
}

// MARK: - Legacy encoding

private extension FailureNestingTests {
    func legacyIteration(_ rows: [Row], result: ParsedStatus) throws -> ParsedIteration {
        typealias Object = [String: AnyObject]
        func value(_ type: String, _ value: String) -> AnyObject {
            ["_type": ["_name": type], "_value": value] as AnyObject
        }
        func array(_ values: [AnyObject]) -> AnyObject {
            ["_type": ["_name": "Array"], "_values": values] as AnyObject
        }
        func date(_ second: Int) -> AnyObject {
            value("Date", "2026-12-23T00:00:0\(second).000+0000")
        }

        var failures: [AnyObject] = []
        // The step itself, or nil for a failure, which is filed separately.
        func step(_ row: Row) -> AnyObject? {
            guard case let .step(title, start, children, attachment) = row else {
                return nil
            }
            let attachments: [AnyObject] = attachment ? [[
                "_type": ["_name": "ActionTestAttachment"] as AnyObject,
                "uniformTypeIdentifier": value("String", "public.plain-text"),
                "lifetime": value("String", "keepAlways"),
                "inActivityIdentifier": value("Int", "1"),
                "payloadSize": value("Int", "1"),
            ] as AnyObject] : []
            return [
                "_type": ["_name": "ActionTestActivitySummary"] as AnyObject,
                "title": value("String", title),
                "activityType": value(
                    "String", "com.apple.dt.xctest.activity-type.userCreated"
                ),
                "uuid": value("String", title),
                "start": date(start),
                "attachments": array(attachments),
                "failureSummaryIDs": array(children.compactMap(file)),
                "subactivities": array(children.compactMap(step)),
            ] as AnyObject
        }
        // Files a failure and returns its id.
        func file(_ row: Row) -> AnyObject? {
            guard case let .failure(title, start) = row else {
                return nil
            }
            let id = value("String", "failure-\(failures.count)")
            failures.append([
                "_type": ["_name": "ActionTestFailureSummary"] as AnyObject,
                "message": value("String", title),
                "fileName": value("String", "/x/F.swift"),
                "lineNumber": value("Int", "1"),
                "uuid": id,
                "issueType": value("String", "Assertion Failure"),
                "timestamp": date(start),
            ] as AnyObject)
            return id
        }

        _ = rows.compactMap(file)
        let steps = rows.compactMap(step)
        let document: Object = [
            "testStatus": value("String", "Failure"),
            "activitySummaries": array(steps),
            "failureSummaries": array(failures),
        ]
        let summary = try XCTUnwrap(ActionTestSummary(document))
        XCTAssertEqual(summary.failureSummaries.count, failures.count, "crafted wrong")
        let reader = LegacyResultReader(
            file: ResultFile(
                url: URL(fileURLWithPath: "/nonexistent.xcresult"),
                faultCollector: FaultCollector()
            )
        )
        return reader.iteration(from: summary, status: result, duration: 1)
    }
}
