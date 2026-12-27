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
    ///
    /// `retried` runs the recorded test twice. Both attempts fail, and only the
    /// second was recorded.
    static func recordingRun(retried: Bool = false) -> ParsedRun {
        let recording = ParsedAttachment(
            name: "Screen Recording",
            filename: "recording.mp4",
            filenameExtension: "mp4",
            payloadReference: recordingReference
        )
        func test(
            _ name: String, _ status: ParsedStatus, _ attachments: [ParsedAttachment]
        ) -> ParsedNode {
            let failure = ParsedActivity(
                title: "Synthetic.swift:42: assertion failed",
                isFailure: true, start: nil, attachments: [], subActivities: []
            )
            let isRetried = attachments.count > 1
            let attempts = attachments.enumerated().map { index, attachment in
                iteration(
                    number: isRetried ? index + 1 : nil,
                    status: status,
                    activities: [activity(title: "Start Test", subActivities: [
                        activity(title: "Inner step", attachments: [attachment]),
                    ])] + (status == .failed ? [failure] : []),
                    isFromRetryRun: isRetried
                )
            }
            return .testCase(testCase(name: name, iterations: attempts))
        }
        return ParsedRun(
            destination: parsedRun.destination,
            logReference: logReference,
            testables: [ParsedTestable(targetName: "SyntheticUITests", groups: [ParsedGroup(
                name: "RecordingSuite",
                identifier: "RecordingSuite",
                duration: 4.5,
                children: [
                    test("testPasses()", .passed, [pngAttachment()]),
                    test("testFailsFirst()", .failed, [pngAttachment()]),
                    test(
                        "testFailsWithRecording()", .failed,
                        retried ? [pngAttachment(), recording] : [recording]
                    ),
                ]
            )])]
        )
    }
}
