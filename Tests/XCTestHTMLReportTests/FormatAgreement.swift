//
//  FormatAgreement.swift
//
//  Holds the JSON and JUnit reports of a run to what its HTML report draws (#712): the
//  status of each test, the totals, and the messages of the real failures.
//
//  It reads the three finished reports and has no rule for what is a failure or a known
//  issue. One repeated here would be wrong together with the reader's. Where the formats
//  differ on purpose, the caller lists it by hand.
//
//  It cannot show that a status is wrong: every format asks `ParsedTestCase.status`.
//

import Foundation
import SwiftSoup
@testable import XCTestHTMLReportCore

struct FormatAgreement {
    /// One failure that JSON and JUnit each have, and HTML leaves out on purpose.
    struct Exception {
        /// The identifier of the test.
        let test: String
        let message: String
        let reason: String
    }

    /// What the formats disagree about, a line each.
    private(set) var differences: [String] = []

    /// By format. Each is taken out when it is met.
    private var exceptions: [String: [Exception]]

    init(of summary: Summary, except exceptions: [Exception] = []) throws {
        self.exceptions = ["JSON": exceptions, "JUnit": exceptions]
        let html = try HTMLReport(of: summary)
        try compare(jsonTests(of: summary), with: html)
        try compare(JUnitDocument(of: summary), with: html)
        for (format, unused) in self.exceptions.sorted(by: { $0.key < $1.key }) {
            differences += unused.map {
                "\($0.test): no exception in \(format) any more: \($0.message)"
            }
        }
    }

    private mutating func compare(_ tests: [JSONTest], with html: HTMLReport) {
        expect(tests.count, html.tests.count, "JSON, number of tests")
        // JSON has the order of the bundle, and HTML sorts.
        var tests = Dictionary(grouping: tests, by: \.key)
        for row in html.tests {
            guard let test = tests[row.key]?.first else {
                differences.append("\(row.name): not in JSON")
                continue
            }
            tests[row.key]?.removeFirst()
            expect(test.status, row.status, "\(row.name): JSON, status")
            expect(
                test.attempts.map(\.status), row.attempts.map(\.status),
                "\(row.name): JSON, attempts"
            )
            for (attempt, drawn) in zip(test.attempts, row.attempts) {
                expect(attempt.failures, drawn.failures, in: "JSON", of: row.name)
            }
        }
    }

    private mutating func compare(_ junit: JUnitDocument, with html: HTMLReport) {
        let cases = junit.suites.flatMap(\.cases)
        expect(cases.count, html.tests.count, "JUnit, number of tests")
        for (test, row) in zip(cases, html.tests) {
            expect(test.name, row.name.components(separatedBy: "/").last ?? "", "JUnit, name")
            // JUnit has no word for the others.
            let status = ["failed", "skipped"].contains(row.status) ? row.status : "other"
            expect(test.status, status, "\(row.name): JUnit, status")
            expect(
                test.failures(of: row.attempts),
                row.attempts.filter { $0.status != "skipped" }.flatMap(\.failures),
                in: "JUnit", of: row.name
            )
        }

        var rows = html.tests[...]
        for suite in junit.suites {
            let own = rows.prefix(suite.cases.count)
            rows = rows.dropFirst(own.count)
            expect(suite.totals, Self.junitTotals(of: own), "JUnit, totals of \(suite.name)")
        }
        expect(junit.totals, Self.junitTotals(of: html.tests[...]), "JUnit, totals")
    }

    private static func junitTotals(of rows: ArraySlice<HTMLReport.Row>) -> [String: String] {
        [
            "tests": "\(rows.count)",
            "failures": "\(rows.filter { $0.status == "failed" }.count)",
            "skipped": "\(rows.filter { $0.status == "skipped" }.count)",
        ]
    }

    private mutating func expect<T: Equatable>(_ written: T, _ drawn: T, _ what: String) {
        if written != drawn {
            differences.append("\(what): \(written), but HTML has \(drawn)")
        }
    }

    /// Each message as often as the other format has it, in any order.
    private mutating func expect(
        _ written: [String], _ drawn: [String], in format: String, of test: String
    ) {
        for message in drawn.removing(written) {
            differences.append("\(test): not in \(format), but in HTML: \(message)")
        }
        for message in written.removing(drawn) {
            if let index = exceptions[format]?.firstIndex(where: {
                $0.test == test && $0.message == message
            }) {
                exceptions[format]?.remove(at: index)
            } else {
                differences.append("\(test): in \(format), but not in HTML: \(message)")
            }
        }
    }
}

// MARK: - What the reports say

/// Tells the tests of a report apart. Those of several configurations can share one.
private struct TestKey: Hashable {
    let run: Int
    let target: String
    let identifier: String
}

private struct Attempt {
    let status: String
    let failures: [String]
}

private struct HTMLReport {
    struct Row {
        let key: TestKey
        let status: String
        let attempts: [Attempt]

        var name: String {
            key.identifier
        }
    }

    struct Unexpected: Error {
        let message: String
    }

    /// The class of a row, and what JSON calls that status.
    private static let statuses = [
        "succeeded": "passed", "failed": "failed", "skipped": "skipped", "mixed": "mixed",
        "expected-failure": "expectedFailure", "unknown": "unknown",
    ]

    /// In the order of the model, which is that of JUnit.
    private(set) var tests: [Row] = []

    /// The document says neither the target nor the identifier of a row, so the model
    /// does. All else is read from the document, whose own totals have to fit its rows.
    init(of summary: Summary) throws {
        let document = try SwiftSoup.parse(summary.generatedHtmlReport())
        var drawn: [String: Element] = [:]
        for row in try document.select(".test-summary") {
            for panel in row.children() {
                let id = panel.id()
                if id.hasPrefix("activities-") || id.hasPrefix("iterations-") {
                    let uuid = String(id.dropFirst("activities-".count))
                    try Self.require(drawn.updateValue(row, forKey: uuid) == nil, "\(id) twice")
                }
            }
        }

        let views = try document.select(".run-view[id^=tests_]").array()
        try Self.require(views.count == summary.runs.count, "\(views.count) views")
        for (index, run) in summary.runs.enumerated() {
            var own: [Row] = []
            for target in run.testSummaries {
                for test in target.allTests {
                    guard let row = drawn.removeValue(forKey: test.uuid) else {
                        throw Unexpected(message: "\(test.identifier) has no row")
                    }
                    try own.append(Row(
                        key: TestKey(
                            run: index, target: target.testName, identifier: test.identifier
                        ),
                        status: Self.status(of: row), attempts: Self.attempts(of: row)
                    ))
                }
            }
            var pills: [String: String] = [:]
            for pill in try views[index].select(".pill") {
                let filter = try pill.attr("data-filter")
                pills[Self.statuses[filter] ?? filter] = try pill.text().groupMatch("\\((\\d+)\\)")
            }
            try Self.require(
                pills == Self.totals(of: own, including: "all"), "run \(index) has \(pills)"
            )
            tests += own
        }
        try Self.require(drawn.isEmpty, "\(drawn.count) rows of no test")

        var legend: [String: String] = [:]
        for item in try document.select("li:has(.legend-count)") {
            let swatch = try item.select(".legend-swatch").attr("class")
            let status = swatch.groupMatch("status-tint-(\\S+)") ?? swatch
            legend[Self.statuses[status] ?? status] = try item.select(".legend-count").text()
        }
        try Self.require(legend == Self.totals(of: tests), "the legend has \(legend)")
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        guard condition else {
            throw Unexpected(message: "The HTML report does not fit its rows: \(message)")
        }
    }

    private static func totals(
        of rows: [Row], including all: String? = nil
    ) -> [String: String] {
        var totals = Dictionary(grouping: rows, by: \.status).mapValues { "\($0.count)" }
        all.map { totals[$0] = "\(rows.count)" }
        return totals
    }

    private static func status(of row: Element) throws -> String {
        let known = try row.classNames().compactMap { statuses[$0] }
        try require(known.count == 1, "a row has the statuses \(known)")
        return known[0]
    }

    /// A test that ran once is its own attempt.
    private static func attempts(of row: Element) throws -> [Attempt] {
        let iterations = try row.select(".iteration").array()
        return try (iterations.isEmpty ? [row] : iterations).map { attempt in
            try Attempt(
                status: status(of: attempt),
                failures: attempt.select(".failure-message > .list-item > .row-name").map {
                    $0.textNodes().map { $0.getWholeText() }.joined()
                }
            )
        }
    }
}

private struct JSONTest {
    let key: TestKey
    let status: String
    let attempts: [Attempt]
}

private typealias JSON = [String: Any]

private func jsonTests(of summary: Summary) throws -> [JSONTest] {
    func failures(in activities: Any?) -> [String] {
        (activities as? [JSON] ?? []).flatMap { activity in
            (activity["isFailure"] as? Bool == true ? [activity["title"] as? String ?? ""] : [])
                + failures(in: activity["subActivities"])
        }
    }
    func tests(in node: JSON, run: Int, target: String) -> [JSONTest] {
        guard node["kind"] as? String == "testCase" else {
            return (node["children"] as? [JSON] ?? []).flatMap {
                tests(in: $0, run: run, target: target)
            }
        }
        return [JSONTest(
            key: TestKey(
                run: run, target: target, identifier: node["identifier"] as? String ?? ""
            ),
            status: node["status"] as? String ?? "",
            attempts: (node["iterations"] as? [JSON] ?? []).map {
                Attempt(
                    status: $0["status"] as? String ?? "", failures: failures(in: $0["activities"])
                )
            }
        )]
    }

    let report = try JSONSerialization
        .jsonObject(with: Data(summary.generatedJsonReport().utf8)) as? JSON
    return (report?["runs"] as? [JSON] ?? []).enumerated().flatMap { run, object in
        (object["testables"] as? [JSON] ?? []).flatMap { testable in
            (testable["groups"] as? [JSON] ?? []).flatMap {
                tests(in: $0, run: run, target: testable["targetName"] as? String ?? "")
            }
        }
    }
}

private struct JUnitDocument {
    struct Suite {
        let name: String
        let totals: [String: String]
        let cases: [Case]
    }

    struct Case {
        let name: String
        let status: String
        let messages: [String]

        /// The messages without what is only JUnit's. A failed attempt that recorded no
        /// message still has a `<failure>`. And whether the reason of a skip is here is
        /// not compared: it is a red row in HTML, but no failure.
        func failures(of attempts: [Attempt]) -> [String] {
            let silent = attempts.filter { $0.status == "failed" && $0.failures.isEmpty }
            let skips = attempts.filter { $0.status == "skipped" }.flatMap(\.failures)
            return messages.removing(silent.map { _ in "Test status: failure" } + skips)
        }
    }

    let suites: [Suite]
    let totals: [String: String]

    init(of summary: Summary) throws {
        let document = try XMLDocument(
            xmlString: summary.generatedJunitReport(includeRunDestinationInfo: true),
            options: .nodePreserveWhitespace
        )
        let root = document.rootElement()
        totals = Self.totals(of: root)
        suites = root?.elements(forName: "testsuite").map { suite in
            Suite(
                name: suite.attribute(forName: "name")?.stringValue ?? "",
                totals: Self.totals(of: suite),
                cases: suite.elements(forName: "testcase").map(Self.testCase)
            )
        } ?? []
    }

    private static func totals(of element: XMLElement?) -> [String: String] {
        ["tests", "failures", "skipped"].reduce(into: [:]) {
            $0[$1] = element?.attribute(forName: $1)?.stringValue
        }
    }

    /// Any failed attempt is written, as an error if a retry made up for it.
    private static func testCase(_ element: XMLElement) -> Case {
        let failures = element.elements(forName: "failure")
        let isSkipped = !element.elements(forName: "skipped").isEmpty
        return Case(
            name: element.attribute(forName: "name")?.stringValue ?? "",
            status: isSkipped ? "skipped" : failures.isEmpty ? "other" : "failed",
            messages: failures.map { $0.attribute(forName: "message")?.stringValue ?? "" }
                + element.elements(forName: "system-err").map { $0.stringValue ?? "" }
        )
    }
}

private extension Array where Element == String {
    /// What is left if each of these is taken out once.
    func removing(_ others: [String]) -> [String] {
        others.reduce(into: self) { rest, other in
            rest.firstIndex(of: other).map { _ = rest.remove(at: $0) }
        }
    }
}
