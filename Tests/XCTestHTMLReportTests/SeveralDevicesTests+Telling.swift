//
//  SeveralDevicesTests+Telling.swift
//
//  Bundles that do not say outright which device a result is of (#618). The
//  activities do, because they name the device of each run in full.
//

import XCTest
@testable import XCTestHTMLReportCore

// MARK: - Devices with the same ID

/// One Mac tested as arm64 and as x86_64 is two devices with one ID, and a
/// `Device` node does not say which of the two it is of.
extension SeveralDevicesTests {
    private var mac: [String] {
        ["M/arm64", "M/x86_64"]
    }

    /// The order of the nodes proves nothing, so it must not matter.
    func testAFailureOfOneOfTwoDevicesWithTheSameIDIsShownThere() throws {
        let nodes = [
            device("M", result: "Passed", duration: 1),
            device("M", [message("boom", line: 7)], result: "Failed", duration: 3),
        ]
        for nodes in [nodes, nodes.reversed()] {
            let read = try read([test(nodes, result: "Failed")], runs: [
                run("M/arm64", [step("on arm64", 1)]),
                run("M/x86_64", [step("on x86_64", 1), failure("boom", 2)]),
            ], devices: mac)

            XCTAssertEqual(read.rows, [
                "M/arm64 t() passed 1.0: on arm64",
                "M/x86_64 t() failed 3.0: on x86_64, ! F.swift:7: boom",
            ])
            XCTAssertEqual(read.faults, [])
        }
    }

    /// Whose duration is whose is not known.
    func testEqualResultsNeedNotBeToldApart() throws {
        let read = try read([test([
            device("M", result: "Passed", duration: 1),
            device("M", result: "Passed", duration: 3),
        ], result: "Passed")], runs: [
            run("M/arm64", [step("on arm64", 1)]), run("M/x86_64", [step("on x86_64", 1)]),
        ], devices: mac)

        XCTAssertEqual(read.rows, [
            "M/arm64 t() passed 2.0: on arm64", "M/x86_64 t() passed 2.0: on x86_64",
        ])
        XCTAssertEqual(read.faults, [])
    }

    func testAttemptsAndArgumentsTellDevicesApartToo() throws {
        func attempts(_ results: [String]) -> [JSON] {
            results.enumerated().map { index, result in
                node(
                    "Repetition", "Repetition \(index + 1)",
                    result == "Failed" ? [message("boom", line: 7)] : [], result: result
                )
            }
        }
        func arguments(_ results: [String]) -> [JSON] {
            attempts(results).enumerated().map { index, attempt in
                attempt.merging(["nodeType": "Arguments", "name": "\(index)"]) { $1 }
            }
        }
        let passed = run("M/arm64")
        XCTAssertEqual(try read([test([
            device("M", attempts(["Failed", "Passed"]), result: "Failed"),
            device("M", attempts(["Passed", "Passed"]), result: "Passed"),
        ], result: "Failed", duration: 0)], runs: [
            passed, run("M/x86_64", [failure("boom", 1)]), passed, run("M/x86_64"),
        ], devices: mac).rows, [
            "M/arm64 t() passed 0.0: ", "M/arm64 t() passed 0.0: ",
            "M/x86_64 t() failed 0.0: ! F.swift:7: boom", "M/x86_64 t() passed 0.0: ",
        ])

        // The same failure, but of another argument.
        XCTAssertEqual(try read([test([
            device("M", arguments(["Failed", "Passed"]), result: "Failed"),
            device("M", arguments(["Passed", "Failed"]), result: "Failed"),
        ], result: "Failed", duration: 0)], runs: [
            run("M/arm64", [step("arm64", 1)], arguments: ["0"]),
            run("M/arm64", [failure("boom", 2)], arguments: ["1"]),
            run("M/x86_64", [failure("boom", 1)], arguments: ["0"]),
            run("M/x86_64", [step("x86_64", 2)], arguments: ["1"]),
        ], devices: mac).rows, [
            "M/arm64 t() failed 0.0: arm64, ! F.swift:7: boom",
            "M/x86_64 t() failed 0.0: ! F.swift:7: boom, x86_64",
        ])
    }

    func testATestOfOnlyOneOfTheDevicesIsShownThere() throws {
        let read = try read([test([
            device("M", result: "Passed", duration: 1),
        ], result: "Passed")], runs: [run("M/x86_64")], devices: mac)

        XCTAssertEqual(read.rows, ["M/x86_64 t() passed 1.0: "])
        XCTAssertEqual(read.groupNames, [[], ["S"]])
        XCTAssertEqual(read.faults, [])
    }

    /// A crash is a failure without a row in the activities. It must not be lost,
    /// and neither must the doubt.
    func testAFailureThatFitsNoDeviceIsShownOnAll() throws {
        let nodes = [
            device("M", result: "Passed", duration: 1),
            device("M", [message("Crash: xctest")], result: "Failed", duration: 1),
        ]
        for runs in [[run("M/arm64"), run("M/x86_64")], [run("M/arm64")], [run("M")], []] {
            let read = try read([test(nodes, result: "Failed")], runs: runs, devices: mac)

            XCTAssertEqual(read.rows, [
                "M/arm64 t() failed 9.0: ! Crash: xctest",
                "M/x86_64 t() failed 9.0: ! Crash: xctest",
            ])
            XCTAssertEqual(
                read.faults.map(\.kind), [.undistinguishedDevices, .undistinguishedDevices]
            )
        }
    }

    /// In a merged bundle, a device can say that a test passed although one of
    /// its runs failed. A retry that passed does make up for a failure.
    func testAFailedAttemptThatFitsNoDeviceIsShownOnAll() throws {
        func read(attempts names: [String]) throws -> Read {
            let crashed = node(
                "Repetition", names[0], [message("Crash: xctest")], result: "Failed"
            )
            return try self.read([test([
                device("M", result: "Passed", duration: 1),
                device("M", [
                    crashed.merging(["nodeIdentifier": "1"]) { $1 },
                    node("Repetition", names[1], result: "Passed")
                        .merging(["nodeIdentifier": "2"]) { $1 },
                ], result: "Passed"),
            ], result: "Passed")], runs: [
                run("M/arm64"), run("M/x86_64"), run("M/x86_64"),
            ], devices: mac)
        }
        let failed = try read(attempts: ["Repetition 1", "Repetition 2"])
        XCTAssertEqual(failed.rows, [
            "M/arm64 t() failed 9.0: ! Crash: xctest",
            "M/x86_64 t() failed 9.0: ! Crash: xctest",
        ])
        XCTAssertEqual(
            failed.faults.map(\.kind), [.undistinguishedDevices, .undistinguishedDevices]
        )
        XCTAssertEqual(
            try read(attempts: ["First Run", "Retry 1"]).rows,
            ["M/arm64 t() passed 9.0: ", "M/x86_64 t() passed 9.0: "]
        )
    }

    /// Xcode writes a reason at any level: on the device, on a configuration, on
    /// an argument or on an attempt.
    func testReasonsOfEveryLevelAreShownOnDevicesThatCannotBeToldApart() throws {
        let read = try read([test([
            device("M", result: "Passed", duration: 1),
            device("M", [
                message("on device"),
                node("Test Plan Configuration", "A", [
                    message("on configuration"),
                    node("Arguments", "1", [message("on argument")], result: "Failed"),
                    node("Arguments", "2", [
                        node("Repetition", "First Run", [message("rescued")], result: "Failed"),
                        node("Repetition", "Retry 1", result: "Passed"),
                    ], result: "Passed"),
                    node("Arguments", "3", [
                        node(
                            "Repetition",
                            "Repetition 1",
                            [message("on attempt")],
                            result: "Failed"
                        ),
                        node("Repetition", "Repetition 2", result: "Passed"),
                    ], result: "Passed"),
                ], result: "Failed"),
            ], result: "Failed"),
        ], result: "Failed")], runs: [], devices: mac)
        XCTAssertEqual(read.rows, ["arm64", "x86_64"].map {
            "M/\($0) t() failed 9.0: ! on device, ! on configuration, ! on argument, ! on attempt"
        })
        XCTAssertEqual(
            read.faults.map(\.kind), [.undistinguishedDevices, .undistinguishedDevices]
        )
    }

    /// The reason of an attempt that a retry made up for is shown only if
    /// nothing else explains the failure.
    func testARescuedAttemptIsNoReasonForAnotherFailure() throws {
        let rescued = node("Arguments", "2", [
            node("Repetition", "First Run", [message("rescued")], result: "Failed"),
            node("Repetition", "Retry 1", result: "Passed"),
        ], result: "Passed")
        let silent = node("Arguments", "1", result: "Failed")
        for (arguments, reason) in [([silent, rescued], ""), ([rescued], "! rescued")] {
            let read = try read([test([
                device("M", result: "Passed", duration: 1),
                device("M", arguments, result: "Failed"),
            ], result: "Failed")], runs: [], devices: mac)
            XCTAssertEqual(read.rows, ["arm64", "x86_64"].map {
                "M/\($0) t() failed 9.0: \(reason)"
            })
        }
    }

    /// The activities do not show a skip, but they do show the other's failure.
    func testASkipOnOneDeviceAndAFailureOnTheOtherAreToldApart() throws {
        let nodes = [
            device("M", [message("Test skipped - why")], result: "Skipped", duration: 1),
            device("M", [message("boom", line: 7)], result: "Failed", duration: 3),
        ]
        for nodes in [nodes, nodes.reversed()] {
            let read = try read([test(nodes, result: "Failed")], runs: [
                run("M/arm64", [failure("boom", 1)]), run("M/x86_64"),
            ], devices: mac)

            XCTAssertEqual(read.rows, [
                "M/arm64 t() failed 3.0: ! F.swift:7: boom",
                "M/x86_64 t() skipped 1.0: ! Test skipped - why",
            ])
            XCTAssertEqual(read.faults, [])
        }
    }

    /// A skipped run fits the result of a passed one too, and must not be taken
    /// for either where only that would tell the devices apart.
    func testASkipThatCouldBeAPassTellsNothing() throws {
        func arguments(_ results: [String]) -> [JSON] {
            results.enumerated().map { index, result in
                let texts = ["Failed": "boom", "Skipped": "Test skipped - why"]
                return node(
                    "Arguments", "\(index)", texts[result].map { [message($0)] } ?? [],
                    result: result
                )
            }
        }
        let failed = ["0", "1", "2"].map { [$0 == "2" ? [failure("boom", 1)] : [], [$0]] }
        let runs = mac.flatMap { device in
            failed.map {
                run(device, $0[0] as? [JSON] ?? [], arguments: $0[1] as? [String])
            }
        }
        for other in [["Passed", "Skipped", "Failed"], ["Passed", "Passed", "Failed"]] {
            let read = try read([test([
                device("M", arguments(["Skipped", "Passed", "Failed"]), result: "Failed"),
                device("M", arguments(other), result: "Failed"),
            ], result: "Failed")], runs: runs, devices: mac)

            XCTAssertEqual(
                read.faults.map(\.kind), [.undistinguishedDevices, .undistinguishedDevices]
            )
        }
    }

    /// The row of a known issue can leave out its text, which the report then
    /// never shows.
    func testTheTextOfAKnownIssueNeedNotBeToldApart() throws {
        func read(row: String, _ results: [String] = ["Expected Failure", "Expected Failure"])
            throws -> Read
        {
            try self.read([test([
                device("M", [message("at 10:01")], result: results[0], duration: 1),
                device(
                    "M",
                    [message("at 10:02"), message("more")],
                    result: results[1],
                    duration: 3
                ),
            ], result: results[1])], runs: [
                run("M/arm64", [step("on arm64", 1), known(row, 2)]),
                run("M/x86_64", [step("on x86_64", 1), known(row, 2)]),
            ], devices: mac)
        }
        let equal = try read(row: "Expected failure")
        XCTAssertEqual(equal.rows, [
            "M/arm64 t() expectedFailure 2.0: on arm64, Expected failure",
            "M/x86_64 t() expectedFailure 2.0: on x86_64, Expected failure",
        ])
        XCTAssertEqual(equal.faults, [])

        // A row with a text shows if it is not one of the messages.
        XCTAssertEqual(try read(row: "at 10:03").faults.count, 2)
        // More than the text is different.
        XCTAssertEqual(
            try read(row: "Expected failure", ["Expected Failure", "Failed"]).faults.count, 2
        )
    }

    /// The row of a warning looks like a known issue's (#599). Two or more are
    /// one node without their texts.
    func testAWarningTellsDevicesWithTheSameIDApart() throws {
        for (name, rows) in [("soft", ["soft"]), ("Multiple Runtime Warnings", ["soft", "soft"])] {
            let nodes = [
                device("M", [
                    message("boom", line: 7), node("Runtime Warning", name),
                ], result: "Failed", duration: 1),
                device("M", [
                    message("boom", line: 9), node("Runtime Warning", "mild"),
                ], result: "Failed", duration: 3),
            ]
            for nodes in [nodes, nodes.reversed()] {
                let read = try read([test(nodes, result: "Failed")], runs: [
                    run("M/arm64", rows.map { known($0, 1) } + [failure("boom", 2)]),
                    run("M/x86_64", [known("mild", 1), failure("boom", 2)]),
                ], devices: mac)

                XCTAssertEqual(read.rows, [
                    "M/arm64 t() failed 1.0: \(rows.joined(separator: ", ")), ! F.swift:7: boom",
                    "M/x86_64 t() failed 3.0: mild, ! F.swift:9: boom",
                ])
                XCTAssertEqual(read.faults, [])
            }
        }
    }

    /// Both devices had the same known issues, and one of them two warnings as well.
    /// The other's rows, all of known issues, must not make the warnings look as if
    /// they had no rows: the result with them would then fit both devices (#645).
    func testSeveralWarningsBesideKnownIssuesTellDevicesApart() throws {
        for hasFailure in [true, false] {
            func result(_ warnings: [JSON], line: Int, duration: Double) -> JSON {
                device(
                    "M", (hasFailure ? [message("boom", line: line)] : []) + warnings
                        + [node("Expected Failure", "why"), node("Expected Failure", "how")],
                    result: hasFailure ? "Failed" : "Expected Failure", duration: duration
                )
            }
            let issues = [known("why", 1), known("how", 2)]
            let failures = hasFailure ? [failure("boom", 5)] : []
            let nodes = [
                result(
                    [node("Runtime Warning", "Multiple Runtime Warnings")],
                    line: 7,
                    duration: 1
                ),
                result([], line: 9, duration: 3),
            ]
            for nodes in [nodes, nodes.reversed()] {
                let read = try read(
                    [test(nodes, result: hasFailure ? "Failed" : "Expected Failure")],
                    runs: [
                        run("M/arm64", issues + [known("soft", 3), known("mild", 4)] + failures),
                        run("M/x86_64", issues + failures),
                    ],
                    devices: mac, hasNewerSchema: true
                )

                let status = hasFailure ? "failed" : "expectedFailure"
                XCTAssertEqual(
                    read.rows.map { $0.components(separatedBy: ":")[0] },
                    ["M/arm64 t() \(status) 1.0", "M/x86_64 t() \(status) 3.0"]
                )
                XCTAssertEqual(
                    read.rows.map { row in [7, 9].filter { row.contains("F.swift:\($0): boom") } },
                    hasFailure ? [[7], [9]] : [[], []]
                )
                XCTAssertEqual(read.faults, [])
            }
        }
    }

    /// The row of a warning can be missing or look like a step. A row of the same text in
    /// another attempt does not prove that it had one. Taken as proof, it refused a
    /// device its own result and left it the other's (#702). An argument that was
    /// repeated is no different.
    func testAWarningWithoutARowDoesNotSwapDevices() throws {
        func result(_ warnings: [String], line: Int, argument: String?) -> JSON {
            let attempts = warnings.enumerated().map { index, warning in
                node(
                    "Repetition", "Repetition \(index + 1)",
                    [message("boom", line: index == 0 ? line : 5)]
                        + (warning.isEmpty ? [] : [node("Runtime Warning", warning)]),
                    result: "Failed"
                ).merging(["nodeIdentifier": "\(index + 1)"]) { $1 }
            }
            return device("M", argument.map {
                [node("Arguments", $0, attempts, result: "Failed")]
            } ?? attempts, result: "Failed", duration: 1)
        }
        let several = "Multiple Runtime Warnings"
        for argument in [nil, "0"] {
            func runs(_ device: String, _ rows: [[JSON]]) -> [JSON] {
                rows.map {
                    run(device, $0 + [failure("boom", 9)], arguments: argument.map { [$0] })
                }
            }
            for (unseen, hasNewerSchema) in [([], true), ([step("soft", 1)], false)] {
                let nodes = [
                    result(["soft", several], line: 7, argument: argument),
                    result(["", several], line: 9, argument: argument),
                ]
                for nodes in [nodes, nodes.reversed()] {
                    let read = try read(
                        [test(nodes, result: "Failed")],
                        runs: runs(mac[0], [unseen, [known("soft", 1), known("soft", 2)]])
                            + runs(mac[1], [[], unseen + [known("soft", 2)]]),
                        devices: mac, hasNewerSchema: hasNewerSchema
                    )
                    XCTAssertEqual(
                        read.faults.map(\.kind), [.undistinguishedDevices, .undistinguishedDevices],
                        argument ?? "no argument"
                    )
                }
            }
        }
    }

    /// The third device's rows seem to show that warnings have rows. But one of its
    /// own is missing, so to rule out results by them gives it the skipped one, and
    /// its own to the device that skipped (#697).
    func testRowsOfAnotherDeviceProveNothing() throws {
        let several = node("Runtime Warning", "Multiple Runtime Warnings")
        let nodes = [
            device("M", [
                message("Test skipped - no"), several, node("Expected Failure", "how"),
                node("Expected Failure", "G.swift:3: how"),
            ], result: "Skipped", duration: 1),
            device("M", result: "Passed", duration: 2),
            device(
                "M", [several, node("Expected Failure", "why")],
                result: "Expected Failure", duration: 4
            ),
        ]
        let read = try read([test(nodes, result: "Expected Failure")], runs: [
            run("M/a", [
                known("how", 1), known("Expected failure", 2), known("mild", 3), known("soft", 4),
            ]),
            run("M/b"),
            run("M/c", [known("why", 1), known("soft", 2)]),
        ], devices: ["M/a", "M/b", "M/c"], hasNewerSchema: true)

        XCTAssertEqual(
            read.faults.map(\.kind), [Fault.Kind](repeating: .undistinguishedDevices, count: 3)
        )
    }

    /// Both devices did the same: of each argument one attempt with two warnings,
    /// and one with a known issue as well. A result with several warnings fits
    /// both. Taking the first that fits refused a device its own node in some
    /// orders, and so gave it the other's.
    func testTheOrderOfAttemptsDoesNotTellDevicesApart() throws {
        func attempt(_ hasKnownIssue: Bool, line: Int) -> JSON {
            node("Repetition", "Repetition 1", [
                message("boom", line: line), node("Runtime Warning", "Multiple Runtime Warnings"),
            ] + (hasKnownIssue ? [node("Expected Failure", "why")] : []), result: "Failed")
                .merging(["nodeIdentifier": "1"]) { $1 }
        }
        func activities(_ hasKnownIssue: Bool) -> [JSON] {
            (hasKnownIssue ? [known("why", 1)] : [])
                + [known("soft", 2), known("soft", 3), failure("boom", 4)]
        }
        // For each argument of each device, one bit is the order in the tests
        // document and one that in the activities.
        for orders in 0 ..< 256 {
            func order(_ bit: Int) -> [Bool] {
                orders >> bit & 1 == 0 ? [false, true] : [true, false]
            }
            let slots = [0, 1].map { device in [0, 1].map { (device * 4 + $0 * 2, "\($0)") } }
            let nodes = slots.enumerated().map { index, arguments in
                device("M", arguments.map { bit, name in
                    node("Arguments", name, order(bit).map {
                        attempt($0, line: index + 1)
                    }, result: "Failed")
                }, result: "Failed", duration: 1)
            }
            let runs = zip(mac, slots).flatMap { device, arguments in
                arguments.flatMap { bit, name in
                    order(bit + 1).map { run(device, activities($0), arguments: [name]) }
                }
            }
            let read = try read(
                [test(nodes, result: "Failed")], runs: runs, devices: mac, hasNewerSchema: true
            )
            XCTAssertEqual(
                read.faults.map(\.kind), [.undistinguishedDevices, .undistinguishedDevices],
                "orders \(orders)"
            )
        }
    }

    /// A device that is told apart must also have each line in its own run.
    func testRunsOfADeviceToldApartKeepTheirLines() throws {
        let several = node("Runtime Warning", "Multiple Runtime Warnings")
        let nodes = [
            device("M", [node("Arguments", "1", [
                [message("boom", line: 7), several],
                [message("boom", line: 9), several, node("Expected Failure", "why")],
            ].map {
                node("Repetition", "Repetition 1", $0, result: "Failed")
                    .merging(["nodeIdentifier": "1"]) { $1 }
            }, result: "Failed")], result: "Failed", duration: 1),
            device("M", [node("Arguments", "1", result: "Passed")], result: "Passed", duration: 3),
        ]
        for nodes in [nodes, nodes.reversed()] {
            let read = try read([test(nodes, result: "Failed")], runs: [
                run("M/arm64", [
                    known("why", 1), known("soft", 2), known("soft", 3), failure("boom", 4),
                ], arguments: ["1"]),
                run("M/arm64", [
                    known("soft", 5), known("soft", 6), failure("boom", 7),
                ], arguments: ["1"]),
                run("M/x86_64", arguments: ["1"]),
            ], devices: mac, hasNewerSchema: true)

            XCTAssertEqual(
                read.rows.map { $0.components(separatedBy: ", ").filter { $0.contains("boom") } },
                [["! F.swift:9: boom"], ["! F.swift:7: boom"], []]
            )
            XCTAssertEqual(read.faults, [])
        }
    }

    /// `-test-iterations` can give a test thousands of attempts that are alike.
    /// The reader works on threads with a small stack, which must hold them.
    func testThousandsOfAttemptsAreToldApart() throws {
        let count = 2000
        func attempts(failing: Int) -> [JSON] {
            (0 ..< count).map { index in
                node(
                    "Repetition", "Repetition \(index + 1)",
                    index < failing ? [message("boom", line: 7)] : [],
                    result: index < failing ? "Failed" : "Passed"
                ).merging(["nodeIdentifier": "\(index + 1)"]) { $1 }
            }
        }
        let nodes = [
            device("M", attempts(failing: 0), result: "Passed"),
            device("M", attempts(failing: 1), result: "Failed"),
        ]
        let runs = [run("M/arm64", [failure("boom", 1)])]
            + (1 ..< count).map { _ in run("M/arm64") } + (0 ..< count).map { _ in run("M/x86_64") }

        var read: Result<Read, Error>?
        let done = expectation(description: "read")
        let thread = Thread { [mac] in
            read = Result {
                try self.read([self.test(nodes, result: "Failed")], runs: runs, devices: mac)
            }
            done.fulfill()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        wait(for: [done], timeout: 300)

        let result = try XCTUnwrap(read).get()
        XCTAssertEqual(result.faults, [])
        XCTAssertEqual(result.executionCounts, [count, count])
        XCTAssertEqual(
            result.rows.filter { $0.contains("boom") },
            ["M/arm64 t() failed 0.0: ! F.swift:7: boom"]
        )
    }

    /// A crash can have a row, but it never has a location.
    func testACrashWithARowIsShownOnItsDevice() throws {
        let nodes = [
            device("M", [message("boom", line: 7)], result: "Failed", duration: 1),
            device(
                "M", [message("boom", line: 7), message("Crash: xctest")],
                result: "Failed", duration: 3
            ),
        ]
        for nodes in [nodes, nodes.reversed()] {
            let read = try read([test(nodes, result: "Failed")], runs: [
                run("M/arm64", [failure("boom", 1)]),
                run("M/x86_64", [failure("boom", 1), failure("Crash: xctest", 2)]),
            ], devices: mac, hasNewerSchema: true)

            XCTAssertEqual(read.rows, [
                "M/arm64 t() failed 1.0: ! F.swift:7: boom",
                "M/x86_64 t() failed 3.0: ! F.swift:7: boom, ! Crash: xctest",
            ])
            XCTAssertEqual(read.faults, [])
        }
    }

    /// Only a known issue without a reason has the row `Expected failure`. Its
    /// message opens with a location.
    func testAKnownIssueWithAReasonIsToldFromOneWithout() throws {
        let nodes = [
            device("M", [
                message("boom", line: 7), node("Expected Failure", "F.swift:3: clash"),
            ], result: "Failed", duration: 1),
            device("M", [
                message("boom", line: 9), node("Expected Failure", "why"),
            ], result: "Failed", duration: 3),
        ]
        for nodes in [nodes, nodes.reversed()] {
            let read = try read([test(nodes, result: "Failed")], runs: [
                run("M/arm64", [known("Expected failure", 1), failure("boom", 2)]),
                run("M/x86_64", [known("why", 1), failure("boom", 2)]),
            ], devices: mac, hasNewerSchema: true)

            XCTAssertEqual(
                read.rows.map { $0.components(separatedBy: ", ").filter { $0.contains("boom") } },
                [["! F.swift:7: boom"], ["! F.swift:9: boom"]]
            )
            XCTAssertEqual(read.faults, [])
        }
    }

    /// The activities of a skipped run look like those of a passed one. The test
    /// as a whole passed, and its row must not have the reason as a failure.
    func testASkipThatFitsAnyDeviceIsNoFailure() throws {
        let read = try read([test([
            device("M", result: "Passed", duration: 1),
            device("M", [message("Test skipped - why")], result: "Skipped", duration: 1),
        ], result: "Passed")], runs: [run("M/arm64"), run("M/x86_64")], devices: mac)

        XCTAssertEqual(read.rows, ["M/arm64 t() passed 9.0: ", "M/x86_64 t() passed 9.0: "])
        XCTAssertEqual(
            read.faults.map(\.kind), [.undistinguishedDevices, .undistinguishedDevices]
        )
    }
}

// MARK: - Tests without a Device node

/// If only one device ran tests, as in a test run merged with a build for
/// another device, no test has a `Device` node.
extension SeveralDevicesTests {
    func testADeviceThatOnlyBuiltListsNoTests() throws {
        let failed = test([message("boom", line: 7)], result: "Failed")
        let read = try read(
            [failed], runs: [run("B", [step("on B", 1), failure("boom", 2)])]
        )

        XCTAssertEqual(read.rows, ["B t() failed 9.0: on B, ! F.swift:7: boom"])
        XCTAssertEqual(read.groupNames, [[], ["S"]])
        XCTAssertEqual(read.faults, [])
    }

    func testATestWhoseDeviceIsUnknownStaysVisible() throws {
        let failed = test([message("boom", line: 7)], result: "Failed")
        let rows = ["A t() failed 9.0: ! F.swift:7: boom", "B t() failed 9.0: ! F.swift:7: boom"]

        XCTAssertEqual(try read([failed], runs: []).rows, rows)
        XCTAssertEqual(try read([failed], runs: [run(nil, [failure("boom", 1)])]).rows, rows)

        let elsewhere = try read([failed], runs: [run("X", [failure("boom", 1)])])
        XCTAssertEqual(elsewhere.rows, rows)
        XCTAssertEqual(elsewhere.faults.map(\.kind), [.missingActivities, .missingActivities])
    }
}
