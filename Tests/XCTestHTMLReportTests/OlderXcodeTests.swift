//
//  OlderXcodeTests.swift
//
//  What the modern reader makes of the documents of the `xcresulttool` of a real
//  Xcode 26.6 (#644), which writes some things differently from that of 27.1.
//  Changing the output of 27.1 to look older did not show this.
//
//  `xcode-26.6-documents.json` has them for a few tests, as `xcresulttool` wrote
//  them, except that the attachments are left out and the ID of the Mac is `MAC`.
//  An action log has only what the reader asks for: launches, and attempts of XCTest.
//  `missingTests` is how many more tests the summary counts than the tests document has.
//  Each run first attached `run-<n>.txt`, and the line of each of its failures is
//  <n> plus 1 to 99. So the rows say themselves whether a line is in its own run.
//

import XCTest
@testable import XCTestHTMLReportCore

final class OlderXcodeTests: XCTestCase {
    // MARK: Internal

    /// The name of a warning opens with its location, which its row does not have.
    /// Only the warnings tell the two devices with one ID apart.
    func testAWarningTellsDevicesApart() throws {
        let read = try read("devicesWithWarnings")

        XCTAssertEqual(read.rows, [
            "run-5200100, ! 5200101 boom, Issue recorded: mild",
            "run-5300100, ! 5300101 boom, Issue recorded: soft",
        ])
        XCTAssertEqual(read.faults, [])
    }

    /// The same with warnings whose own text opens like a location, as Xcode 27.1
    /// writes them: name and row are equal.
    func testAWarningThatOpensLikeALocationTellsDevicesApart() throws {
        let read = try read("devicesWithWarnings", replacing: [
            ("F.swift:5200110: Issue recorded: mild", "Model.swift:5: mild"),
            ("F.swift:5300102: Issue recorded: soft", "View.swift:7: soft"),
            ("Issue recorded: mild", "Model.swift:5: mild"),
            ("Issue recorded: soft", "View.swift:7: soft"),
        ])

        XCTAssertEqual(read.rows, [
            "run-5200100, ! 5200101 boom, Model.swift:5: mild",
            "run-5300100, ! 5300101 boom, View.swift:7: soft",
        ])
        XCTAssertEqual(read.faults, [])
    }

    /// Each device had a known issue without a reason. The activities have a row for
    /// it, but the tests document has no message. The report shows neither.
    func testAKnownIssueWithoutAMessageKeepsDevicesApart() throws {
        let read = try read("devicesWithKnownIssues")

        XCTAssertEqual(read.rows, [
            "run-5300100, ! 5300101 boom",
            "run-5400100, ! 5400102 clash, ! 5400103 clash",
        ])
        XCTAssertEqual(read.faults, [])
    }

    /// An XCTest warning without a location or call stack has a row that looks like a
    /// step. In the first attempt only one device had one, and in the second a counted
    /// row with its text. That one's own result was refused, and the devices swapped
    /// their failures without a word (#702). The same with a failure that has no
    /// source file in the second attempt.
    func testAWarningThatLooksLikeAStepDoesNotSwapDevices() throws {
        for name in ["attemptsWithAWarningLikeAStep", "attemptsWithoutASourceFile"] {
            let read = try read(name)

            XCTAssertEqual(read.rows.count, 2)
            for row in read.rows {
                XCTAssertTrue(row.contains("! F.swift:1007: failed - boom"), "\(name): \(row)")
                XCTAssertTrue(row.contains("! F.swift:1009: failed - boom"), "\(name): \(row)")
            }
            XCTAssertEqual(
                read.faults.map(\.kind), [.undistinguishedDevices, .undistinguishedDevices]
            )
        }
    }

    /// Both devices recorded an XCTest warning without a location or call stack, whose
    /// row looks like a step, and one of them an ordinary one with the same text. That
    /// one's row fits only the other's result, so the devices cannot be told apart, and
    /// it must not look as if they could (#697).
    func testAWarningThatLooksLikeAStepLeavesDevicesUnclear() throws {
        let read = try read("devicesWithAWarningLikeAStep")

        let failures = "! F.swift:1007: failed - boom, ! F.swift:1009: failed - boom"
        XCTAssertEqual(read.rows, ["soft, soft, \(failures)", "soft, \(failures)"])
        XCTAssertEqual(
            read.faults.map(\.kind), [.undistinguishedDevices, .undistinguishedDevices]
        )
    }

    /// Two arguments with one description, repeated.
    func testRepeatedArgumentsKeepTheirLines() throws {
        let read = try read("repeatedArguments")

        XCTAssertEqual(read.rows, [
            "run-1400100, Issue recorded: soft, ! 1400102 clash",
            "run-1410100, ! 1410101 clash",
            "run-1400200, ! 1400201 boom, ! 1400203 clash",
            "run-1410200, Issue recorded: clash",
        ])
        XCTAssertEqual(read.faults, [])
    }

    /// A run that was not repeated and one that was, of a test without arguments.
    func testMergedAttemptsKeepTheirLines() throws {
        let read = try read("mergedRuns")

        XCTAssertEqual(read.rows, [
            "run-1600100, Issue recorded: boom",
            "run-1100100, ! 1100101 boom",
            "run-1600200, ! 1600201 clash, ! 1600203 clash",
            "run-1600300, ! 1600301 boom, ! clash, expected: clash",
        ])
        XCTAssertEqual(read.faults, [])
    }

    /// Xcode repeats a test that warned, so `warns()` passed three times in each of
    /// the merged runs. That is no relaunch, and `testFlaky()` was rescued in both.
    func testARetriedWarningDoesNotFailAnotherTest() throws {
        let read = try read("mergedRetriesWithAWarning")

        XCTAssertEqual(read.statuses, ["testFlaky() mixed", "warns() success"])
    }

    /// Two retry runs, in each of which a retry rescued both flaky tests (#701). Xcode
    /// 26 repeated `passesS()` with `flakyS()`. The log shows that this was no
    /// relaunch, so `testFlakyX()` is mixed. `flakyS()` could be too, but Swift Testing
    /// tests still count for each other.
    func testRepeatedSwiftTestsDoNotFailAnXCTest() throws {
        let read = try read("retriesOfAMixedTarget")

        XCTAssertEqual(read.statuses, [
            "flakyS() failure", "passesS() success", "testFlakyX() mixed",
            "testPassesX() success",
        ])
    }

    /// The same if the log does not say what happened in each attempt: there is none,
    /// it lacks attempts, some ended in another way, or it is of another device or none.
    func testRepeatedSwiftTestsCountIfTheLogDoesNotFit() throws {
        let name = "retriesOfAMixedTarget"
        let reads = try [
            read(name, log: .none),
            read(name, log: .without("' passed (")),
            read(name, replacing: [("' failed (0.002 seconds)", "' passed (0.002 seconds)")]),
            read(name, replacing: [("' passed (", "' failed (")]),
            read(name, replacing: [("DEVICE_UDID=MAC", "DEVICE_UDID=OTHER")]),
            read(name, replacing: [("DEVICE_UDID=MAC", "DEVICE=MAC")]),
        ]

        for read in reads {
            XCTAssertTrue(read.statuses.contains("testFlakyX() failure"), "\(read.statuses)")
        }
    }

    /// `testFlakyX()` failed for good in one run. The other passed on its first retry,
    /// and then went on, as it relaunched the app. Its log has a section for each launch.
    func testARelaunchInTheLogHidesNoFailure() throws {
        let read = try read("relaunchedWithLog")

        XCTAssertEqual(read.statuses, ["passesS() success", "testFlakyX() failure"])
    }

    /// The same, but the relaunched run was interrupted and has no log. The merged
    /// bundle does not say so.
    func testAnInterruptedRelaunchHidesNoFailure() throws {
        let read = try read("interruptedRelaunch")

        XCTAssertEqual(read.statuses, ["passesS() success", "testFlakyX() failure"])
    }

    /// A third run launched the target without `testFlakyX()`. So there are as many
    /// launches in the log as first attempts, but not of this test.
    func testAThirdRunDoesNotStandInForAMissingLog() throws {
        let read = try read("interruptedRelaunchAndAThirdRun")

        XCTAssertEqual(read.statuses, [
            "passesS() success", "testFlakyX() failure", "testPassesX() success",
        ])
    }

    /// Each merged run had two configurations, and launched the target once in each.
    func testEachConfigurationHasItsOwnLaunches() throws {
        let read = try read("twoConfigurations")
        XCTAssertEqual(read.statuses, ["passesS() success", "testFlakyX() mixed"])

        let other = try self.read("twoConfigurations", replacing: [
            ("Testing Conf B", "Testing Conf C"),
        ])
        XCTAssertEqual(other.statuses, ["passesS() success", "testFlakyX() failure"])
    }

    /// Neither run of this plan has a log. Those of another plan do, and their attempts
    /// are the same, one by one. The tests document leaves that plan out (#609), which
    /// the count of all tests and the log each show.
    func testAnotherPlanDoesNotStandInForMissingLogs() throws {
        let name = "interruptedRunsAndAnotherPlan"
        let read = try read(name)
        XCTAssertEqual(read.statuses, ["passesS() success", "testFlakyX() failure"])
        XCTAssertEqual(read.faults.map(\.kind), [.missingTests])

        let onlyLogShowsIt = try self.read(name, isComplete: true)
        XCTAssertEqual(onlyLogShowsIt.statuses, read.statuses)
        XCTAssertEqual(onlyLogShowsIt.faults, [])
        let onlyCountShowsIt = try self.read(name, replacing: Self.onePlan)
        XCTAssertEqual(onlyCountShowsIt.statuses, read.statuses)
    }

    /// `testFlakyX()` failed for good in one run. The log lacks the relaunched one, and
    /// has as many attempts and failures of another plan. Should neither the count nor
    /// the log show the plan, they still do not fit: an XCTest that passed went on, or
    /// there are too many first attempts.
    func testOtherAttemptsDoNotStandInForAMissingLog() throws {
        for name in [
            "interruptedRelaunchAndAnotherPlan", "interruptedRelaunchAndTwoRunsOfAnotherPlan",
        ] {
            let expected = ["passesS() success", "testFlakyX() failure"]
            XCTAssertEqual(try read(name).statuses, expected, name)
            let read = try read(name, replacing: Self.onePlan, isComplete: true)
            XCTAssertEqual(read.statuses, expected, name)
            XCTAssertEqual(read.faults, [], name)
        }
    }

    /// One Mac tested as arm64 and x86_64 is two devices with one ID, and the log does
    /// not say which one an attempt was on. The runs as arm64 have no log. Those as
    /// x86_64 do, and their attempts are the same, one by one.
    func testAnotherArchitectureDoesNotStandInForMissingLogs() throws {
        let read = try read("interruptedRunsOfOneArchitecture")

        XCTAssertEqual(read.statuses, [
            "passesS() success", "passesS() success",
            "testFlakyX() failure", "testFlakyX() failure",
        ])
    }

    /// The log has an action whose plan is unknown, or a configuration that the tests
    /// document lacks. So it can have attempts that the document lacks.
    func testAnUnexplainedPartOfTheLogMakesItUseless() throws {
        let unknownPlan = try read("retriesOfAMixedTarget", log: .changed { section in
            guard section["title"] as? String == "Action Log" else {
                return section
            }
            return Self.adding(["title": "Test R2-Package"], to: section)
        })
        XCTAssertTrue(
            unknownPlan.statuses.contains("testFlakyX() failure"), "\(unknownPlan.statuses)"
        )

        let otherConfiguration = try read("twoConfigurations", log: .changed { section in
            guard
                (section["title"] as? String)?.hasPrefix("Test ") == true,
                var other = (section["subsections"] as? [[String: Any]])?
                    .last(where: { $0["title"] as? String == "Testing Conf B" })
            else {
                return section
            }
            other["title"] = "Testing Conf C"
            return Self.adding(other, to: section)
        })
        XCTAssertEqual(
            otherConfiguration.statuses, ["passesS() success", "testFlakyX() failure"]
        )
    }

    /// Of two configurations with one name, the tests document has the attempts of one
    /// only. The log then has them twice in one action, and which are missing is unknown.
    func testConfigurationsWithOneNameAreNotToldApart() throws {
        let read = try read("retriesOfAMixedTarget", log: .changed { section in
            guard section["title"] as? String == "Action Log" else {
                return section
            }
            var section = section
            let actions = section["subsections"] as? [[String: Any]] ?? []
            var action = actions.first ?? [:]
            action["subsections"] = actions.flatMap {
                $0["subsections"] as? [[String: Any]] ?? []
            }
            section["subsections"] = [action]
            return section
        })

        XCTAssertTrue(read.statuses.contains("testFlakyX() failure"), "\(read.statuses)")
    }

    /// A second launch of the target in one action is a relaunch, whatever it ran.
    func testASecondLaunchInOneActionIsARelaunch() throws {
        let read = try read("retriesOfAMixedTarget", log: .changed { section in
            guard (section["title"] as? String)?.hasPrefix("Testing ") == true else {
                return section
            }
            return Self.adding(["title": "Test target Mix"], to: section)
        })

        XCTAssertTrue(read.statuses.contains("testFlakyX() failure"), "\(read.statuses)")
    }

    // MARK: Private

    /// Makes the log name the plan of the tests document only.
    private static let onePlan = [
        ("Test plan OtherPlan", "Test plan P7-Package"),
        ("Test plan Renamed", "Test plan P7-Package"),
        ("Test plan Q-Package", "Test plan P7-Package"),
        (#""name": "Q-Package""#, #""name": "P7-Package""#),
    ]

    private static func adding(
        _ subsection: [String: Any], to section: [String: Any]
    ) -> [String: Any] {
        var section = section
        section["subsections"] = (section["subsections"] as? [[String: Any]] ?? []) + [subsection]
        return section
    }

    private struct Client: XCResultToolInvoking {
        let tests: Data
        let activities: [String: Data]
        let log: Data?
        let totalTestCount: Int

        var bundleDescription: String {
            "Xcode-26.6.xcresult"
        }

        func run(_: [String]) throws -> Data {
            Data()
        }

        /// Xcode 26.6 knows no newer schema.
        func run(_ arguments: [String], schemaVersion _: String) throws -> Data {
            throw XCResultToolError.executionFailed(
                arguments: arguments, status: 64, stderr: "Unknown schema version provided"
            )
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            if arguments.contains("log") {
                guard let log else {
                    throw XCResultToolError.executionFailed(
                        arguments: arguments, status: 1, stderr: "No action log available"
                    )
                }
                return try JSONDecoder().decode(type, from: log)
            }
            let data = arguments.contains("activities")
                ? try XCTUnwrap(arguments.compactMap { activities[$0] }.first)
                : arguments.contains("summary")
                ? Data(#"{"totalTestCount": \#(totalTestCount)}"#.utf8) : tests
            return try JSONDecoder().decode(type, from: data)
        }
    }

    private struct Read {
        /// The rows of each attempt, with `!` before a failure. The names of the
        /// files are left out. The reasons of known issues are last.
        let rows: [String]
        let statuses: [String]
        let faults: [Fault]
    }

    private enum Log {
        case asWritten
        case none
        case changed(([String: Any]) -> [String: Any])

        /// Without the attempts whose summary has this text.
        static func without(_ text: String) -> Log {
            .changed { section in
                var section = section
                section["subsections"] = (section["subsections"] as? [[String: Any]])?.filter {
                    let summary = ($0["testDetails"] as? [String: Any])?["summary"] as? String
                    return summary?.contains(text) != true
                }
                return section
            }
        }

        func data(from document: Any?) throws -> Data? {
            switch self {
            case .asWritten:
                return try document.map { try JSONSerialization.data(withJSONObject: $0) }
            case .none:
                return nil
            case let .changed(change):
                let log = try XCTUnwrap(document as? [String: Any])
                return try JSONSerialization.data(withJSONObject: Self.changed(log, by: change))
            }
        }

        /// Each section, from the outermost to the innermost.
        private static func changed(
            _ section: [String: Any], by change: ([String: Any]) -> [String: Any]
        ) -> [String: Any] {
            var section = change(section)
            section["subsections"] = (section["subsections"] as? [[String: Any]])?.map {
                changed($0, by: change)
            }
            return section
        }
    }

    /// - Parameter isComplete: Whether to say that the tests document has all tests, also
    ///   if it leaves out those of another plan.
    private func read(
        _ name: String, replacing texts: [(String, String)] = [], log: Log = .asWritten,
        isComplete: Bool = false
    ) throws -> Read {
        let (runs, faults) = try Self.parse(
            name, replacing: texts, log: log, isComplete: isComplete
        )
        let cases = runs
            .flatMap(\.testables).flatMap(\.nodes).flatMap { node -> [ParsedTestCase] in
                switch node {
                case let .group(group): return group.allTestCases
                case let .testCase(testCase): return [testCase]
                }
            }
        return Read(
            rows: cases.flatMap(\.iterations).map { iteration in
                (iteration.activities.map { row in
                    (row.isFailure ? "! " : "") + row.title
                        .replacingOccurrences(of: "Added attachment name ", with: "")
                        .replacingOccurrences(of: ".txt", with: "")
                        .replacingOccurrences(
                            of: #"^F\.swift:(\d+): Issue recorded:"#, with: "$1",
                            options: .regularExpression
                        )
                } + iteration.expectedFailureReasons.map { "expected: \($0)" })
                    .joined(separator: ", ")
            },
            statuses: cases.map { "\($0.name) \($0.status)" }.sorted(),
            faults: faults
        )
    }
}

// MARK: - Reading the documents

extension OlderXcodeTests {
    /// The names of all sets of documents.
    static func documentNames() throws -> [String] {
        try documents().keys.sorted()
    }

    /// What the reader makes of one set as it was written.
    static func parsedRuns(of name: String) throws -> [ParsedRun] {
        try parse(name).runs
    }

    private static func documents(
        replacing texts: [(String, String)] = []
    ) throws -> [String: [String: Any]] {
        let url = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "xcode-26.6-documents", withExtension: "json")
        )
        let json = try texts.reduce(String(contentsOf: url, encoding: .utf8)) {
            $0.replacingOccurrences(of: $1.0, with: $1.1)
        }
        return try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: [String: Any]]
        )
    }

    private static func parse(
        _ name: String, replacing texts: [(String, String)] = [], log: Log = .asWritten,
        isComplete: Bool = false
    ) throws -> (runs: [ParsedRun], faults: [Fault]) {
        let documents = try XCTUnwrap(documents(replacing: texts)[name])
        let activities = try XCTUnwrap(documents["activities"] as? [String: Any])
        let collector = FaultCollector()
        let reader = try ModernResultReader(
            client: Client(
                tests: JSONSerialization.data(withJSONObject: XCTUnwrap(documents["tests"])),
                activities: activities.mapValues {
                    try JSONSerialization.data(withJSONObject: $0)
                },
                log: log.data(from: documents["log"]),
                totalTestCount: activities.count
                    + (isComplete ? 0 : documents["missingTests"] as? Int ?? 0)
            ),
            payloadStore: nil,
            faultCollector: collector
        )
        return try (XCTUnwrap(reader.read()).runs, collector.faults)
    }
}

// MARK: - Schemes without a test plan

extension OlderXcodeTests {
    /// Two retry runs of a scheme without a test plan, in each of which a retry rescued
    /// `testFlakyX()` (#709). In the log the target is directly under the action, whose
    /// title has the name that the tests document gives the plan.
    func testRepeatedSwiftTestsDoNotFailAnXCTestWithoutATestPlan() throws {
        let read = try read("retriesWithoutATestPlan")

        XCTAssertEqual(read.statuses, ["passesS() success", "testFlakyX() mixed"])
    }

    /// The same if the log does not fit: it is of another scheme, lacks attempts, or one
    /// of the actions had a test plan, so that they are not of the same configuration.
    func testRepeatedSwiftTestsCountIfTheLogWithoutATestPlanDoesNotFit() throws {
        let name = "retriesWithoutATestPlan"
        let reads = try [
            read(name, replacing: [("Test NP", "Test NQ")]),
            read(name, log: .without("' passed (")),
            read(name, log: .changed { section in
                guard section["title"] as? String == "Action Log" else {
                    return section
                }
                var section = section
                var actions = section["subsections"] as? [[String: Any]] ?? []
                actions[0]["subsections"] = [[
                    "title": "Testing Test Scheme Action", "subtitle": "Test plan NP",
                    "subsections": actions[0]["subsections"] ?? [],
                ]]
                section["subsections"] = actions
                return section
            }),
        ]

        for read in reads {
            XCTAssertEqual(read.statuses, ["passesS() success", "testFlakyX() failure"])
        }
    }

    /// `testFlakyX()` failed for good in one run. The other relaunched the app, and its
    /// log has a section for each launch, also without a test plan.
    func testARelaunchWithoutATestPlanHidesNoFailure() throws {
        let read = try read("relaunchedWithLogWithoutATestPlan")

        XCTAssertEqual(read.statuses, ["passesS() success", "testFlakyX() failure"])
    }

    /// Neither run of this scheme has a log. Those of another scheme do, and their
    /// attempts are the same, one by one. Neither scheme has a test plan. The document
    /// leaves the other one out, which the count of all tests, the title of the actions
    /// and the configuration of the attempts each show.
    func testAnotherSchemeDoesNotStandInForMissingLogs() throws {
        let name = "interruptedRunsAndAnotherScheme"
        let expected = ["passesS() success", "testFlakyX() failure"]
        let read = try read(name)
        XCTAssertEqual(read.statuses, expected)
        XCTAssertEqual(read.faults.map(\.kind), [.missingTests])

        let sameTitle = [("Test NQ", "Test NP")]
        XCTAssertEqual(try self.read(name, isComplete: true).statuses, expected)
        XCTAssertEqual(try self.read(name, replacing: sameTitle).statuses, expected)
        XCTAssertEqual(
            try self.read(name, replacing: sameTitle, isComplete: true).statuses, expected
        )
    }
}
