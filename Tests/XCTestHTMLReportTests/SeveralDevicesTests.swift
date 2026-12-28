//
//  SeveralDevicesTests.swift
//
//  What each device of a bundle with several did (#618). The modern format then
//  puts a `Device` node between a test and everything it says of a run, and
//  lists the activities of all devices together. The reader ignored both, so
//  every device showed the same results.
//
//  The crafted documents have the shapes Xcode 27.1 writes.
//

import XCTest
@testable import XCTestHTMLReportCore

final class SeveralDevicesTests: XCTestCase {
    func testAFailureOnOneDeviceIsNoFailureOnTheOther() throws {
        let read = try read([test([
            device("A", result: "Passed", duration: 1),
            device("B", [message("boom", line: 7)], result: "Failed", duration: 3),
        ], result: "Failed", duration: 2)], runs: [
            run("A", [step("on A", 1)]),
            run("B", [step("on B", 1), failure("boom", 2)]),
        ])

        XCTAssertEqual(read.rows, [
            "A t() passed 1.0: on A",
            "B t() failed 3.0: on B, ! F.swift:7: boom",
        ])
        XCTAssertEqual(read.faults, [])
    }

    /// The test as a whole passed, so its own result says nothing of the skip.
    func testASkipOnOneDeviceIsShownThere() throws {
        let read = try read([test([
            device("A", result: "Passed", duration: 1),
            device("B", [message("Test skipped - why")], result: "Skipped", duration: 1),
        ], result: "Passed")], runs: [run("A"), run("B")])

        XCTAssertEqual(
            read.rows, ["A t() passed 1.0: ", "B t() skipped 1.0: ! Test skipped - why"]
        )
    }

    func testAnExpectedFailureIsNoStep() throws {
        let read = try read([test([
            device("A", [message("known A")], result: "Expected Failure", duration: 1),
            device("B", [message("known B")], result: "Expected Failure", duration: 1),
        ], result: "Expected Failure")], runs: [
            run("A", [known("known A", 1)]), run("B", [known("known B", 1)]),
        ])

        XCTAssertEqual(
            read.rows, ["A t() expectedFailure 1.0: ", "B t() expectedFailure 1.0: "]
        )
    }

    /// The runs of the devices come in turns.
    func testRepetitionsAreThoseOfTheDevice() throws {
        func attempts(line: Int) -> [JSON] {
            [
                node("Repetition", "First Run", [message("boom", line: line)], result: "Failed")
                    .merging(["durationInSeconds": 1]) { $1 },
                node("Repetition", "Retry 1", result: "Passed")
                    .merging(["durationInSeconds": 2]) { $1 },
            ]
        }
        let read = try read([test([
            device("A", attempts(line: 5), result: "Passed"),
            device("B", attempts(line: 6), result: "Passed"),
            device("C", result: "Passed", duration: 4),
        ], result: "Passed")], runs: [
            run("A", [failure("boom", 1)]), run("B", [failure("boom", 1)]),
            run("C", [step("on C", 1)]),
            run("A", [step("A again", 2)]), run("B", [step("B again", 2)]),
        ], devices: ["A", "B", "C"])

        XCTAssertEqual(read.rows, [
            "A t() failed 1.0: ! F.swift:5: boom", "A t() passed 2.0: A again",
            "B t() failed 1.0: ! F.swift:6: boom", "B t() passed 2.0: B again",
            "C t() passed 4.0: on C",
        ])
        XCTAssertEqual(read.faults, [])
    }

    func testArgumentsAreThoseOfTheDevice() throws {
        func argument(_ value: String, _ children: [JSON] = [], result: String) -> JSON {
            node("Arguments", value, children, result: result)
                .merging(["durationInSeconds": 1]) { $1 }
        }
        let read = try read([test([
            device("A", [
                argument("1", result: "Passed"), argument("2", result: "Passed"),
            ], result: "Passed"),
            device("B", [
                argument("1", result: "Passed"),
                argument("2", [message("boom", line: 7)], result: "Failed"),
                argument("3", result: "Passed"),
            ], result: "Failed"),
        ], result: "Failed", duration: 1)], runs: [
            run("A", arguments: ["1"]), run("B", arguments: ["1"]), run("A", arguments: ["2"]),
            run("B", [failure("boom", 1)], arguments: ["2"]), run("B", arguments: ["3"]),
        ])

        XCTAssertEqual(
            read.rows, ["A t() passed 2.0: ", "B t() failed 3.0: ! F.swift:7: boom"]
        )
        XCTAssertEqual(read.executionCounts, [2, 3])
    }

    /// A device's configurations hang under it, without a duration beside them.
    func testConfigurationsAreThoseOfTheDevice() throws {
        func configuration(_ id: String, _ children: [JSON] = [], result: String) -> JSON {
            node("Test Plan Configuration", "Configuration \(id)", children, result: result)
                .merging(["nodeIdentifier": id]) { $1 }
        }
        let read = try read([test([
            device("A", [
                configuration("1", result: "Passed"), configuration("2", result: "Passed"),
            ], result: "Passed"),
            device("B", [
                configuration("1", result: "Passed"),
                configuration("2", [message("boom", line: 7)], result: "Failed"),
            ], result: "Failed"),
        ], result: "Failed", duration: 2)], runs: [
            run("A", [step("A1", 1)], configuration: "1"),
            run("B", [step("B1", 1)], configuration: "1"),
            run("A", [step("A2", 2)], configuration: "2"),
            run("B", [failure("boom", 2)], configuration: "2"),
        ])

        XCTAssertEqual(
            read.rows, ["A t() passed 2.0: A1, A2", "B t() failed 2.0: B1, ! F.swift:7: boom"]
        )
    }

    /// Merged runs need not have run the same tests. A suite or target of which
    /// a device ran nothing is not listed there either.
    func testADeviceListsOnlyWhatItRan() throws {
        let read = try read([
            test(named: "both()", [
                device("A", result: "Passed", duration: 1),
                device("B", result: "Passed", duration: 1),
            ], result: "Passed"),
            node("Test Suite", "OnlyB", [
                test(named: "b()", [device("B", result: "Passed", duration: 1)], result: "Passed"),
            ]),
        ], runs: [run("A"), run("B")])

        XCTAssertEqual(
            read.rows, ["A both() passed 1.0: ", "B both() passed 1.0: ", "B b() passed 1.0: "]
        )
        XCTAssertEqual(read.groupNames, [["S"], ["S", "OnlyB"]])
    }

    /// The test must not go missing with the device.
    func testADeviceTheBundleDoesNotListIsShown() throws {
        let read = try read([test([
            device("A", result: "Passed", duration: 1),
            device("X", [message("boom", line: 7)], result: "Failed", duration: 1),
        ], result: "Failed")], runs: [run("A"), run("X", [failure("boom", 1)])], devices: ["A"])

        XCTAssertEqual(
            read.rows, ["A t() passed 1.0: ", "iPhone 17e t() failed 1.0: ! F.swift:7: boom"]
        )
    }

    /// Showing another device's steps would be wrong, and showing none without
    /// a word would hide that some are missing.
    func testMissingActivitiesOfADeviceAreAFault() throws {
        let read = try read([test([
            device("A", result: "Passed", duration: 1),
            device("B", result: "Passed", duration: 1),
        ], result: "Passed")], runs: [run("A", [step("on A", 1)])])

        XCTAssertEqual(read.rows, ["A t() passed 1.0: on A", "B t() passed 1.0: "])
        XCTAssertEqual(read.faults, [Fault(kind: .missingActivities, detail: "S/t()")])
    }

    // MARK: Internal

    typealias JSON = [String: Any]

    // MARK: Private

    private struct CraftedClient: XCResultToolInvoking {
        let tests: Data
        let activities: Data
        let summary: Data
        /// The tests document of the newer schema, which tells known issues from
        /// failures.
        var newer = Data()
        let bundleDescription = "Crafted.xcresult"

        func run(_: [String]) throws -> Data {
            Data()
        }

        func run(_: [String], schemaVersion _: String) throws -> Data {
            newer
        }

        func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
            let document = arguments.contains("activities") ? activities
                : arguments.contains("summary") ? summary : tests
            return try JSONDecoder().decode(type, from: document)
        }
    }

    struct Read {
        /// One per attempt: device, test, status, duration and activities.
        let rows: [String]
        let executionCounts: [Int]
        /// Of each device.
        let groupNames: [[String]]
        let faults: [Fault]
    }

    func node(
        _ type: String, _ name: String, _ children: [JSON] = [], result: String? = nil
    ) -> JSON {
        var node: JSON = ["nodeType": type, "name": name, "children": children]
        node["result"] = result
        return node
    }

    func test(
        named name: String = "t()", _ devices: [JSON], result: String, duration: Double = 9
    ) -> JSON {
        node("Test Case", name, devices, result: result)
            .merging(["nodeIdentifier": "S/\(name)", "durationInSeconds": duration]) { $1 }
    }

    /// Named after the model, so only the identifier tells two apart.
    func device(
        _ id: String, _ children: [JSON] = [], result: String, duration: Double? = nil
    ) -> JSON {
        var device = node("Device", "iPhone 17e", children, result: result)
        device["nodeIdentifier"] = id
        device["durationInSeconds"] = duration
        return device
    }

    func message(_ text: String, line: Int? = nil) -> JSON {
        var message = node("Failure Message", text)
        message["sourceLocation"] = line.map { ["filePath": "/src/F.swift", "lineNumber": $0] }
        return message
    }

    /// - Parameter device: Its ID, with a `/` before the architecture if that is
    ///   needed to tell it apart. `nil` if the run does not say.
    func run(
        _ device: String?, _ activities: [JSON] = [], arguments: [String]? = nil,
        configuration: String = "1"
    ) -> JSON {
        var run: JSON = [
            "activities": activities,
            "testPlanConfiguration": ["configurationId": configuration],
        ]
        run["device"] = device.map(description)
        run["arguments"] = arguments.map { $0.map { ["value": $0] } }
        return run
    }

    private func description(of device: String) -> JSON {
        let parts = device.split(separator: "/").map(String.init)
        var description: JSON = ["deviceId": parts[0], "deviceName": device]
        description["architecture"] = parts.count > 1 ? parts[1] : nil
        return description
    }

    func step(_ title: String, _ start: Int) -> JSON {
        ["title": title, "startTime": start]
    }

    func failure(_ title: String, _ start: Int) -> JSON {
        known(title, start).merging(["isAssociatedWithFailure": true]) { $1 }
    }

    /// Not flagged, but with a frame like a failure's.
    func known(_ title: String, _ start: Int) -> JSON {
        step(title, start).merging(["childActivities": [["title": ""]]]) { $1 }
    }

    /// Reads a bundle with these tests in suite `S`, and these suites beside it.
    ///
    /// - Parameter hasNewerSchema: Whether the tool can say which messages are a
    ///   known issue's: the nodes of the type `Expected Failure`.
    func read(
        _ nodes: [JSON], runs: [JSON], devices: [String] = ["A", "B"],
        hasNewerSchema: Bool = false
    ) throws -> Read {
        let isTest = { (node: JSON) in node["nodeType"] as? String == "Test Case" }
        let suites = [node("Test Suite", "S", nodes.filter(isTest))] + nodes.filter { !isTest($0) }
        let plan = node("Test Plan", "P", [node("Unit test bundle", "B", suites)])
        let collector = FaultCollector()
        let newer = try JSONSerialization.data(withJSONObject: [
            "devices": devices.map(description),
            "testNodes": [plan],
        ])
        let tests = try Data(
            XCTUnwrap(String(bytes: newer, encoding: .utf8)).replacingOccurrences(
                of: #""nodeType":"Expected Failure""#, with: #""nodeType":"Failure Message""#
            ).utf8
        )
        let reader = try ModernResultReader(
            client: CraftedClient(
                tests: tests,
                activities: JSONSerialization.data(withJSONObject: ["testRuns": runs]),
                summary: JSONSerialization.data(withJSONObject: [
                    "totalTestCount": suites.flatMap { $0["children"] as? [JSON] ?? [] }.count,
                ]),
                newer: hasNewerSchema ? newer : Data()
            ),
            payloadStore: nil,
            faultCollector: collector
        )
        let parsed = try XCTUnwrap(reader.read())
        let groups = parsed.runs.map { $0.testables.flatMap(\.groups) }
        let cases = zip(parsed.runs, groups).flatMap { run, groups in
            groups.flatMap(\.allTestCases).map { (run.destination.displayName, $0) }
        }
        return Read(
            rows: cases.flatMap { device, test in
                test.iterations.map { iteration in
                    let titles = iteration.activities.map { ($0.isFailure ? "! " : "") + $0.title }
                    return "\(device) \(test.name) \(iteration.status) \(iteration.duration): "
                        + titles.joined(separator: ", ")
                }
            },
            executionCounts: cases.map(\.1.executionCount),
            groupNames: groups.map { $0.map(\.name) },
            faults: collector.faults
        )
    }
}
