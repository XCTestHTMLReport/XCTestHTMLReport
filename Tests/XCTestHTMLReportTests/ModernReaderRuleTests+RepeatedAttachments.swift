//
//  ModernReaderRuleTests+RepeatedAttachments.swift
//
//  The activities list an attachment on the step that made it and again on every
//  step around that one (#733). The documents have the shape Xcode 26.6, 27.1 and
//  27.3 gave macOS unit tests with nested steps.
//

import XCTest
@testable import XCTestHTMLReportCore

extension ModernReaderRuleTests {
    /// Each drawn row, with the ids of its attachments.
    private func rows(
        _ activities: String..., result: String = "Passed", messages: [String] = []
    ) throws -> [String] {
        let document = activities.joined(separator: ",")
        let testCase = try craftedCase(
            testsJSON: Self.testsDocument(result: result, failureMessages: messages),
            activitiesJSON: #"{"testRuns":[{"activities":[\#(document)]}]}"#
        )
        func lines(_ rows: [ParsedActivity], _ indent: String) -> [String] {
            rows.flatMap { row in
                let ids = row.attachments.map { $0.payloadReference ?? "-" }
                let list = ids.isEmpty ? "" : " [\(ids.joined(separator: " "))]"
                return [indent + row.title + list] + lines(row.subActivities, indent + "  ")
            }
        }
        return testCase.iterations.flatMap { lines($0.steps, "") }
    }

    private func step(
        _ title: String, _ attachments: [String], _ children: String..., fields: String = ""
    ) -> String {
        #"""
        {"title":"\#(title)","startTime":1,\#(fields)
         "activityType":"com.apple.dt.xctest.activity-type.userCreated",
         "attachments":[\#(attachments.joined(separator: ","))],
         "childActivities":[\#(children.joined(separator: ","))]}
        """#
    }

    /// All have one name and one content, so only the id tells them apart.
    private func attachment(_ id: String, at time: Int = 2) -> String {
        #"{"uuid":"\#(id)","name":"Shot.png","payloadId":"P","timestamp":\#(time)}"#
    }

    private var shadow: String {
        #"{"title":"Shot","startTime":2}"#
    }

    func testAnAttachmentIsOnlyOnTheStepThatMadeIt() throws {
        let ofD = [attachment("d")]
        let ofC = [attachment("b"), attachment("c")] + ofD
        let rows = try rows(step(
            "A", [attachment("a")] + ofC, shadow,
            step("B", ofC, step("C", ofC, shadow, shadow, step("D", ofD, shadow)))
        ))

        XCTAssertEqual(rows, ["A [a]", "  B", "    C [b c]", "      D [d]"])
    }

    func testEqualAttachmentsOfAStepAndOfTheOneAroundItBothStay() throws {
        let rows = try rows(
            step(
                "outer", [attachment("a"), attachment("b")],
                shadow, step("inner", [attachment("b")], shadow)
            ),
            step("other", [attachment("c")], shadow)
        )

        XCTAssertEqual(rows, ["outer [a]", "  inner [b]", "other [c]"])
    }

    /// Nothing says that two attachments without an id are the same one.
    func testAttachmentsWithoutAnIDStay() throws {
        let unnamed = #"{"name":"Shot.png","payloadId":"P","timestamp":2}"#
        let rows = try rows(step("outer", [unnamed], step("inner", [unnamed], shadow)))

        XCTAssertEqual(rows, ["outer [-]", "  inner [-]"])
    }

    /// The attachments of a failure are not repeated, those beside it are.
    func testAFailureInANestedStepKeepsItsAttachments() throws {
        let flag = #""isAssociatedWithFailure":true,"#
        let failure = #"""
        {"title":"boom","startTime":2,"isAssociatedWithFailure":true,
         "attachments":[\#(attachment("own"))],"childActivities":[\#(shadow),{"title":""}]}
        """#
        let rows = try rows(
            step(
                "outer", [attachment("before")],
                step("inner", [attachment("before")], shadow, failure, fields: flag)
            ),
            result: "Failed", messages: ["F.swift:1: boom"]
        )

        XCTAssertEqual(
            rows, ["outer", "  inner [before]", "    F.swift:1: boom [own]"]
        )
    }

    /// Without types, an empty step that starts as the attachment of a nested one is
    /// added would pass for the row that attachment has.
    func testAnEmptyStepBesideANestedAttachmentIsKept() throws {
        let rows = try rows(#"""
        {"title":"outer","startTime":1,"attachments":[\#(attachment("a"))],"childActivities":[
          {"title":"inner","startTime":1,"attachments":[\#(attachment("a"))],
           "childActivities":[\#(shadow)]},
          {"title":"Pay by card","startTime":2}]}
        """#)

        XCTAssertEqual(rows, ["outer", "  inner [a]", "  Pay by card"])
    }
}
