//
//  OlderXcodeTests.swift
//
//  What the modern reader makes of the documents of the `xcresulttool` of a real
//  Xcode 26.6 (#644), which writes some things differently from that of 27.1.
//  Changing the output of 27.1 to look older did not show this.
//
//  `xcode-26.6-documents.json` has them for a few tests, as `xcresulttool` wrote
//  them, except that the attachments are left out and the ID of the Mac is `MAC`.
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

    // MARK: Private

    private struct Client: XCResultToolInvoking {
        let tests: Data
        let activities: [String: Data]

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

    private func read(
        _ name: String, replacing texts: [(String, String)] = []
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
                }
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
