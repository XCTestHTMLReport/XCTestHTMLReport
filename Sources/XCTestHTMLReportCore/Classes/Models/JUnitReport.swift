//
//  JUnitReport.swift
//  XCTestHTMLReport
//
//  Created by Chris Ballinger on 4/25/18.
//  Copyright © 2018 Tito. All rights reserved.
//

import Foundation

struct JUnitReport {
    var name: String
    var tests: Int {
        suites.map(\.tests).reduce(0) { $0 + $1 }
    }

    var failures: Int {
        suites.map(\.failures).reduce(0) { $0 + $1 }
    }

    var skipped: Int {
        suites.map(\.skipped).reduce(0) { $0 + $1 }
    }

    var suites: [TestSuite]

    struct TestSuite {
        var name: String
        var tests: Int
        var failures: Int {
            cases.filter { $0.state == .failed }.count
        }

        var skipped: Int {
            cases.filter { $0.state == .skipped }.count
        }

        var cases: [TestCase]
    }

    struct TestCase {
        enum State {
            case unknown
            case failed
            case passed
            case skipped
            case errored
            case mixed
        }

        var classname: String
        var name: String
        var time: TimeInterval
        var state: State
        var results: [TestResult]
        /// Why it was skipped or cancelled. Written only if it was, and empty if
        /// no reason was given.
        var skipReasons: [String] = []
    }

    struct TestResult {
        enum State {
            case unknown
            case failed
            case systemOut
            // Support error output in teamcity
            // For example, find here how teamcity parses system-err: https://github.com/JetBrains/teamcity-xml-tests-reporting/blob/b86b9336679a04653792b2915af8de4941304c75/agent/src/jetbrains/buildServer/xmlReportPlugin/parsers/antJUnit/AntJUnitXmlReportParser.java#L145
            // For more context see: https://github.com/XCTestHTMLReport/XCTestHTMLReport/pull/280
            case systemErr
            case skipped
        }

        var title: String
        var state: State
    }
}

extension JUnitReport: XMLRepresentable {
    /// e.g. <testsuites name='BonMot-iOSTests.xctest' tests='990' failures='2'>
    var xmlString: String {
        var xml = "<?xml version='1.0' encoding='UTF-8'?>\n"
        xml +=
            "<testsuites name='\(name.stringByEscapingXMLAttribute)' tests='\(tests)' failures='\(failures)' skipped='\(skipped)'>\n"

        for suite in suites {
            xml += suite.xmlString
        }

        xml += "</testsuites>\n"

        return xml
    }
}

extension JUnitReport.TestSuite: XMLRepresentable {
    /// e.g. <testsuite name='AccessTests' tests='1' failures='0'>
    var xmlString: String {
        var xml =
            "  <testsuite name='\(name.stringByEscapingXMLAttribute)' tests='\(tests)' failures='\(failures)' skipped='\(skipped)'>\n"

        for testcase in cases {
            xml += testcase.xmlString
        }

        xml += "  </testsuite>\n"

        return xml
    }
}

extension JUnitReport.TestCase: XMLRepresentable {
    /// e.g. <testcase classname='AccessTests'
    /// name='testThatThingsThatShouldBePublicArePublic-iPhone8' time='0.007'/>
    var xmlString: String {
        let timeString = String(format: "%.02f", time)
        var xml =
            "  <testcase classname='\(classname.stringByEscapingXMLAttribute)' name='\(name.stringByEscapingXMLAttribute)' time='\(timeString)'"

        // Skipped tests can have no TestResults (logs) so we need to check the status to add the
        // skipped tag to the xml file
        if state == .skipped {
            xml += ">\n"
            let reason = skipReasons.joined(separator: "\n").stringByEscapingXMLAttribute
            xml += reason.isEmpty ? "    <skipped/>" : "    <skipped message='\(reason)'/>"
            xml += "\n  </testcase>\n"
        } else if results.isEmpty {
            xml += "/>\n"
        } else {
            xml += ">\n"
            xml += results.map(\.xmlString).joined(separator: "\n")
            xml += "\n  </testcase>\n"
        }
        return xml
    }
}

extension JUnitReport.TestResult: XMLRepresentable {
    /// e.g.
    ///   <failure message='XCTAssertEqual failed: (&quot;0.0&quot;) is not equal to
    /// (&quot;1.0&quot;)'/>
    ///   <system-out>Some message logged to std out</system-out>
    var xmlString: String {
        switch state {
        case .failed:
            return "    <failure message='\(title.stringByEscapingXMLAttribute)'>\n    </failure>"
        case .systemOut:
            return "    <system-out>\(title.stringByEscapingXMLText)</system-out>"
        case .systemErr:
            return "    <system-err>\(title.stringByEscapingXMLText)</system-err>"
        case .skipped:
            return "    <skipped />"
        case .unknown:
            // falback to system-out. This is better than printing nothing
            return "    <system-out>\(title.stringByEscapingXMLText)</system-out>"
        }
    }
}

extension JUnitReport {
    init(summary: Summary, includeRunDestinationInfo: Bool) {
        name = "All"
        suites = summary.runs
            .flatMap {
                JUnitReport.TestSuite.suites(
                    for: $0, includeRunDestinationInfo: includeRunDestinationInfo
                )
            }
    }
}

private extension JUnitReport.TestCase {
    init(run: Run, test: Test, includeRunDestinationInfo: Bool) {
        let components = test.identifier.components(separatedBy: "/")
        time = test.duration
        name = components.last ?? ""

        var classname = components.first ?? ""
        if includeRunDestinationInfo {
            classname += " - " + run.runDestination.deviceInfo
        }
        self.classname = classname

        switch test.status {
        case .failure:
            state = .failed
        case .success:
            state = .passed
        case .skipped:
            state = .skipped
        case .mixed:
            state = .mixed
        case .expectedFailure, .unknown:
            // #439 gave expected failures their own `Status` so the HTML can
            // draw them a glyph of their own. That is a rendering change and
            // stops there: JUnit has no expected-failure state, and the two
            // have been reported as `unknown` here since long before the
            // distinction existed. Splitting them is a JUnit-consumer
            // decision, not a side effect of the redesign.
            state = .unknown
        }
        // Activities can be nested in infinite levels so here everything should be flatted
        // To replicate cascading we add some indent
        func flatSubActivities(
            of activity: ParsedActivity,
            indent: Int,
            isFailureFatal: Bool
        ) -> [JUnitReport.TestResult] {
            let t = activity.subActivities
                .flatMap {
                    flatSubActivities(of: $0, indent: indent + 1, isFailureFatal: isFailureFatal)
                }
            return [JUnitReport
                .TestResult(activity: activity, indent: indent, isFailureFatal: isFailureFatal)] + t
        }

        // TODO: Is there any better way to represent multiple iterations in a junit report?
        results = []
        if let testCase = test as? TestCase {
            for (index, iteration) in testCase.iterations.enumerated() {
                // The attempts that make the test's status a failure are the
                // only ones written as `<failure>`, so the counts and the
                // elements agree (#571).
                let isFailureFatal = testCase.standingFailures.contains(index)
                let attempt = iteration
                    .timeline
                    .map { flatSubActivities(of: $0, indent: 0, isFailureFatal: isFailureFatal) }
                    .flatMap { $0 }
                // Not a failure, so it is written like any other row (#695).
                results += iteration.expectedFailureReasons.map {
                    .init(title: "Expected failure: \($0)", state: .systemOut)
                }
                results += attempt

                // In the edge case the test state failed but there were zero failed assertions in
                // the test steps,
                // add a final step that indicates the failed test state
                if isFailureFatal, !attempt.contains(where: { $0.state == .failed }) {
                    results += [.init(title: "Test status: \(iteration.status)", state: .failed)]
                }
            }
            skipReasons = Self.skipReasons(of: testCase)
        }
    }

    /// The reasons of the attempts, arguments and configurations of a skipped test,
    /// in the order of the report, each one once (#717).
    ///
    /// Both readers list a reason as a failure row. A skipped attempt has no other
    /// such row: a real failure makes it failed, and a known issue has no row.
    private static func skipReasons(of testCase: TestCase) -> [String] {
        guard testCase.status == .skipped else {
            return []
        }
        var known: Set<String> = []
        return testCase.iterations
            .flatMap(\.timeline)
            .filter { $0.isFailure && isSkipReason($0.title) }
            .map(\.title)
            .filter { known.insert($0).inserted }
    }

    /// Whether Xcode's text says more than that the test was skipped or cancelled.
    /// It writes that alone if no reason was given, and with a colon or dash after
    /// it if the reason was blank.
    private static func isSkipReason(_ text: String) -> Bool {
        let separators = CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: ":-"))
        return !["", "Test skipped", "Test cancelled", "Test case cancelled"]
            .contains(text.trimmingCharacters(in: separators))
    }
}

private extension JUnitReport.TestResult {
    init(activity: ParsedActivity, indent: Int, isFailureFatal: Bool) {
        title = String(repeating: " ", count: indent * 2) + activity.title
        // The failure flag is all that survives of the legacy activity
        // taxonomy (decision 2): `.systemOut` (user-created) and `.skipped`
        // (skipped-test) lost their only producers with `ActivityType`.
        if activity.isFailure {
            state = isFailureFatal ? .failed : .systemErr
        } else {
            state = .unknown
        }
    }
}

private extension JUnitReport.TestSuite {
    /// One suite per test target, in the run's own order (#539).
    ///
    /// Keyed on the target's name rather than one per `TestSummary`: a test
    /// plan with several configurations yields a summary per configuration for
    /// the same target, and two suites under one name would tell a reader
    /// nothing. `Run` sorts its summaries by that name, so a target's are
    /// adjacent and grouping them never reorders a test case.
    static func suites(for run: Run, includeRunDestinationInfo: Bool) -> [Self] {
        var targets: [(name: String, tests: [Test])] = []
        for summary in run.testSummaries {
            if targets.last?.name == summary.testName {
                targets[targets.count - 1].tests += summary.allTests
            } else {
                targets.append((summary.testName, summary.allTests))
            }
        }
        // A run with no targets has always reported one unnamed, empty suite.
        if targets.isEmpty {
            targets = [("", [])]
        }
        return targets.map { target in
            Self(
                target: target.name,
                tests: target.tests,
                run: run,
                includeRunDestinationInfo: includeRunDestinationInfo
            )
        }
    }

    init(target: String, tests: [Test], run: Run, includeRunDestinationInfo: Bool) {
        var name = target
        if includeRunDestinationInfo {
            name += " - " + run.runDestination.deviceInfo
        }
        self.name = name
        self.tests = tests.count
        cases = tests
            .map {
                JUnitReport
                    .TestCase(
                        run: run,
                        test: $0,
                        includeRunDestinationInfo: includeRunDestinationInfo
                    )
            }
    }
}

extension RunDestination {
    var deviceInfo: String {
        name + " - " + targetDevice.osVersion
    }
}
