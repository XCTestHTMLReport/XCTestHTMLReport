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

    /// XML 1.0 does not allow most control characters, not even as a character
    /// reference, so one in a message made the whole file unreadable (#584).
    /// Every other character comes back from a parser as it was written.
    func testCharactersXMLDoesNotAllowAreReplacedEverywhere() throws {
        try assertParses(
            "\u{1B}[31mred\u{1B}[0m \u{0}\u{8}\u{B}\u{C}\u{1F}\u{FFFE}\u{FFFF}",
            as: "\u{FFFD}[31mred\u{FFFD}[0m "
                + String(repeating: "\u{FFFD}", count: 7)
        )
        let allowed = "tab\t lf\n cr\r crlf\r\n \u{7F}\u{85}\u{9F}\u{2028}\u{D7FF}\u{E000}"
            + "\u{FFFD} é 日本語 👩‍👩‍👧 🇯🇵 \u{10000}\u{10FFFF} & &#27; < > \" ' ]]>"
        try assertParses(allowed, as: allowed)
    }

    /// `<` and a combining mark are one Swift `Character`, which a search for
    /// `<` does not find.
    func testMarkupCharactersAreEscapedBeforeACombiningMark() throws {
        let text = "<\u{338} &\u{301} '\u{301} \"\u{301} >\u{338}"
        try assertParses(text, as: text)
    }

    /// Escaping 1 MB takes well under 0.2 s. It took over 10 s when each escaped
    /// character copied everything before it. CPU time of this thread, so that
    /// a busy machine does not count against it.
    func testEscapingALongMessageDoesNotCopyItForEveryCharacter() {
        let line = "  {\"key\": \"value <a> & 'b'\", \"n\": 12},\r\n"
        let message = String(repeating: line, count: 1048576 / line.utf8.count)
        let result = JUnitReport.TestResult(title: message, state: .failed)

        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let xml = result.xmlString
        let seconds = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9

        XCTAssertGreaterThan(xml.utf8.count, message.utf8.count)
        XCTAssertLessThan(seconds, 2)
    }

    /// Puts `text` everywhere a report writes text it was given, and checks
    /// that a strict parser accepts the report and reads `expected` there.
    private func assertParses(
        _ text: String, as expected: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let states: [JUnitReport.TestResult.State] = [.systemOut, .systemErr, .unknown, .failed]
        let report = JUnitReport(name: text, suites: [.init(name: text, tests: 1, cases: [.init(
            classname: text,
            name: text,
            time: 1,
            state: .failed,
            results: states.map { .init(title: text, state: $0) }
        )])])
        let document = try XMLDocument(data: Data(report.xmlString.utf8))
        for path in [
            "/testsuites/@name",
            "/testsuites/testsuite/@name",
            "//testcase/@classname",
            "//testcase/@name",
            "//testcase/system-out[1]",
            "//testcase/system-out[2]",
            "//testcase/system-err",
            "//testcase/failure/@message",
        ] {
            let nodes = try document.nodes(forXPath: path)
            XCTAssertEqual(nodes.count, 1, path, file: file, line: line)
            // By scalar: `String` equality ignores how a character is composed.
            XCTAssertEqual(
                nodes.first?.stringValue.map { Array($0.unicodeScalars) },
                Array(expected.unicodeScalars),
                path, file: file, line: line
            )
        }
    }

    private func report(failingWith message: String) -> JUnitReport {
        var report = jUnitReport
        report.suites[0].cases[0].results = [.init(title: message, state: .failed)]
        return report
    }
}
