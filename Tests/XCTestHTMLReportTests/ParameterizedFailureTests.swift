//
//  ParameterizedFailureTests.swift
//
//  Why an argument of a parameterized Swift Testing test failed (#595). The
//  modern format keeps the message under the argument, and the activities in
//  one run per argument. The reader looked for both where an unparameterized
//  test has them, so it found neither unless the first argument was the one
//  that failed.
//
//  The crafted documents have the shapes Xcode 27.1 writes.
//

import XCTest
@testable import XCTestHTMLReportCore

final class ParameterizedFailureTests: XCTestCase {
    func testAFailureOfALaterArgumentIsReported() throws {
        let iteration = try read(
            children: [
                argument("100"),
                argument("250", [message("boom", line: 7)]),
                argument("300"),
            ],
            runs: [run(["100"]), run(["250"], [failure("boom", 2)]), run(["300"])]
        )
        XCTAssertEqual(describe(iteration.activities), ["! F.swift:7: boom"])
        XCTAssertEqual(describe(iteration.steps), ["! F.swift:7: boom"])
        XCTAssertNotNil(iteration.activities.first?.start, "it claimed the activity row")
        XCTAssertEqual(iteration.status, .failed)
    }

    /// The runs need not come in the order of the arguments. The rows keep the
    /// order of the runs, as on legacy.
    func testTheSameTextOnTwoLinesStaysWithItsArgument() throws {
        let iteration = try read(
            children: [
                argument("1", [message("boom", line: 10)]),
                argument("2", [message("boom", line: 12)]),
            ],
            runs: [
                run(["2"], [step("two", 1), failure("boom", 2)]),
                run(["1"], [step("one", 1), failure("boom", 2)]),
            ]
        )
        XCTAssertEqual(
            describe(iteration.activities),
            ["two", "! F.swift:12: boom", "one", "! F.swift:10: boom"]
        )
    }

    /// `-retry-tests-on-failure` puts the messages one level further down.
    func testEveryAttemptOfAnArgumentIsReported() throws {
        let iteration = try read(
            children: [
                argument("1"),
                argument("2", [
                    repetition([message("first", line: 5)]),
                    repetition([message("second", line: 5)]),
                ]),
            ],
            runs: [
                run(["2"], [failure("first", 1)]),
                run(["1"]),
                run(["2"], [failure("second", 2)]),
            ]
        )
        XCTAssertEqual(
            describe(iteration.activities), ["! F.swift:5: first", "! F.swift:5: second"]
        )
    }

    /// The node joins several values with ", " and writes a line break as a
    /// space.
    func testRunsAreMatchedByAllTheirValues() throws {
        let iteration = try read(
            children: [
                argument(#""a, b", 1"#, [message("boom", line: 1)]),
                argument(#""c d", 1"#, [message("boom", line: 2)]),
            ],
            runs: [
                run(["\"c\nd\"", "1"], [step("c", 1), failure("boom", 2)]),
                run([#""a, b""#, "1"], [step("a", 1), failure("boom", 2)]),
            ]
        )
        XCTAssertEqual(
            describe(iteration.activities), ["c", "! F.swift:2: boom", "a", "! F.swift:1: boom"]
        )
    }

    /// Two arguments can describe themselves alike.
    func testArgumentsWithTheSameNameAreEachReportedOnce() throws {
        let iteration = try read(
            children: [
                argument("same", [message("one", line: 1)]),
                argument("same", [message("two", line: 2)]),
            ],
            runs: [run(["same"], [failure("two", 1)]), run(["same"], [failure("one", 2)])]
        )
        XCTAssertEqual(
            Set(describe(iteration.activities)), ["! F.swift:1: one", "! F.swift:2: two"]
        )
        XCTAssertEqual(iteration.activities.count, 2)
    }

    /// Should a tool not say which argument a run had, the failures are still
    /// reported, and once.
    func testRunsThatNameNoArgumentLoseNothing() throws {
        let iteration = try read(
            children: [argument("1"), argument("2", [message("boom", line: 7)])],
            runs: [run(nil), run(nil, [step("work", 1), failure("boom", 2)])]
        )
        XCTAssertEqual(describe(iteration.activities), ["work", "! F.swift:7: boom"])
    }

    func testAMessageOnTheTestItselfIsReportedOnce() throws {
        let iteration = try read(
            children: [message("boom", line: 7), argument("1"), argument("2")],
            runs: [run(["1"]), run(["2"], [failure("boom", 1)])]
        )
        XCTAssertEqual(describe(iteration.activities), ["! F.swift:7: boom"])
    }

    func testMessagesAreReportedWithoutAnyRuns() throws {
        let iteration = try read(
            children: [argument("1", [message("boom", line: 7)])], runs: []
        )
        XCTAssertEqual(describe(iteration.activities), ["! F.swift:7: boom"])
    }

    // MARK: The JUnit report

    func testJUnitGivesTheReasonInsteadOfTheStatus() throws {
        let result = try reader(
            children: [argument("1"), argument("2", [message("boom", line: 7)])],
            runs: [run(["1"]), run(["2"], [failure("boom", 1)])]
        ).read()
        let summary = try Summary(
            parsedRuns: XCTUnwrap(result).runs,
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        )
        let testCase = try XCTUnwrap(
            summary.junit(includeRunDestinationInfo: false).suites.flatMap(\.cases).first
        )
        XCTAssertEqual(
            testCase.results.filter { $0.state == .failed }.map(\.title), ["F.swift:7: boom"]
        )
    }

    // MARK: Crafted documents

    private struct CraftedClient: XCResultToolInvoking {
        let tests: Data
        let activities: Data
        /// The tests document of the newer schema, which tells known issues from
        /// failures. Empty where the tool does not have it.
        let newer: Data

        var bundleDescription: String {
            "Crafted.xcresult"
        }

        func run(_: [String]) throws -> Data {
            Data()
        }

        func run(_: [String], schemaVersion _: String) throws -> Data {
            newer
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            try JSONDecoder().decode(
                type, from: arguments.contains("activities") ? activities : tests
            )
        }
    }

    typealias JSON = [String: Any]

    func node(_ type: String, _ name: String, _ children: [JSON] = []) -> JSON {
        ["nodeType": type, "name": name, "children": children]
    }

    func argument(
        _ name: String, _ children: [JSON] = [], result: String? = nil
    ) -> JSON {
        node("Arguments", name, children)
            .merging(["result": result ?? (children.isEmpty ? "Passed" : "Failed")]) { $1 }
    }

    /// - Parameter duplicate: Which of the arguments with the same description
    ///   it is of. Xcode numbers them from the second on.
    /// - Parameter number: Its number in its own test run.
    /// - Parameter isNumberInURL: Whether its URL has that number, as from Xcode
    ///   27.3 on.
    func repetition(
        _ children: [JSON], result: String = "Failed", duplicate: Int = 0, number: Int? = nil,
        isNumberInURL: Bool = false
    ) -> JSON {
        node("Repetition", "Run", children).merging([
            "result": result,
            "nodeIdentifier": number.map { "\($0)" as Any } ?? NSNull(),
            "nodeIdentifierURL": "test://com.apple.xcode/P/T/S/t(n:)?args=73"
                + (duplicate == 0 ? "" : "&disc=\(duplicate)")
                + (isNumberInURL ? "&i=\(max(1, number ?? 1))" : ""),
        ]) { $1 }
    }

    /// Xcode gives the message of a known issue no location of its own.
    func message(_ text: String, line: Int? = nil) -> JSON {
        var message = node("Failure Message", text)
        message["sourceLocation"] = line.map { ["filePath": "/src/F.swift", "lineNumber": $0] }
        return message
    }

    /// The message of a known issue as the newer schema has it. The pinned one
    /// calls it a `Failure Message`.
    func knownIssue(_ text: String) -> JSON {
        node("Expected Failure", text)
    }

    func run(_ values: [String]?, _ activities: [JSON] = []) -> JSON {
        var run: JSON = ["activities": activities]
        run["arguments"] = values.map { $0.map { ["value": $0] } }
        return run
    }

    func step(_ title: String, _ start: Int) -> JSON {
        ["title": title, "startTime": start]
    }

    func failure(_ title: String, _ start: Int) -> JSON {
        step(title, start).merging([
            "isAssociatedWithFailure": true,
            "childActivities": [["title": "", "isAssociatedWithFailure": false]],
        ]) { $1 }
    }

    /// The row of a known issue: not flagged, but with a frame like a failure's.
    func known(_ title: String, _ start: Int) -> JSON {
        failure(title, start).merging(["isAssociatedWithFailure": false]) { $1 }
    }

    /// Reads a bundle holding one test with these children and runs.
    ///
    /// - Parameter hasNewerSchema: Whether the tool can say which messages are a
    ///   known issue's: those of `knownIssue`.
    func reader(
        children: [JSON], runs: [JSON], result: String = "Failed", hasNewerSchema: Bool = false
    ) throws -> ModernResultReader {
        let test = node("Test Case", "t(n:)", children)
            .merging(["nodeIdentifier": "S/t(n:)", "result": result]) { $1 }
        let plan = node("Test Plan", "P", [
            node("Unit test bundle", "B", [node("Test Suite", "S", [test])]),
        ])
        let newer = try JSONSerialization.data(withJSONObject: [
            "devices": [["deviceId": "D"]], "testNodes": [plan],
        ])
        let tests = try Data(
            XCTUnwrap(String(bytes: newer, encoding: .utf8)).replacingOccurrences(
                of: #""nodeType":"Expected Failure""#, with: #""nodeType":"Failure Message""#
            ).utf8
        )
        return try ModernResultReader(
            client: CraftedClient(
                tests: tests,
                activities: JSONSerialization.data(withJSONObject: ["testRuns": runs]),
                newer: hasNewerSchema ? newer : Data()
            ),
            payloadStore: nil,
            faultCollector: FaultCollector()
        )
    }

    /// The rows of all runs of the test. If an argument was repeated, each attempt
    /// is an iteration, and they are joined here in the order of their first rows.
    func read(
        children: [JSON], runs: [JSON], result: String = "Failed", hasNewerSchema: Bool = false
    ) throws -> ParsedIteration {
        let parsed = try reader(
            children: children, runs: runs, result: result, hasNewerSchema: hasNewerSchema
        ).read()
        let suite = try XCTUnwrap(parsed?.runs.first?.testables.first?.groups.first)
        let testCase = try XCTUnwrap(suite.allTestCases.first)
        let isRepeated = children.contains { child in
            (child["children"] as? [JSON])?.contains { $0["nodeType"] as? String == "Repetition" }
                == true
        }
        guard isRepeated else {
            XCTAssertEqual(testCase.iterations.count, 1)
            return try XCTUnwrap(testCase.iterations.first)
        }
        XCTAssertEqual(testCase.iterations.count, testCase.executionCount)
        let inRunOrder = testCase.iterations.enumerated().sorted {
            let starts = ($0.element.activities.first?.start, $1.element.activities.first?.start)
            return (starts.0 ?? .distantFuture, $0.offset)
                < (starts.1 ?? .distantFuture, $1.offset)
        }.map(\.element)
        return try ParsedIteration(
            iterationNumber: nil, status: XCTUnwrap(inRunOrder.first).status, duration: 0,
            activities: inRunOrder.flatMap(\.activities), steps: inRunOrder.flatMap(\.steps)
        )
    }

    func describe(_ rows: [ParsedActivity]) -> [String] {
        rows.map { ($0.isFailure ? "! " : "") + $0.title }
    }
}

// MARK: - Known issues in another run of the same argument

extension ParameterizedFailureTests {
    /// A known issue and a real failure with the same text, in two repetitions.
    /// The real one must keep its own line. The known issue has no reason, and
    /// its row stays as a plain one, as in an ordinary test.
    func testAKnownIssueInAnotherRepetitionDoesNotTakeTheFailuresRow() throws {
        let iteration = try read(
            children: [argument("2", [
                repetition([message("F.swift:12: clash")], result: "Expected Failure"),
                repetition([message("clash", line: 13)]),
            ])],
            runs: [run(["2"], [known("Expected failure", 1)]), run(["2"], [failure("clash", 2)])]
        )
        XCTAssertEqual(describe(iteration.steps), ["Expected failure", "! F.swift:13: clash"])
        XCTAssertEqual(describe(iteration.activities), ["Expected failure", "! F.swift:13: clash"])
    }

    /// The same for two arguments that describe themselves alike. Xcode writes
    /// them as repetitions, and with `-test-iterations 2` or in a merged bundle
    /// it does not list those in the order of the runs.
    func testRepetitionsAreMatchedToRunsByWhatHappenedInThem() throws {
        let knownIssue = repetition(
            [message("F.swift:15: clash")], result: "Expected Failure"
        )
        let iteration = try read(
            children: [argument("same", [
                knownIssue, repetition([message("clash", line: 16)]),
                knownIssue, repetition([message("clash", line: 16)]),
            ])],
            runs: [
                run(["same"], [known("Expected failure", 1)]),
                run(["same"], [known("Expected failure", 2)]),
                run(["same"], [failure("clash", 3)]),
                run(["same"], [failure("clash", 4)]),
            ]
        )
        let expected = [
            "Expected failure", "Expected failure",
            "! F.swift:16: clash", "! F.swift:16: clash",
        ]
        XCTAssertEqual(describe(iteration.steps), expected)
        XCTAssertEqual(describe(iteration.activities), expected)
        XCTAssertEqual(
            iteration.activities.map { $0.start?.timeIntervalSince1970 }, [1, 2, 3, 4]
        )
    }

    /// A run must not take the messages of one that failed in more ways.
    func testARunTakesTheRepetitionWithExactlyItsFailures() throws {
        let iteration = try read(
            children: [argument("same", [
                repetition([message("one", line: 1), message("two", line: 2)]),
                repetition([message("one", line: 1)]),
            ])],
            runs: [
                run(["same"], [failure("one", 1)]),
                run(["same"], [failure("one", 2), failure("two", 3)]),
            ]
        )
        XCTAssertEqual(
            describe(iteration.activities),
            ["! F.swift:1: one", "! F.swift:1: one", "! F.swift:2: two"]
        )
    }

    /// One failure's text can be the end of another's, with the location in the
    /// text, as Xcode 26 has it, or apart from it.
    func testARunIsNotMatchedByTheEndOfAnotherFailuresText() throws {
        for inText in [true, false] {
            func located(_ text: String, _ line: Int) -> JSON {
                inText ? message("F.swift:\(line): \(text)") : message(text, line: line)
            }
            let iteration = try read(
                children: [argument("same", [
                    repetition([located("prefix one", 1)]), repetition([located("one", 2)]),
                ])],
                runs: [
                    run(["same"], [failure("one", 1)]), run(["same"], [failure("prefix one", 2)]),
                ]
            )
            XCTAssertEqual(
                describe(iteration.activities), ["! F.swift:2: one", "! F.swift:1: prefix one"]
            )
        }
    }

    /// Two runs that differ only in their known issue.
    func testAKnownIssueTellsRunsApart() throws {
        let iteration = try read(
            children: [argument("same", [
                repetition([message("boom", line: 10), message("known A")]),
                repetition([message("boom", line: 20), message("known B")]),
            ])],
            runs: [
                run(["same"], [known("known B", 1), failure("boom", 2)]),
                run(["same"], [known("known A", 3), failure("boom", 4)]),
            ]
        )
        XCTAssertEqual(describe(iteration.steps), ["! F.swift:20: boom", "! F.swift:10: boom"])
    }

    /// The row of a known issue given no reason fits any known issue, so it
    /// must not take the messages of one that is named.
    func testANamedKnownIssueIsMatchedFirst() throws {
        let iteration = try read(
            children: [argument("same", [
                repetition([message("boom", line: 10), message("known A")]),
                repetition([message("boom", line: 20), message("Issue recorded")]),
            ])],
            runs: [
                run(["same"], [known("Expected failure", 1), failure("boom", 2)]),
                run(["same"], [known("known A", 3), failure("boom", 4)]),
            ]
        )
        XCTAssertEqual(
            describe(iteration.activities).filter { $0.hasSuffix("boom") },
            ["! F.swift:20: boom", "! F.swift:10: boom"]
        )
    }

    /// A known issue's reason can open with what looks like a location.
    func testAReasonThatLooksLikeALocationIsKeptWhole() throws {
        let iteration = try read(
            children: [argument("same", [
                repetition([message("boom", line: 10), message("Ticket:123: reason")]),
                repetition([message("boom", line: 20), message("reason")]),
            ])],
            runs: [
                run(["same"], [known("reason", 1), failure("boom", 2)]),
                run(["same"], [known("Ticket:123: reason", 3), failure("boom", 4)]),
            ]
        )
        XCTAssertEqual(describe(iteration.steps), ["! F.swift:20: boom", "! F.swift:10: boom"])
    }

    /// Two arguments with the same description that fail with the same text, in
    /// a test that ran twice. Nothing but the order tells their runs apart, and
    /// only the number in the URL gives the order.
    func testRepeatedArgumentsWithTheSameNameKeepTheirOwnLines() throws {
        let first = repetition([message("boom", line: 6)])
        let second = repetition([message("boom", line: 7)], duplicate: 1)
        let iteration = try read(
            children: [argument("same", [first, second, first, second])],
            runs: (1 ... 4).map { run(["same"], [failure("boom", $0)]) }
        )
        XCTAssertEqual(describe(iteration.activities), [
            "! F.swift:6: boom", "! F.swift:6: boom", "! F.swift:7: boom", "! F.swift:7: boom",
        ])
    }

    /// One of the two has a known issue with the text of a real failure of the
    /// other. That failure must not be lost, whichever of them comes first.
    func testARealFailureIsNotTakenForAKnownIssueOfTheOtherArgument() throws {
        for realFirst in [true, false] {
            let real = repetition(
                [message("A", line: 6), message("B", line: 7)], duplicate: realFirst ? 0 : 1
            )
            let mixed = repetition(
                [message("B", line: 10), message("F.swift:9: A")], duplicate: realFirst ? 1 : 0
            )
            let realRun = run(["same"], [failure("A", 1), failure("B", 2)])
            let mixedRun = run(["same"], [known("Expected failure", 1), failure("B", 2)])
            let iteration = try read(
                children: [argument(
                    "same", realFirst ? [real, mixed, real, mixed] : [mixed, real, mixed, real]
                )],
                runs: realFirst
                    ? [realRun, realRun, mixedRun, mixedRun]
                    : [mixedRun, mixedRun, realRun, realRun]
            )
            let ofReal = ["! F.swift:6: A", "! F.swift:7: B"]
            let ofMixed = ["! F.swift:10: B"]
            XCTAssertEqual(
                describe(iteration.steps),
                realFirst
                    ? ofReal + ofReal + ofMixed + ofMixed : ofMixed + ofMixed + ofReal + ofReal,
                "real failure first: \(realFirst)"
            )
        }
    }

    /// A warning has the row of a known issue but no message.
    func testAWarningDoesNotLetARunTakeAnothersMessages() throws {
        let warning = known("soft", 1)
        let iteration = try read(
            children: [argument("same", [
                repetition([message("A", line: 14), message("B", line: 15)]),
                repetition([message("A", line: 17)], duplicate: 1),
            ])],
            runs: [
                run(["same"], [warning, failure("A", 2)]),
                run(["same"], [warning, failure("A", 3), failure("B", 4)]),
            ]
        )
        XCTAssertEqual(describe(iteration.activities), [
            "soft", "! F.swift:17: A", "soft", "! F.swift:14: A", "! F.swift:15: B",
        ])
    }

    /// `withKnownIssue(isIntermittent: true)` that happened once and not again.
    func testAPassingTestWithAKnownIssueHasNoFailureRow() throws {
        let iteration = try read(
            children: [argument("2", [
                repetition([message("flaky")], result: "Expected Failure"),
                repetition([], result: "Passed"),
            ], result: "Passed")],
            runs: [run(["2"], [known("flaky", 1)]), run(["2"], [step("work", 2)])],
            result: "Passed"
        )
        XCTAssertEqual(describe(iteration.steps), ["work"])
        XCTAssertEqual(describe(iteration.activities), ["work"])
    }

    /// Nor when the runs do not say which argument they had.
    func testAKnownIssueThatCannotBePlacedIsNotReportedAsAFailure() throws {
        let iteration = try read(
            children: [
                argument("1", [message("flaky")], result: "Expected Failure"),
                argument("2", result: "Passed"),
            ],
            runs: [run(nil, [step("work", 1)]), run(nil)],
            result: "Passed"
        )
        XCTAssertEqual(describe(iteration.activities), ["work"])
    }

    /// A crash leaves a message and no row to go with it.
    func testAFailureWithoutARowIsReportedInItsOwnRun() throws {
        let iteration = try read(
            children: [
                argument("1", [message("Crash")]),
                argument("2", [message("boom", line: 7)]),
            ],
            runs: [run(["1"], [step("one", 1)]), run(["2"], [failure("boom", 2)])]
        )
        XCTAssertEqual(describe(iteration.activities), ["one", "! Crash", "! F.swift:7: boom"])
    }
}
