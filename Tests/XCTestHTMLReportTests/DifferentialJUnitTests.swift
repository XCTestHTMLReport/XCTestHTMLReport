//
//  DifferentialJUnitTests.swift
//
//  Both readers must put the same tests in the same JUnit suites (#539). In an
//  extension for the reason `DifferentialSummaryHeaderTests` gives.
//

import XCTest
@testable import XCTestHTMLReportCore

extension DifferentialTests {
    func testJUnitSuitesAgreeAcrossBackends() throws {
        try requireBothBackends()

        for fixture in Self.fixtures {
            let legacy = try suiteLines(fixture, .legacy)
            let modern = try suiteLines(fixture, .modern)
            XCTAssertEqual(legacy, modern, "\(fixture): JUnit suites differ between backends")
        }

        // Non-vacuity: one suite per run would satisfy the loop above on any
        // fixture. TestResults runs two targets, one of them holding the
        // Swift Testing tests.
        let names = try summary("TestResults", .modern)
            .junit(includeRunDestinationInfo: false).suites.map(\.name)
        XCTAssertEqual(names, ["SampleAppUITests", "SampleAppUnitTests"])
    }

    /// Both readers write the same reasons (#717).
    func testSkipReasonsAgreeAcrossBackends() throws {
        try requireBothBackends()

        for backend in [ResultBackend.legacy, .modern] {
            let cases = try summary("TestResults", backend)
                .junit(includeRunDestinationInfo: false).suites.flatMap(\.cases)
                .filter { $0.state == .skipped }
            XCTAssertEqual(
                cases.map { "\($0.name): \($0.skipReasons.joined(separator: ", "))" },
                ["testSkipped(): Test skipped - Test skipped"], backend.rawValue
            )
        }
    }

    /// Name, counts and test names per suite. Durations are left out: the two
    /// formats can differ in the last digit.
    private func suiteLines(_ fixture: String, _ backend: ResultBackend) throws -> [String] {
        try summary(fixture, backend).junit(includeRunDestinationInfo: true).suites.map { suite in
            let cases = suite.cases.map(\.name).sorted().joined(separator: ", ")
            return "\(suite.name): \(suite.tests) tests, \(suite.failures) failed, "
                + "\(suite.skipped) skipped [\(cases)]"
        }
    }
}
