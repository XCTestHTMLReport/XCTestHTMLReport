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
            xml += "    <skipped/>"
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
            // The attempts disagree (#571). The ones that decide are also the
            // only ones whose failures are written as `<failure>` below, so
            // the counts and the elements agree.
            let failed = (test as? TestCase)?.decidingFailures.isEmpty == false
            state = failed ? .failed : .mixed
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
            let decidingFailures = testCase.decidingFailures
            for (index, iteration) in testCase.iterations.enumerated() {
                let isFailureFatal = decidingFailures.contains(index)
                let attempt = iteration
                    .timeline
                    .map { flatSubActivities(of: $0, indent: 0, isFailureFatal: isFailureFatal) }
                    .flatMap { $0 }
                results += attempt

                // In the edge case the test state failed but there were zero failed assertions in
                // the test steps,
                // add a final step that indicates the failed test state
                if isFailureFatal, !attempt.contains(where: { $0.state == .failed }) {
                    results += [.init(title: "Test status: \(iteration.status)", state: .failed)]
                }
            }
        }
    }
}

private extension TestCase {
    /// The failed attempts that make this test a failure, by position in
    /// `iterations`. Empty when it passed in the end.
    ///
    /// The last attempt decides, so a failure rescued by a retry is not one of
    /// them. Each argument set of a parameterized test is retried on its own,
    /// so each is judged by its own last attempt.
    ///
    /// Attempts that cannot be put in order have no last one. That is what a
    /// merged bundle gives the modern reader: Xcode lists the separate runs as
    /// repetitions of one test, not in the order they ran. Then every failure
    /// counts except those `wasRetried` can vouch for.
    var decidingFailures: Set<Int> {
        let attemptsByArguments = Dictionary(grouping: iterations.indices) {
            iterations[$0].argumentsID
        }
        let deciding = attemptsByArguments.values.flatMap { attempts -> [Int] in
            let numbers = attempts.map { iterations[$0].iterationNumber ?? 0 }
            if areInOrder(numbers) {
                return Array(attempts.suffix(1))
            }
            return attempts.filter { !wasRetried($0, among: attempts) }
        }
        // An attempt may hold failed assertions and still succeed, so its
        // status is what says it failed.
        return Set(deciding.filter { iterations[$0].didFail })
    }

    /// Whether these are the numbers one run gives its attempts: from 1,
    /// ascending. In a merged bundle Xcode gives an unrepeated run's test the
    /// number 0, and two repeated runs use the same numbers twice.
    private func areInOrder(_ numbers: [Int]) -> Bool {
        numbers.count == 1
            || (numbers[0] > 0 && zip(numbers, numbers.dropFirst()).allSatisfy { $0 < $1 })
    }

    /// Whether every failure with this attempt's number was certainly followed
    /// by another attempt in its own run. Otherwise a run may have ended in
    /// one of them, and nothing says which.
    ///
    /// Certain when at least as many attempts have the next number, or, since
    /// Xcode only retries what failed, when as many retries have it as
    /// attempts failed with this one.
    ///
    /// Xcode's own result for the test is no substitute. For a merged test it
    /// changes with the order of the merge, and can say passed when one of the
    /// runs failed.
    private func wasRetried(_ attempt: Int, among attempts: [Int]) -> Bool {
        guard let number = iterations[attempt].iterationNumber, number > 0 else {
            return false
        }
        let same = attempts.map { iterations[$0] }.filter { $0.iterationNumber == number }
        let next = attempts.map { iterations[$0] }.filter { $0.iterationNumber == number + 1 }
        return next.count >= same.count
            || next.filter(\.isRetry).count >= same.filter(\.didFail).count
    }
}

private extension Iteration {
    var didFail: Bool {
        switch status {
        // An expected failure is the one outcome that is a failure by
        // construction and not a failure by result, so it groups with the
        // non-fatal states exactly as it did while it was `.unknown`.
        case .success, .skipped, .mixed, .unknown, .expectedFailure:
            false
        case .failure:
            true
        }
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
