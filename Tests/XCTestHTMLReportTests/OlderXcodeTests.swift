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

    /// Each device had a known issue without a reason. It has a row, but the tests
    /// document has no message for it.
    func testAKnownIssueWithoutAMessageKeepsDevicesApart() throws {
        let read = try read("devicesWithKnownIssues")

        XCTAssertEqual(read.rows, [
            "run-5300100, ! 5300101 boom, Expected failure",
            "run-5400100, Expected failure, ! 5400102 clash, ! 5400103 clash",
        ])
        XCTAssertEqual(read.faults, [])
    }

    /// Two arguments with one description, repeated.
    func testRepeatedArgumentsKeepTheirLines() throws {
        let read = try read("repeatedArguments")

        XCTAssertEqual(read.rows, [
            "run-1400100, Issue recorded: soft, ! 1400102 clash",
            "run-1410100, ! 1410101 clash",
            "run-1400200, ! 1400201 boom, Expected failure, ! 1400203 clash",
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
            "run-1600200, ! 1600201 clash, Expected failure, ! 1600203 clash",
            "run-1600300, ! 1600301 boom, clash, ! clash",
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
    /// it lacks attempts, one ended in another way, or it is of another device or none.
    func testRepeatedSwiftTestsCountIfTheLogDoesNotFit() throws {
        let name = "retriesOfAMixedTarget"
        let reads = try [
            read(name, log: .none),
            read(name, log: .without("' passed (")),
            read(name, replacing: [("' failed (0.002 seconds)", "' passed (0.002 seconds)")]),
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

    // MARK: Private

    private struct Client: XCResultToolInvoking {
        let tests: Data
        let activities: [String: Data]
        let log: Data?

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
                ? Data(#"{"totalTestCount": \#(activities.count)}"#.utf8) : tests
            return try JSONDecoder().decode(type, from: data)
        }
    }

    private struct Read {
        /// The rows of each attempt, with `!` before a failure. The names of the
        /// files are left out.
        let rows: [String]
        let statuses: [String]
        let faults: [Fault]
    }

    private enum Log {
        case asWritten
        case none
        /// Without the attempts whose summary has this text.
        case without(String)

        func data(from document: Any?) throws -> Data? {
            switch self {
            case .asWritten:
                return try document.map { try JSONSerialization.data(withJSONObject: $0) }
            case .none:
                return nil
            case let .without(text):
                let section = try XCTUnwrap(document as? [String: Any])
                return try JSONSerialization.data(withJSONObject: Self.section(
                    section,
                    without: text
                ))
            }
        }

        private static func section(
            _ section: [String: Any],
            without text: String
        ) -> [String: Any] {
            var section = section
            section["subsections"] = (section["subsections"] as? [[String: Any]])?
                .filter {
                    let summary = ($0["testDetails"] as? [String: Any])?["summary"] as? String
                    return summary?.contains(text) != true
                }
                .map { Self.section($0, without: text) }
            return section
        }
    }

    private func read(
        _ name: String, replacing texts: [(String, String)] = [], log: Log = .asWritten
    ) throws -> Read {
        let url = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "xcode-26.6-documents", withExtension: "json")
        )
        let json = try texts.reduce(String(contentsOf: url, encoding: .utf8)) {
            $0.replacingOccurrences(of: $1.0, with: $1.1)
        }
        let all = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: [String: Any]]
        )
        let documents = try XCTUnwrap(all[name])
        let activities = try XCTUnwrap(documents["activities"] as? [String: Any])
        let collector = FaultCollector()
        let reader = try ModernResultReader(
            client: Client(
                tests: JSONSerialization.data(withJSONObject: XCTUnwrap(documents["tests"])),
                activities: activities.mapValues {
                    try JSONSerialization.data(withJSONObject: $0)
                },
                log: log.data(from: documents["log"])
            ),
            payloadStore: nil,
            faultCollector: collector
        )
        let cases = try XCTUnwrap(reader.read()).runs
            .flatMap(\.testables).flatMap(\.nodes).flatMap { node -> [ParsedTestCase] in
                switch node {
                case let .group(group): return group.allTestCases
                case let .testCase(testCase): return [testCase]
                }
            }
        return Read(
            rows: cases.flatMap(\.iterations).map { iteration in
                iteration.activities.map { row in
                    (row.isFailure ? "! " : "") + row.title
                        .replacingOccurrences(of: "Added attachment name ", with: "")
                        .replacingOccurrences(of: ".txt", with: "")
                        .replacingOccurrences(
                            of: #"^F\.swift:(\d+): Issue recorded:"#, with: "$1",
                            options: .regularExpression
                        )
                }.joined(separator: ", ")
            },
            statuses: cases.map { "\($0.name) \($0.status)" }.sorted(),
            faults: collector.faults
        )
    }
}
