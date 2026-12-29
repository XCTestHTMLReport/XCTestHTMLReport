//
//  PlaceholderOrderTests.swift
//
//  Text that reads like a placeholder, not escaping (#439, A3a review; #485).
//
//  A separate file from `HTMLEscapingTests` because it pins a different
//  failure: every value here is correctly escaped and could still change the
//  text around it. `[[` and `]]` are ordinary characters that XML escaping has
//  no reason to touch, so a template filled by one replacement after another
//  would fill the placeholders an earlier value spelled. Every template is
//  filled in one pass instead, and these tests hold that.
//
//  Assertions run against the whole document rather than a extracted region:
//  the strings below are exact enough to be unique, and a document-wide count
//  is the stronger reading of "nothing else appeared".
//

import XCTest
@testable import XCTestHTMLReportCore

final class PlaceholderOrderTests: XCTestCase {
    /// A destination called `[[DEVICE_IDENTIFIER]]` once rendered a
    /// 32-character digest as its own name, and one called
    /// `[[DEVICE_OPTIONS]]` pulled the picker's whole panel of buttons into
    /// the collapsed summary's one-line span.
    func testADestinationNamedAfterAPlaceholderIsNotFilledByIt() {
        let html = placeholderNamedRunHTML()
        let name = "Device [[DEVICE_IDENTIFIER]] and [[DEVICE_OPTIONS]]"
        let label = "\(name) <span class=\"device-row-os\">1.0</span>"

        XCTAssertTrue(
            html.contains(
                "<span class=\"picker-current\" id=\"device-picker-current\">\(label)</span>"
            ),
            "the collapsed summary must hold the destination's own name — not a "
                + "digest standing in for part of it, and not the panel of "
                + "options that name spells"
        )
        XCTAssertTrue(
            html.contains("<span class=\"device-row-name\">\(label)</span>"),
            "and the option must read the same way"
        )
        XCTAssertTrue(
            html.contains("Model [[DEVICE_TALLY]]"),
            "the model is the option's other test-plan string, and must not "
                + "take in the tally"
        )
        XCTAssertEqual(
            occurrences(of: "class=\"device-option\"", in: html), 1,
            "one run is one option — a destination that names a placeholder "
                + "must not be able to put a second control in the picker"
        )
    }

    /// The picker's label and model can each name a placeholder that another
    /// value fills, so no order of replacements shows both as written (#485).
    func testAModelNamedAfterThePickersPlaceholderIsShownAsWritten() {
        let html = report(
            displayName: "Device [[DEVICE_MODEL]]",
            modelName: "Model [[CURRENT_DEVICE]]"
        )

        XCTAssertEqual(
            occurrences(
                of: "<span class=\"device-option-meta\">Model [[CURRENT_DEVICE]]</span>",
                in: html
            ), 1,
            "the model must not take in the name of the current device"
        )
        XCTAssertEqual(
            occurrences(
                of: "Device [[DEVICE_MODEL]] <span class=\"device-row-os\">1.0</span></span>",
                in: html
            ), 2,
            "nor the name the model, in the option and in the collapsed summary"
        )
        XCTAssertEqual(
            occurrences(of: "class=\"device-option\"", in: html), 1,
            "one run is one option"
        )
        XCTAssertEqual(
            occurrences(of: "id=\"device-picker-current\"", in: html), 1,
            "and there is one collapsed summary"
        )
    }

    /// The list of failures shows a test, its message and its suite, and each
    /// can name the placeholder of another or of the card around them (#485).
    func testAFailureNamedAfterAPlaceholderIsListedAsWritten() {
        let name = "test [[MESSAGE]] [[SUITE_NAME]] [[FAILURES_LABEL]]"
        let message = "message [[TEST_NAME]] [[SUITE_NAME]] [[FAILURES_LABEL]]"
        let suite = "Suite [[TEST_NAME]] [[MESSAGE]] [[FAILURES_LABEL]]"
        let html = failingReport(testName: name, message: message, suiteName: suite)

        for expected in [
            "\">\(name)</button>",
            "<span class=\"digest-message\">\(message)</span>",
            "<span class=\"digest-suite\">\(suite)</span>",
            "<span class=\"summary-meta\">1 failure</span>",
        ] {
            XCTAssertEqual(occurrences(of: expected, in: html), 1, expected)
        }
    }

    /// The Tests view and the Logs view are filled apart (#439, A3b), so
    /// neither a test's name nor a log line can take in the other view.
    func testATestNamedAfterTheLogsPlaceholderIsNotFilledByIt() {
        let html = report(
            testName: "test[[LOG_TEXT]]()",
            log: "a line belonging to the log alone"
        )

        try? XCTAssertContains(html, "test[[LOG_TEXT]]()")
        XCTAssertEqual(
            occurrences(of: "a line belonging to the log alone", in: html), 1,
            "the log belongs to the Logs view and nowhere else — a test that "
                + "spells its placeholder must not pull it into the tree"
        )
    }

    func testALogLineNamedAfterTheTreesPlaceholderIsNotFilledByIt() {
        let html = report(
            testName: "testOrdinary()",
            log: "a log line reading [[TEST_SUMMARIES]]"
        )

        try? XCTAssertContains(html, "a log line reading [[TEST_SUMMARIES]]")
        XCTAssertEqual(
            occurrences(of: "testOrdinary()", in: html), 1,
            "and the tree must not be pulled into the log by a line that "
                + "spells its placeholder"
        )
    }

    /// A template is filled in one pass, whatever the values say. Each value
    /// names the other's placeholder, so filling them one after the other
    /// goes wrong in either order.
    func testAValueThatReadsLikeAPlaceholderIsShownAsWritten() {
        XCTAssertEqual(
            "<p>[[A]] [[B]] [[A]] [[C]] [[</p>".fillingPlaceholders(
                with: ["A": "one [[B]]", "B": "two [[A]]"]
            ),
            "<p>one [[B]] two [[A]] one [[B]] [[C]] [[</p>"
        )
    }

    /// The same through a rendered report. An image's name passes through every
    /// level's template: the image's, the activity's, the test's and those
    /// around it. Several names, because templates once were filled in an order
    /// that differed from run to run, so one name could come out right by luck.
    func testAnImageNamedAfterAPlaceholderKeepsItsName() {
        for key in [
            "UUID", "TITLE", "PADDING", "DURATION", "FILENAME", "ICON_CLASS", "ITEM_CLASS",
            "ACTIVITY_TYPE_CLASS", "PAPER_CLIP_CLASS", "RESULT_CLASS",
        ] {
            let name = "Image [[\(key)]]"
            let html = report(imageName: name)
            XCTAssertEqual(
                occurrences(of: "<span class=\"row-name\">\(name)</span>", in: html), 1,
                "\(name) must be its row's name"
            )
            XCTAssertEqual(
                occurrences(of: "alt=\"\(name)\"", in: html), 3,
                "\(name) must be the text of the image and of its two thumbnails"
            )
        }
    }

    /// A run holding one test, whose one activity holds one named image.
    private func report(imageName: String) -> String {
        let image = ParsedAttachment(
            name: imageName,
            filename: "image.png",
            filenameExtension: "png",
            payloadReference: SyntheticResult.pngReference
        )
        let run = ParsedRun(
            destination: SyntheticResult.parsedRun.destination,
            logReference: SyntheticResult.logReference,
            testables: [ParsedTestable(
                targetName: "SyntheticTests",
                groups: [ParsedGroup(
                    name: "SyntheticSuite",
                    identifier: "SyntheticSuite",
                    duration: 1,
                    children: [.testCase(SyntheticResult.testCase(
                        name: "testOrdinary()",
                        iterations: [SyntheticResult.iteration(
                            number: nil,
                            status: .passed,
                            activities: [SyntheticResult.activity(
                                title: "Step", attachments: [image]
                            )]
                        )]
                    ))]
                )]
            )]
        )
        return Summary(
            parsedRuns: [run],
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        ).generatedHtmlReport()
    }

    /// A run holding one failed test.
    private func failingReport(testName: String, message: String, suiteName: String) -> String {
        let failure = ParsedActivity(
            title: message, isFailure: true, start: nil, attachments: [], subActivities: []
        )
        let run = ParsedRun(
            destination: SyntheticResult.parsedRun.destination,
            logReference: SyntheticResult.logReference,
            testables: [ParsedTestable(
                targetName: "SyntheticTests",
                groups: [ParsedGroup(
                    name: suiteName,
                    identifier: "SyntheticSuite",
                    duration: 1,
                    children: [.testCase(ParsedTestCase(
                        name: testName,
                        // The list of failures reads the suite from here.
                        identifier: "\(suiteName)/testOrdinary()",
                        arguments: [],
                        executionCount: 1,
                        iterations: [SyntheticResult.iteration(
                            number: nil, status: .failed, activities: [failure]
                        )]
                    ))]
                )]
            )]
        )
        return Summary(
            parsedRuns: [run],
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        ).generatedHtmlReport()
    }

    /// A run holding one named test and one crafted log.
    private func report(testName: String, log: String) -> String {
        let logReference = "crafted-log"
        let run = ParsedRun(
            destination: SyntheticResult.parsedRun.destination,
            logReference: logReference,
            testables: [ParsedTestable(
                targetName: "SyntheticTests",
                groups: [ParsedGroup(
                    name: "SyntheticSuite",
                    identifier: "SyntheticSuite",
                    duration: 1,
                    children: [.testCase(SyntheticResult.testCase(
                        name: testName,
                        iterations: [SyntheticResult.iteration(
                            number: nil, status: .passed, activities: []
                        )]
                    ))]
                )]
            )]
        )
        return Summary(
            parsedRuns: [run],
            payloads: StubPayloadProvider(exports: [logReference: Data(log.utf8)]),
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        ).generatedHtmlReport()
    }

    private func occurrences(of needle: String, in haystack: String) -> Int {
        haystack.components(separatedBy: needle).count - 1
    }

    /// A run whose destination fields are the literal text of the placeholders
    /// that render them.
    private func placeholderNamedRunHTML() -> String {
        report(
            displayName: "Device [[DEVICE_IDENTIFIER]] and [[DEVICE_OPTIONS]]",
            modelName: "Model [[DEVICE_TALLY]]"
        )
    }

    private func report(displayName: String, modelName: String) -> String {
        let run = ParsedRun(
            destination: ParsedDestination(
                displayName: displayName,
                deviceIdentifier: "00000000-0000-0000-0000-000000000000",
                modelName: modelName,
                operatingSystemVersion: "1.0"
            ),
            logReference: SyntheticResult.logReference,
            testables: SyntheticResult.parsedRun.testables
        )
        return Summary(
            parsedRuns: [run],
            payloads: SyntheticResult.payloads,
            renderingMode: .linking,
            downsizeImagesEnabled: false,
            downsizeScaleFactor: 0.5,
            bundleNames: ["Synthetic"]
        ).generatedHtmlReport()
    }
}
