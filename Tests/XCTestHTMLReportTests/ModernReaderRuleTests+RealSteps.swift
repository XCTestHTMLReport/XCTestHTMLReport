//
//  ModernReaderRuleTests+RealSteps.swift
//
//  A real step can look like one of the rows the modern reader leaves out: the
//  row of an expected failure (#574) or the shadow of an attachment (#575).
//  The typed documents were copied from bundles Xcode 27.1 wrote; the untyped
//  ones stand for a tool that does not state what a row is.
//

import XCTest
@testable import XCTestHTMLReportCore

extension ModernReaderRuleTests {
    /// `  title +attachment`, one line per row of the only iteration.
    private func outline(
        _ activities: String, result: String = "Passed", messages: [String] = []
    ) throws -> [String] {
        let iteration = try craftedCase(
            testsJSON: Self.testsDocument(result: result, failureMessages: messages),
            activitiesJSON: #"{"testRuns":[{"activities":[\#(activities)]}]}"#
        ).iterations[0]
        func lines(_ rows: [ParsedActivity], _ indent: String) -> [String] {
            rows.flatMap { row in
                [indent + row.title + (row.attachments.isEmpty ? "" : " +attachment")]
                    + lines(row.subActivities, indent + "  ")
            }
        }
        let published = lines(iteration.activities, "")
        XCTAssertEqual(lines(iteration.steps, ""), published, "the drawn steps differ")
        return published
    }

    private static let typed = #""activityType":"com.apple.dt.xctest.activity-type.userCreated""#
    private static let frame = #""childActivities":[{"title":""}]"#

    /// #574, as Xcode 27.1 writes it: the step comes first and has the reason
    /// as its name, and only the later, untyped row is the expected failure.
    func testAStepNamedLikeALaterExpectedFailureIsKept() throws {
        let rows = try outline(
            #"""
            {"title":"known","startTime":1,\#(Self.typed),
             "attachments":[{"uuid":"A","payloadId":"P","timestamp":1}],
             "childActivities":[
               {"title":"","startTime":1},
               {"title":"Tap login","startTime":2,\#(Self.typed)}]},
            {"title":"known","startTime":3,\#(Self.typed)},
            {"title":"Check","startTime":4,\#(Self.typed),"childActivities":[
              {"title":"known","startTime":4,\#(Self.frame)}]}
            """#,
            result: "Expected Failure", messages: ["known"]
        )
        XCTAssertEqual(rows, ["known +attachment", "  Tap login", "known", "Check"])
    }

    /// A failure recorded without a source location has no frame, so nothing
    /// but the lack of a type marks its row.
    func testAnExpectedFailureWithNoFrameIsToldFromATypedStep() throws {
        let rows = try outline(
            #"""
            {"title":"known","startTime":1,\#(Self.typed)},
            {"title":"S","startTime":2,\#(Self.typed),"childActivities":[
              {"title":"known","startTime":2}]}
            """#,
            result: "Expected Failure", messages: ["known"]
        )
        XCTAssertEqual(rows, ["known", "S"])
    }

    /// Without types the frame decides. Without either, a row goes only when
    /// it is the one row its message can mean.
    func testExpectedFailuresAreToldApartWithoutActivityTypes() throws {
        func rows(_ activities: String, messages: [String] = ["known"]) throws -> [String] {
            try outline(activities, result: "Expected Failure", messages: messages)
        }
        let step = #"{"title":"known","startTime":1}"#
        let framed = #"{"title":"known","startTime":2,\#(Self.frame)}"#
        let bare = #"{"title":"known","startTime":2}"#

        XCTAssertEqual(try rows("\(step),\(framed)"), ["known"])
        XCTAssertEqual(try rows(bare), [], "the only row the message can mean")
        XCTAssertEqual(
            try rows("\(step),\(bare)"), ["known", "known"],
            "either may be the step, so both stay"
        )
        XCTAssertEqual(
            try rows("\(framed),\(framed)"), ["known", "known"],
            "more rows than messages: one was misread"
        )
        XCTAssertEqual(try rows("\(framed),\(bare)", messages: ["known", "known"]), [])
        XCTAssertEqual(
            try rows(#"""
            {"title":"known","startTime":1,"childActivities":[{"title":"sub","startTime":2}]}
            """#),
            ["known", "  sub"],
            "a row holding a step is not the failure"
        )

        let evidence = #"""
        {"title":"known","startTime":1,
         "attachments":[{"uuid":"A","payloadId":"P","timestamp":1}]}
        """#
        XCTAssertEqual(
            try rows("\(evidence),\(framed)", messages: ["known", "known"]),
            ["known +attachment"],
            "counting alone is not enough to lose an attachment"
        )
        XCTAssertEqual(try rows("\(evidence),\(bare)"), ["known +attachment"])
    }

    /// #575, as Xcode 27.1 writes it. The second step also has the name of the
    /// attachment it starts with.
    func testAnEmptyStepStartingWithAnAttachmentIsKept() throws {
        let rows = try outline(#"""
        {"title":"Checkout","startTime":1,\#(Self.typed),
         "attachments":[{"uuid":"A","payloadId":"P","timestamp":1},
                        {"uuid":"B","payloadId":"Q","timestamp":1}],
         "childActivities":[
           {"title":"","startTime":1},
           {"title":"Pay by card","startTime":1,\#(Self.typed)},
           {"title":"shot","startTime":1},
           {"title":"shot","startTime":1,\#(Self.typed)}]}
        """#)
        XCTAssertEqual(rows, ["Checkout +attachment", "  Pay by card", "  shot"])
    }

    /// Without types each attachment accounts for one row. More rows than that
    /// include a real step, and nothing says which one it is.
    func testAttachmentRowsAreCountedWithoutActivityTypes() throws {
        func rows(_ children: String) throws -> [String] {
            try outline(#"""
            {"title":"Checkout","startTime":1,
             "attachments":[{"uuid":"A","payloadId":"P","timestamp":1}],
             "childActivities":[\#(children)]}
            """#)
        }
        let shadow = #"{"title":"","startTime":1}"#
        XCTAssertEqual(try rows(shadow), ["Checkout +attachment"])
        XCTAssertEqual(
            try rows(shadow + #",{"title":"Pay by card","startTime":1}"#),
            ["Checkout +attachment", "  ", "  Pay by card"]
        )
        XCTAssertEqual(
            try rows(shadow + #",{"title":"Expected failure","startTime":1,\#(Self.frame)}"#),
            ["Checkout +attachment"],
            "a failure's row is no step, so it leaves no doubt about the other"
        )
    }
}
