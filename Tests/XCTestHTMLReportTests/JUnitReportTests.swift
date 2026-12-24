//
//  JUnitReportTests.swift
//
//
//  Created by Guillermo Ignacio Enriquez Gutierrez on 2021/01/17.
//

import Foundation
import SwiftSoup
import XCTest
@testable import XCTestHTMLReportCore

final class JUnitReportTests: XCTestCase {
    let jUnitReport = JUnitReport(
        name: "JUnitReportName<'&\\>",
        suites: [JUnitReport.TestSuite(
            name: "JUnitReportTestSuiteName<'&\\>",
            tests: 1,
            cases: [JUnitReport.TestCase(
                classname: "MyClassName<'&\\>",
                name: "MyName<'&\\>",
                time: 0.002,
                state: .failed,
                results: [
                    JUnitReport.TestResult(title: "TitleHere<'&\\>", state: .systemOut),
                    JUnitReport.TestResult(title: "SystemErrorHere<'&\\>", state: .systemErr),
                    JUnitReport.TestResult(
                        title: "Assertion Failure: <unknown>:0: Application com.example.test is not running",
                        state: .failed
                    ),
                ]
            )]
        )]
    )

    func testXmlTreeLayoutAndAttributes() throws {
        let parser = try SwiftSoup.parse(jUnitReport.xmlString, "", Parser.xmlParser())

        let testSuitesElem = try XCTUnwrap(parser.getElementsByTag("testsuites").first())
        let name = try testSuitesElem.attr("name")
        XCTAssertEqual(Entities.escape(name), "JUnitReportName&lt;\'&amp;\\&gt;")

        let testSuiteElem = testSuitesElem.child(0)
        let suiteName = try testSuiteElem.attr("name")
        let tests = try testSuiteElem.attr("tests")
        XCTAssertEqual(Entities.escape(suiteName), "JUnitReportTestSuiteName&lt;\'&amp;\\&gt;")
        XCTAssertEqual(tests, "1")

        let testCaseElem = testSuiteElem.child(0)
        let testCaseName = try testCaseElem.attr("name")
        let testCaseClassName = try testCaseElem.attr("classname")
        let testCaseTime = try testCaseElem.attr("time")

        XCTAssertEqual(Entities.escape(testCaseName), "MyName&lt;\'&amp;\\&gt;")
        XCTAssertEqual(Entities.escape(testCaseClassName), "MyClassName&lt;\'&amp;\\&gt;")
        // FIXME: #177 This needs a fix. Precision is lost not only here but in various places where numbers are used.
        XCTAssertEqual(testCaseTime, "0.00")

        let systemOutElem = try XCTUnwrap(testCaseElem.getElementsByTag("system-out").first)
        let systemOutText = try systemOutElem.text()
        XCTAssertEqual(Entities.escape(systemOutText), "TitleHere&lt;\'&amp;\\&gt;")

        let systemErrElem = try XCTUnwrap(testCaseElem.getElementsByTag("system-err").first)
        let systemErrText = try systemErrElem.text()
        XCTAssertEqual(Entities.escape(systemErrText), "SystemErrorHere&lt;\'&amp;\\&gt;")

        let failureElem = try XCTUnwrap(testCaseElem.getElementsByTag("failure").first)
        let failureMessage = try failureElem.attr("message")
        XCTAssertEqual(
            Entities.escape(failureMessage),
            "Assertion Failure: &lt;unknown&gt;:0: Application com.example.test is not running"
        )
    }

    func testXmlString() {
        let string = jUnitReport.xmlString
        let expectedString = #"""
        <?xml version='1.0' encoding='UTF-8'?>
        <testsuites name='JUnitReportName&lt;&apos;&amp;\&gt;' tests='1' failures='1' skipped='0'>
          <testsuite name='JUnitReportTestSuiteName&lt;&apos;&amp;\&gt;' tests='1' failures='1' skipped='0'>
          <testcase classname='MyClassName&lt;&apos;&amp;\&gt;' name='MyName&lt;&apos;&amp;\&gt;' time='0.00'>
            <system-out>TitleHere&lt;&apos;&amp;\&gt;</system-out>
            <system-err>SystemErrorHere&lt;&apos;&amp;\&gt;</system-err>
            <failure message='Assertion Failure: &lt;unknown&gt;:0: Application com.example.test is not running'>
            </failure>
          </testcase>
          </testsuite>
        </testsuites>

        """#
        XCTAssertEqual(string, expectedString)
    }

    /// An XML parser turns a raw line break or tab in an attribute into a space
    /// (#155), so only a character reference brings the message back whole.
    /// `\r\n` is one Swift `Character`, which a search for `\n` can miss.
    func testAFailureMessageKeepsItsLineBreaksWhenParsed() throws {
        let messages = [
            "Expected: <100> & \"x\" 'y'\n      Which is: -300\n\tTo be: 400\n",
            "one\r\ntwo\rthree\n\nfive",
            "already &#10; encoded &amp; on one line",
        ]
        for message in messages {
            let xml = report(failingWith: message).xmlString
            XCTAssertEqual(try parsedFailureMessages(in: xml), [message])
        }
    }

    func testOnlyLineBreaksAndTabsChangeInAFailureElement() {
        let result = JUnitReport.TestResult(title: "a <b>\n\tc", state: .failed)
        XCTAssertEqual(
            result.xmlString, "    <failure message='a &lt;b&gt;&#10;&#9;c'>\n    </failure>"
        )
        let output = JUnitReport.TestResult(title: "a\n\tb", state: .systemErr)
        XCTAssertEqual(
            output.xmlString, "    <system-err>a\n\tb</system-err>",
            "element text keeps its line breaks as they are"
        )
    }

    private func report(failingWith message: String) -> JUnitReport {
        var report = jUnitReport
        report.suites[0].cases[0].results = [.init(title: message, state: .failed)]
        return report
    }
}
