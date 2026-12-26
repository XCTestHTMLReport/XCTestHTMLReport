//
//  WrapperGroupTests.swift
//
//  The levels Xcode adds around a target's suites are not drawn (#267), and
//  nothing else goes with them.
//
//  The shapes are measured, not guessed: Xcode 27.1's from the generated
//  fixtures, the nameless bundle level from the Xcode 13.4.1 bundle attached to
//  the issue, and the user suites named like wrappers from a package whose
//  `@Suite("All tests")` and `@Suite("Fake.xctest")` the modern reader reports
//  under exactly those names.
//

import SwiftSoup
import XCTest
@testable import XCTestHTMLReportCore

final class WrapperGroupTests: XCTestCase {
    // MARK: Legacy

    func testLegacyWrappersAreNotDrawn() throws {
        for outer in ["Selected tests", "All tests"] {
            for bundle in ["AppTests.xctest", ""] {
                let tree = legacy(group(outer, [
                    .group(group(bundle, [
                        .group(group("FirstSuite", [testCase("testOne()")])),
                        .group(group("SecondSuite", [testCase("testTwo()")])),
                    ])),
                ]))
                let page = try document([tree])

                XCTAssertEqual(try suites(page), ["FirstSuite", "SecondSuite"])
                XCTAssertEqual(try tests(page), ["testOne()", "testTwo()"])
                XCTAssertEqual(
                    try page.select(".tests > .summary > .test-summary-group").size(), 2,
                    "the suites take the wrapper's place at the top of the tree"
                )
            }
        }
    }

    /// A swift-testing suite sits beside the wrapper, not inside it.
    func testSuitesBesideAWrapperStay() throws {
        let page = try document([
            legacy(group("All tests", [
                .group(group("AppTests.xctest", [
                    .group(group("FirstSuite", [testCase("testOne()")])),
                ])),
            ])),
            legacy(group("SwiftTestingSuite", [testCase("addition()")])),
        ])

        XCTAssertEqual(try suites(page), ["FirstSuite", "SwiftTestingSuite"])
    }

    /// The name is not enough: each of these is, or may be, somebody's suite.
    func testLegacyGroupsThatOnlyShareAWrappersNameStay() throws {
        let suite = ParsedNode.group(group("FirstSuite", [testCase("testOne()")]))
        let lookalikes = [
            group("All tests", [testCase("testOne()")]),
            group("All tests", [suite]),
            group("Nightly plan", [.group(group("AppTests.xctest", [suite]))]),
            group("AppTests.xctest", [suite]),
            group("", [suite]),
        ]
        for lookalike in lookalikes {
            XCTAssertTrue(
                try suites(document([legacy(lookalike)])).contains(lookalike.name),
                "'\(lookalike.name)' was hidden"
            )
        }
    }

    /// A nested suite's identifier is "Outer/Inner", which no bundle level's is.
    func testLegacyNestedSuitesNamedLikeWrappersStay() throws {
        let inner = ParsedGroup(
            name: "Fake.xctest",
            identifier: "All tests/Fake.xctest",
            duration: 1,
            children: [testCase("inner()")]
        )
        XCTAssertEqual(
            try suites(document([legacy(group("All tests", [.group(inner)]))])),
            ["All tests", "Fake.xctest"]
        )
    }

    /// A childless group is counted as a test, so hiding it would leave the
    /// report stating one more test than it shows.
    func testChildlessWrappersStay() throws {
        XCTAssertEqual(
            try suites(document([legacy(group("Selected tests", []))])), ["Selected tests"]
        )
        XCTAssertEqual(
            try suites(document([
                legacy(group("Selected tests", [.group(group("AppTests.xctest", []))])),
            ])),
            ["AppTests.xctest"]
        )
    }

    // MARK: Modern

    func testModernNamelessBundleLevelIsAWrapper() throws {
        XCTAssertTrue(try isModernWrapper(name: "", url: "test://com.apple.xcode/App/AppTests/"))
    }

    /// From the format to the page: the Xcode 13.4 bundle's own tree.
    func testModernNamelessBundleLevelIsNotDrawn() throws {
        let node = try JSONDecoder().decode(TestNode.self, from: Data(#"""
        {"name": "", "nodeType": "Test Suite",
         "nodeIdentifierURL": "test://com.apple.xcode/App/AppTests/",
         "children": [{"name": "FirstSuite", "nodeType": "Test Suite", "children": [
           {"name": "testOne()", "nodeType": "Test Case"}]}]}
        """#.utf8))
        let reader = ModernResultReader(
            client: XCResultToolClient(bundleURL: URL(fileURLWithPath: "/dev/null")),
            payloadStore: nil,
            faultCollector: FaultCollector()
        )
        let group = try XCTUnwrap(reader.parseGroup(node) {
            SyntheticResult.testCase(
                name: $0.name ?? "",
                iterations: [SyntheticResult.iteration(
                    number: nil,
                    status: .passed,
                    activities: []
                )]
            )
        })
        let page = try document([group])

        XCTAssertEqual(try suites(page), ["FirstSuite"])
        XCTAssertEqual(try tests(page), ["testOne()"])
    }

    func testModernSuitesNamedLikeWrappersAreNot() throws {
        for name in ["All tests", "Selected tests", "Fake.xctest", " ", ""] {
            XCTAssertFalse(
                try isModernWrapper(
                    name: name, url: "test://com.apple.xcode/App/AppTests/UserSuite"
                ),
                "'\(name)' is a suite's display name here"
            )
        }
    }

    func testModernNamelessLevelHoldingAFailureIsNotAWrapper() throws {
        XCTAssertFalse(try isModernWrapper(
            name: "",
            url: "test://com.apple.xcode/App/AppTests/",
            extraChild: #", {"name": "it broke", "nodeType": "Failure Message"}"#
        ))
    }

    // MARK: The target's name

    func testTargetNameHeadsItsSuites() throws {
        let page = try document([group("FirstSuite", [testCase("testOne()")])])
        XCTAssertEqual(
            try page.select(".target-heading").array().map { try $0.text() },
            ["AppTests"]
        )
    }

    func testTargetNameIsNotRepeatedOverItsOnlySuite() throws {
        let only = group("AppTests", [testCase("testOne()")])
        XCTAssertTrue(try document([only]).select(".target-heading").isEmpty())

        let page = try document([only, group("Other", [testCase("testTwo()")])])
        XCTAssertEqual(
            try page.select(".target-heading").size(), 1,
            "with a second suite, the first one's name does not say what the second belongs to"
        )
    }

    /// Beside another target the label is what says where one ends, so it stays
    /// even when it repeats the suite below it. Targets are drawn in name
    /// order, so the two cases put that target second and first.
    func testTargetNameStaysBesideAnotherTarget() throws {
        let suites = [
            group("LoginTests", [testCase("testLogin()")]),
            group("CartTests", [testCase("testCart()")]),
        ]
        func only(_ name: String) -> ParsedTestable {
            ParsedTestable(targetName: name, groups: [group(name, [testCase("testOne()")])])
        }

        XCTAssertEqual(
            try outline(run([
                ParsedTestable(targetName: "AppTests", groups: suites), only("AppUITests"),
            ])),
            [["# AppTests", "LoginTests", "CartTests", "# AppUITests", "AppUITests"]]
        )
        XCTAssertEqual(
            try outline(run([
                only("AppTests"), ParsedTestable(targetName: "AppUITests", groups: suites),
            ])),
            [["# AppTests", "AppTests", "# AppUITests", "LoginTests", "CartTests"]]
        )
        XCTAssertEqual(
            try outline(run([only("AppTests"), only("AppUITests")])),
            [["# AppTests", "AppTests", "# AppUITests", "AppUITests"]]
        )
        XCTAssertEqual(
            try outline(run([only("AppTests"), only("AppTests")])),
            [["# AppTests", "AppTests", "# AppTests", "AppTests"]],
            "one target run under two test plan configurations is two blocks"
        )
    }

    /// A target that draws no row leaves nothing to tell the other one from.
    func testTargetWithNoRowsDoesNotCountAsAnother() throws {
        XCTAssertEqual(
            try outline(run([
                ParsedTestable(targetName: "AppTests", groups: []),
                ParsedTestable(
                    targetName: "AppUITests",
                    groups: [group("AppUITests", [testCase("testOne()")])]
                ),
            ])),
            [["AppUITests"]]
        )
    }

    /// A test outside a suite is a row too (#586), so its target is company for
    /// one whose only suite shares the target's name.
    func testLegacyTargetWithOnlyATestOutsideASuiteCountsAsAnother() throws {
        try assertTargetWithOnlyATestOutsideASuiteCounts { free, suite in
            [
                ParsedTestable(targetName: free, nodes: LegacyResultReader.droppingEmptyWrappers(
                    beside: [testCase("free()")], in: [legacy(group("All tests", []))]
                )),
                ParsedTestable(targetName: suite, nodes: LegacyResultReader.droppingEmptyWrappers(
                    beside: [], in: [legacy(group("All tests", [
                        .group(group("\(suite).xctest", [
                            .group(group(suite, [testCase("testOne()")])),
                        ])),
                    ]))]
                )),
            ]
        }
    }

    func testModernTargetWithOnlyATestOutsideASuiteCountsAsAnother() throws {
        try assertTargetWithOnlyATestOutsideASuiteCounts { free, suite in
            let result = ModernResultReader(
                client: TestsDocumentClient(document: """
                {"devices": [{"deviceId": "D", "deviceName": "Mac", "osVersion": "1.0"}],
                 "testNodes": [{"nodeType": "Test Plan", "name": "P", "children": [
                  {"nodeType": "Unit test bundle", "name": "\(free)", "children": [
                   {"nodeType": "Test Case", "name": "free()", "nodeIdentifier": "free()",
                    "result": "Passed"}]},
                  {"nodeType": "Unit test bundle", "name": "\(suite)", "children": [
                   {"nodeType": "Test Suite", "name": "\(suite)", "children": [
                    {"nodeType": "Test Case", "name": "testOne()",
                     "nodeIdentifier": "\(suite)/testOne()", "result": "Passed"}]}]}]}]}
                """),
                payloadStore: nil,
                faultCollector: FaultCollector()
            ).read()
            return try XCTUnwrap(result?.runs.first).testables
        }
    }

    /// Targets are drawn in name order, so the names put each one first in turn.
    private func assertTargetWithOnlyATestOutsideASuiteCounts(
        _ targets: (_ free: String, _ suite: String) throws -> [ParsedTestable],
        line: UInt = #line
    ) throws {
        XCTAssertEqual(
            try outline(run(targets("AppTests", "CoreTests"))),
            [["# AppTests", "free()", "# CoreTests", "CoreTests"]], line: line
        )
        XCTAssertEqual(
            try outline(run(targets("CoreTests", "AppTests"))),
            [["# AppTests", "AppTests", "# CoreTests", "free()"]], line: line
        )
    }

    /// Several devices or merged bundles are several runs, and only one is on
    /// screen at a time, so each goes by its own targets.
    func testEachRunDecidesForItself() throws {
        let unit = ParsedTestable(
            targetName: "AppTests", groups: [group("AppTests", [testCase("testOne()")])]
        )
        let ui = ParsedTestable(
            targetName: "AppUITests", groups: [group("AppUITests", [testCase("testTwo()")])]
        )
        XCTAssertEqual(
            try outline(run([unit, ui]), run([unit]), run([ui])),
            [["# AppTests", "AppTests", "# AppUITests", "AppUITests"], ["AppTests"], ["AppUITests"]]
        )
    }

    func testTargetNameIsEscaped() {
        let html = summary([group("S", [testCase("t()")])], target: "<b>&").generatedHtmlReport()
        XCTAssertTrue(html.contains("<p class=\"target-heading\">&lt;b&gt;&amp;</p>"))
    }

    // MARK: What does not change

    /// Hiding is the HTML report's alone.
    func testCountsJsonAndJUnitKeepReadingTheWholeTree() {
        let plain = group("All tests", [
            .group(group("AppTests.xctest", [
                .group(group("FirstSuite", [testCase("testOne()")])),
            ])),
        ])
        let marked = legacy(plain)
        XCTAssertTrue(marked.isWrapper, "the precondition: there is something to hide")

        let (before, after) = (summary([plain]), summary([marked]))
        XCTAssertEqual(after.generatedJsonReport(), before.generatedJsonReport())
        XCTAssertTrue(after.generatedJsonReport().contains("AppTests.xctest"))
        XCTAssertEqual(
            after.junit(includeRunDestinationInfo: false).xmlString,
            before.junit(includeRunDestinationInfo: false).xmlString
        )
        XCTAssertEqual(after.runs[0].numberOfTests, 1)
    }
}

// MARK: - Helpers

/// Answers the tests document and has nothing to say about any one test.
private struct TestsDocumentClient: XCResultToolInvoking {
    struct NoDetails: Error {}

    let document: String
    let bundleDescription = "Crafted.xcresult"

    func run(_: [String]) throws -> Data {
        throw NoDetails()
    }

    func json<T: Decodable>(_ arguments: [String], as type: T.Type) throws -> T {
        guard arguments == ["get", "test-results", "tests"] else {
            throw NoDetails()
        }
        return try JSONDecoder().decode(type, from: Data(document.utf8))
    }
}

private extension WrapperGroupTests {
    func testCase(_ name: String) -> ParsedNode {
        .testCase(SyntheticResult.testCase(
            name: name,
            iterations: [SyntheticResult.iteration(number: nil, status: .passed, activities: [])]
        ))
    }

    func group(_ name: String, _ children: [ParsedNode]) -> ParsedGroup {
        ParsedGroup(name: name, identifier: name, duration: 1, children: children)
    }

    /// What the legacy reader makes of a target's top-level group.
    func legacy(_ group: ParsedGroup) -> ParsedGroup {
        LegacyResultReader.markingWrappers(group)
    }

    func isModernWrapper(name: String, url: String, extraChild: String = "") throws -> Bool {
        let json = """
        {"name": "\(name)", "nodeType": "Test Suite", "nodeIdentifierURL": "\(url)",
         "children": [{"name": "FirstSuite", "nodeType": "Test Suite"}\(extraChild)]}
        """
        return try ModernResultReader.isWrapper(
            JSONDecoder().decode(TestNode.self, from: Data(json.utf8))
        )
    }

    func summary(_ groups: [ParsedGroup], target: String = "AppTests") -> Summary {
        summary([run([ParsedTestable(targetName: target, groups: groups)])])
    }

    func run(_ testables: [ParsedTestable]) -> ParsedRun {
        let base = SyntheticResult.parsedRun
        return ParsedRun(
            destination: base.destination,
            logReference: base.logReference,
            testables: testables
        )
    }

    /// Each run's target labels, marked `#`, suites and tests outside a suite,
    /// in page order.
    func outline(_ runs: ParsedRun...) throws -> [[String]] {
        try SwiftSoup.parse(summary(runs).generatedHtmlReport())
            .select(".tests").array().map { view in
                try view.select("""
                .target-heading, .test-summary-group > p > .row-name, \
                .tests > .summary > .test-summary > p > .row-name
                """).array()
                    .map { try ($0.hasClass("target-heading") ? "# " : "") + $0.text() }
            }
    }

    func summary(_ runs: [ParsedRun]) -> Summary {
        Summary(
            parsedRuns: runs,
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        )
    }

    func document(_ groups: [ParsedGroup]) throws -> Document {
        try SwiftSoup.parse(summary(groups).generatedHtmlReport())
    }

    /// Read untrimmed, so a blank name would show up as one.
    func suites(_ page: Document) throws -> [String] {
        try page.select(".test-summary-group > p > .row-name").array().map { try $0.text() }
    }

    func tests(_ page: Document) throws -> [String] {
        try page.select(".test-summary > p > .row-name").array().map { try $0.text() }
    }
}
