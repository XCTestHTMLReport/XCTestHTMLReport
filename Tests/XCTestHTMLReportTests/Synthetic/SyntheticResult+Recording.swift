//
//  SyntheticResult+Recording.swift
//
//  The run the demo clip is recorded from on a pull request.
//

import Foundation
@testable import XCTestHTMLReportCore

extension SyntheticResult {
    static let recordingReference = "payload-recording"

    static var recordingPayloads: StubPayloadProvider {
        StubPayloadProvider(exports: [
            pngReference: StubPayloadProvider.onePixelPNG,
            recordingReference: StubPayloadProvider.shortRecording,
            logReference: StubPayloadProvider.logText,
        ])
    }

    /// What `visual/record-demo.mjs` clicks through: two failed tests, of which
    /// only the second has a screen recording, inside a step of a step, and one
    /// that passed. Read with `recordingPayloads`.
    static var recordingRun: ParsedRun {
        let recording = ParsedAttachment(
            name: "Screen Recording",
            filename: "recording.mp4",
            filenameExtension: "mp4",
            payloadReference: recordingReference
        )
        func test(
            _ name: String, _ status: ParsedStatus, _ attachment: ParsedAttachment
        ) -> ParsedNode {
            let failure = ParsedActivity(
                title: "Synthetic.swift:42: assertion failed",
                isFailure: true, start: nil, attachments: [], subActivities: []
            )
            return .testCase(testCase(name: name, iterations: [iteration(
                number: nil,
                status: status,
                activities: [activity(title: "Start Test", subActivities: [
                    activity(title: "Inner step", attachments: [attachment]),
                ])] + (status == .failed ? [failure] : [])
            )]))
        }
        return ParsedRun(
            destination: parsedRun.destination,
            logReference: logReference,
            testables: [ParsedTestable(targetName: "SyntheticUITests", groups: [ParsedGroup(
                name: "RecordingSuite",
                identifier: "RecordingSuite",
                duration: 4.5,
                children: [
                    test("testPasses()", .passed, pngAttachment()),
                    test("testFailsFirst()", .failed, pngAttachment()),
                    test("testFailsWithRecording()", .failed, recording),
                ]
            )])]
        )
    }
}
