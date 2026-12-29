//
//  ParameterizedFailureTests+RunOrder.swift
//
//  Runs of one argument, or of arguments with the same description, that fail
//  with the same text (#599). Each has to keep its own line. The numbers of the
//  repetitions say where the two documents list them in the same order.
//
//  The shapes are those of bundles Xcode 27.1 wrote.
//

import XCTest
@testable import XCTestHTMLReportCore

extension ParameterizedFailureTests {
    /// Xcode writes a warning beside the messages, not as one of them.
    private func warning(_ text: String) -> JSON {
        node("Runtime Warning", text)
    }

    private func lines(_ iteration: ParsedIteration) -> [String] {
        XCTAssertEqual(
            describe(iteration.steps).filter { $0.hasPrefix("!") },
            describe(iteration.activities).filter { $0.hasPrefix("!") }
        )
        return describe(iteration.activities)
    }

    // MARK: One test run

    /// With an older Xcode nothing may say that the row is a warning's.
    func testAnAttemptWithAWarningKeepsItsLine() throws {
        for warnings in [[warning("soft")], []] {
            let iteration = try read(
                children: [argument("1", [
                    repetition([message("boom", line: 9)] + warnings, number: 1),
                    repetition([message("boom", line: 11)], number: 2),
                ])],
                runs: [
                    run(["1"], [known("soft", 1), failure("boom", 2)]),
                    run(["1"], [failure("boom", 3)]),
                ]
            )
            XCTAssertEqual(lines(iteration), ["soft", "! F.swift:9: boom", "! F.swift:11: boom"])
        }
    }

    /// Through Xcode 26 the message of a known issue looks like a failure's.
    func testAnOlderKnownIssueDoesNotTakeTheLineOfALaterAttempt() throws {
        let iteration = try read(
            children: [argument("1", [
                repetition(
                    [message("F.swift:3: other"), message("F.swift:2: clash")], number: 1
                ),
                repetition(
                    [message("F.swift:5: clash"), message("F.swift:6: other")], number: 2
                ),
            ])],
            runs: [
                run(["1"], [known("Expected failure", 1), failure("other", 2)]),
                run(["1"], [failure("clash", 3), failure("other", 4)]),
            ]
        )
        XCTAssertEqual(
            describe(iteration.steps), [
                "! F.swift:3: other",
                "! F.swift:5: clash",
                "! F.swift:6: other",
            ]
        )
    }

    /// In a serialized suite all runs of the first argument end before those of
    /// the second.
    func testRepeatedArgumentsWithTheSameNameInASerializedSuite() throws {
        for isInURL in [false, true] {
            func failed(at line: Int, duplicate: Int = 0, number: Int) -> JSON {
                repetition(
                    [message("boom", line: line)], duplicate: duplicate, number: number,
                    isNumberInURL: isInURL
                )
            }
            let iteration = try read(
                children: [argument("same", [
                    failed(at: 11, number: 1), failed(at: 21, duplicate: 1, number: 1),
                    failed(at: 12, number: 2), failed(at: 22, duplicate: 1, number: 2),
                ])],
                runs: (1 ... 4).map { run(["same"], [failure("boom", $0)]) }
            )
            XCTAssertEqual(
                lines(iteration), [11, 12, 21, 22].map { "! F.swift:\($0): boom" },
                "number in the URL: \(isInURL)"
            )
        }
    }

    /// In parallel they end in any order, and both documents list them so.
    func testArgumentsWithTheSameNameThatRanInParallel() throws {
        for numbers in [[0, 0, 0, 0], [1, 1, 2, 2]] {
            let iteration = try read(
                children: [argument("same", [
                    repetition([message("boom", line: 21)], duplicate: 1, number: numbers[0]),
                    repetition([message("boom", line: 11)], number: numbers[1]),
                    repetition([message("boom", line: 12)], number: numbers[2]),
                    repetition([message("boom", line: 22)], duplicate: 1, number: numbers[3]),
                ])],
                runs: (1 ... 4).map { run(["same"], [failure("boom", $0)]) }
            )
            XCTAssertEqual(
                lines(iteration), [21, 11, 12, 22].map { "! F.swift:\($0): boom" }, "\(numbers)"
            )
        }
    }

    // MARK: Merged bundles

    /// The numbers say that there is no order to go by, but the warning tells
    /// the runs apart.
    func testAWarningTellsMergedRunsApart() throws {
        let iteration = try read(
            children: [argument("1", [
                repetition([message("boom", line: 9), warning("soft")], number: 1),
                repetition([message("boom", line: 11)], number: 1),
            ])],
            runs: [
                run(["1"], [failure("boom", 1)]),
                run(["1"], [known("soft", 2), failure("boom", 3)]),
            ]
        )
        XCTAssertEqual(lines(iteration), ["! F.swift:11: boom", "soft", "! F.swift:9: boom"])
    }

    /// Xcode writes one node without their texts for two or more warnings.
    func testSeveralWarningsTellMergedRunsApart() throws {
        for (others, rows) in [([], []), ([warning("soft")], [known("soft", 1)])] {
            let iteration = try read(
                children: [argument("1", [
                    repetition(
                        [message("boom", line: 9), warning("Multiple Runtime Warnings")], number: 1
                    ),
                    repetition([message("boom", line: 11)] + others, number: 1),
                ])],
                runs: [
                    run(["1"], rows + [failure("boom", 2)]),
                    run(["1"], [known("soft", 3), known("soft", 4), failure("boom", 5)]),
                ]
            )
            XCTAssertEqual(
                lines(iteration),
                rows.map { _ in "soft" }
                    + ["! F.swift:11: boom", "soft", "soft", "! F.swift:9: boom"]
            )
        }
    }

    /// The node for several warnings fits most runs, so it must not take one of a
    /// result that names its warning and its known issue.
    func testANamedWarningIsMatchedBeforeSeveral() throws {
        let iteration = try read(
            children: [argument("1", [
                repetition(
                    [message("boom", line: 9), warning("Multiple Runtime Warnings")], number: 1
                ),
                repetition(
                    [message("boom", line: 11), warning("soft"), knownIssue("why")], number: 1
                ),
            ])],
            runs: [
                run(["1"], [known("why", 1), known("soft", 2), failure("boom", 3)]),
                run(["1"], [known("soft", 4), known("soft", 5), failure("boom", 6)]),
            ],
            hasNewerSchema: true
        )
        XCTAssertEqual(
            lines(iteration).filter { $0.hasSuffix("boom") },
            ["! F.swift:11: boom", "! F.swift:9: boom"]
        )
    }

    /// The first run fits both results, the second only the one listed first.
    func testARunLeavesTheOnlyResultThatFitsAnother() throws {
        let several = warning("Multiple Runtime Warnings")
        let iteration = try read(
            children: [argument("1", [
                repetition([message("boom", line: 7), several], number: 1),
                repetition([message("boom", line: 9), several, knownIssue("why")], number: 1),
            ])],
            runs: [
                run(["1"], [
                    known("why", 1), known("soft", 2), known("soft", 3), failure("boom", 4),
                ]),
                run(["1"], [known("soft", 5), known("soft", 6), failure("boom", 7)]),
            ],
            hasNewerSchema: true
        )
        XCTAssertEqual(
            lines(iteration).filter { $0.hasSuffix("boom") },
            ["! F.swift:9: boom", "! F.swift:7: boom"]
        )
    }

    /// The row of a known issue without a reason does not have its text, so a
    /// row that has it is a warning's.
    func testAWarningWithTheTextOfAKnownIssueKeepsItsRow() throws {
        let several = warning("Multiple Runtime Warnings")
        let iteration = try read(
            children: [argument("1", [
                repetition(
                    [message("boom", line: 9), several, knownIssue("F.swift:3: mild")], number: 1
                ),
                repetition([
                    message("boom", line: 11), several,
                    knownIssue("F.swift:4: mild"), knownIssue("why"),
                ], number: 1),
            ])],
            runs: [
                run(["1"], [
                    known("mild", 1), known("soft", 2), known("Expected failure", 3),
                    failure("boom", 4),
                ]),
                run(["1"], [
                    known("why", 5), known("soft", 6), known("soft", 7),
                    known("Expected failure", 8), failure("boom", 9),
                ]),
            ],
            hasNewerSchema: true
        )
        XCTAssertEqual(
            lines(iteration).filter { $0.hasSuffix("boom") },
            ["! F.swift:9: boom", "! F.swift:11: boom"]
        )
    }

    /// A warning that no run has a row of must not keep a run from its result.
    func testAWarningWithoutARowIsNoDifference() throws {
        for name in ["soft", "Multiple Runtime Warnings"] {
            let iteration = try read(
                children: [argument("1", [
                    repetition([message("boom", line: 9), warning(name)], number: 1),
                    repetition([message("boom", line: 11)], number: 1),
                ])],
                runs: [run(["1"], [failure("boom", 1)]), run(["1"], [failure("boom", 2)])]
            )
            XCTAssertEqual(lines(iteration), ["! F.swift:9: boom", "! F.swift:11: boom"], name)
        }
    }

    /// The rows of the known issues are no rows of the warnings, which have none
    /// here (#645).
    func testKnownIssuesAreNoRowsOfSeveralWarnings() throws {
        let iteration = try read(
            children: [argument("1", [
                repetition([
                    message("boom", line: 9), warning("Multiple Runtime Warnings"),
                    knownIssue("why"), knownIssue("how"),
                ], number: 1),
                repetition([message("boom", line: 11)], number: 1),
            ])],
            runs: [
                run(["1"], [failure("boom", 1)]),
                run(["1"], [known("why", 2), known("how", 3), failure("boom", 4)]),
            ],
            hasNewerSchema: true
        )
        XCTAssertEqual(
            describe(iteration.steps).filter { $0.hasSuffix("boom") },
            ["! F.swift:11: boom", "! F.swift:9: boom"]
        )
    }

    /// A crash and an exceeded time limit have a row but no location. Taken for
    /// possible known issues, they were listed twice: once in their own run and
    /// once in the other.
    func testAFailureWithoutALocationIsListedOnceInItsOwnRun() throws {
        let iteration = try read(
            children: [argument("1", [
                repetition([message("boom", line: 9), message("Crash: xctest")], number: 1),
                repetition([message("boom", line: 11), message("Time limit")], number: 0),
            ])],
            runs: [
                run(["1"], [failure("boom", 1), failure("Time limit", 2)]),
                run(["1"], [failure("boom", 3), failure("Crash: xctest", 4)]),
            ],
            hasNewerSchema: true
        )
        XCTAssertEqual(lines(iteration), [
            "! F.swift:11: boom", "! Time limit", "! F.swift:9: boom", "! Crash: xctest",
        ])
    }
}
