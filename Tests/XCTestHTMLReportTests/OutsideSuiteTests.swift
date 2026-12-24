//
//  OutsideSuiteTests.swift
//
//  Swift Testing tests declared outside any suite (#586). Both formats put
//  such a test directly under its target. The legacy reader left it out, and
//  the modern one read it as an empty suite, which counts as a passed test:
//  either way a failure was reported as a pass.
//

import SwiftSoup
import XCTest
@testable import XCTestHTMLReportCore

final class OutsideSuiteTests: XCTestCase {
    // MARK: The sample app's free functions, through each reader

    func testLegacyReaderReportsTestsOutsideASuite() throws {
        guard case .use(.legacy) = ResultBackend.legacy.resolve() else {
            throw XCTSkip("This toolchain no longer provides the legacy xcresulttool commands")
        }
        try assertFreeFunctionsAreReported(by: .legacy)
    }

    func testModernReaderReportsTestsOutsideASuite() throws {
        try assertFreeFunctionsAreReported(by: .modern)
    }

    private func assertFreeFunctionsAreReported(by backend: ResultBackend) throws {
        let url = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "TestResults", withExtension: "xcresult")
        )
        let summary = Summary(
            resultPaths: [url.path],
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            backend: backend
        )
        let expected: [String: Status] = [
            "freeFunctionPasses()": .success,
            "freeFunctionFails()": .failure,
        ]

        let target = try XCTUnwrap(
            summary.runs.flatMap(\.testSummaries).first { $0.testName == "SampleAppUnitTests" }
        )
        XCTAssertEqual(
            target.tests.compactMap { $0 as? TestCase }
                .reduce(into: [:]) { $0[$1.identifier] = $1.status },
            expected
        )

        // HTML: a test row, never a suite's.
        let document = try SwiftSoup.parse(summary.html)
        for (name, status) in expected {
            let titles = try document.select("#view-tests .row-name")
                .filter { try $0.text() == name }
            XCTAssertEqual(titles.count, 1, name)
            let row = try XCTUnwrap(titles.first?.parent()?.parent())
            let classes = try row.className()
            XCTAssertTrue(row.hasClass("test-summary"), "\(name): \(classes)")
            XCTAssertTrue(
                row.hasClass(status == .failure ? "failed" : "succeeded"), "\(name): \(classes)"
            )
        }
        XCTAssertTrue(
            summary.runs.flatMap(\.failureRows).contains { $0.testName == "freeFunctionFails()" },
            "the failure list must name it"
        )

        let failed = try XCTUnwrap(
            summary.junit(includeRunDestinationInfo: false).suites.flatMap(\.cases)
                .first { $0.name == "freeFunctionFails()" }
        )
        XCTAssertEqual(failed.state, .failed)
        XCTAssertEqual(failed.classname, "freeFunctionFails()", "it has no class to name")
        XCTAssertTrue(failed.xmlString.contains("<failure"), failed.xmlString)
    }

    // MARK: The model

    func testATestOutsideASuiteIsATopLevelNodeInJson() throws {
        let json = JsonReport(runs: [run([
            .testCase(testCase("free()", .failed)),
            .group(group("Suite", [.testCase(testCase("Suite/inside()", .passed))])),
        ])]).encoded()

        let document = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        )
        let runs = try XCTUnwrap(document["runs"] as? [[String: Any]])
        let testables = try XCTUnwrap(runs.first?["testables"] as? [[String: Any]])
        let nodes = try XCTUnwrap(testables.first?["groups"] as? [[String: Any]])
        XCTAssertEqual(nodes.map { $0["kind"] as? String }, ["testCase", "group"])
        XCTAssertEqual(nodes.map { $0["identifier"] as? String }, ["free()", "Suite"])
    }

    /// Tests directly under a target can have any mix of results there. What
    /// the run reports must not depend on the order they come in.
    func testRunStatusDoesNotDependOnTheOrderOfTestsOutsideASuite() {
        let cases: [([ParsedStatus], Status)] = [
            ([.failed, .passed], .failure),
            ([.failed, .skipped], .failure),
            ([.failed, .expectedFailure], .failure),
            ([.passed, .skipped], .success),
            ([.passed, .expectedFailure, .skipped], .success),
            ([.skipped, .skipped], .skipped),
        ]
        for (statuses, expected) in cases {
            for ordered in [statuses, statuses.reversed()] {
                let summary = Summary(
                    parsedRuns: [run(ordered.enumerated().map { index, status in
                        .testCase(testCase("test\(index)()", status))
                    })],
                    payloads: SyntheticResult.payloads,
                    renderingMode: .linking,
                    downsizeImagesEnabled: false,
                    downsizeScaleFactor: 0.5,
                    bundleNames: ["Synthetic"]
                )
                XCTAssertEqual(summary.runs.map(\.status), [expected], "\(ordered)")
                XCTAssertEqual(summary.runs.map(\.numberOfTests), [statuses.count])
            }
        }
    }

    // MARK: The legacy placeholder

    /// The shapes legacy writes for a target whose tests are all free
    /// functions: an empty "All tests", or with `-only-testing` an empty
    /// "Selected tests" > "<target>.xctest". Neither is a test.
    func testEmptyWrapperIsDroppedBesideTestsOutsideASuite() {
        let free: [ParsedNode] = [.testCase(testCase("free()", .passed))]
        let suite = group("Suite", [.testCase(testCase("Suite/inside()", .passed))])

        for wrapper in [
            group("All tests", []),
            group("Selected tests", [.group(group("AloneTests.xctest", []))]),
        ] {
            XCTAssertEqual(
                identifiers(
                    LegacyResultReader
                        .droppingEmptyWrappers(beside: free, in: [wrapper, suite])
                ),
                ["free()", "Suite"]
            )
            XCTAssertEqual(
                identifiers(LegacyResultReader.droppingEmptyWrappers(beside: [], in: [wrapper])),
                [wrapper.identifier],
                "with nothing beside it the placeholder is all the target has"
            )
        }
    }

    func testWrapperHoldingAnythingIsKept() {
        let free: [ParsedNode] = [.testCase(testCase("free()", .passed))]
        let holdingTests = group("All tests", [.group(group("BesideTests.xctest", [
            .testCase(testCase("Suite/testOne()", .passed)),
        ]))])
        let holdingACrash = group("All tests", [.group(group(ParsedGroup.systemFailureName, []))])

        for wrapper in [holdingTests, holdingACrash] {
            XCTAssertEqual(
                identifiers(LegacyResultReader.droppingEmptyWrappers(beside: free, in: [wrapper])),
                ["free()", "All tests"]
            )
        }
    }

    // MARK: Private

    private func identifiers(_ nodes: [ParsedNode]) -> [String] {
        nodes.map { node in
            switch node {
            case let .group(group): return group.identifier
            case let .testCase(testCase): return testCase.identifier
            }
        }
    }

    private func group(_ name: String, _ children: [ParsedNode]) -> ParsedGroup {
        ParsedGroup(name: name, identifier: name, duration: 0, children: children)
    }

    private func testCase(_ identifier: String, _ status: ParsedStatus) -> ParsedTestCase {
        ParsedTestCase(
            name: identifier.components(separatedBy: "/").last ?? identifier,
            identifier: identifier,
            arguments: [],
            executionCount: 1,
            iterations: [SyntheticResult.iteration(number: nil, status: status, activities: [])]
        )
    }

    private func run(_ nodes: [ParsedNode]) -> ParsedRun {
        ParsedRun(
            destination: ParsedDestination(
                displayName: "Phone",
                deviceIdentifier: "Phone",
                modelName: "Phone",
                operatingSystemVersion: "1.0"
            ),
            logReference: SyntheticResult.logReference,
            testables: [ParsedTestable(targetName: "AloneTests", nodes: nodes)]
        )
    }
}
