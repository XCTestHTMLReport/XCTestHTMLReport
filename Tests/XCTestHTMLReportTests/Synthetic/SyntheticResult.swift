//
//  SyntheticResult.swift
//
//  Builds a ParsedResult tree from constants. Task 2 extends this to the full
//  tree; Task 1 needs only enough to construct Activity values.
//

import Foundation
@testable import XCTestHTMLReportCore

enum SyntheticResult {
    static let pngReference = "payload-png"
    static let textReference = "payload-text"
    static let logReference = "payload-log"

    static var payloads: StubPayloadProvider {
        StubPayloadProvider(exports: [
            pngReference: StubPayloadProvider.onePixelPNG,
            textReference: StubPayloadProvider.plainText,
            logReference: StubPayloadProvider.logText,
        ])
    }

    static func pngAttachment(reference: String = pngReference) -> ParsedAttachment {
        ParsedAttachment(
            name: "Screenshot",
            filename: "screenshot.png",
            filenameExtension: "png",
            payloadReference: reference
        )
    }

    static func activity(
        title: String,
        attachments: [ParsedAttachment] = [],
        subActivities: [ParsedActivity] = []
    ) -> ParsedActivity {
        ParsedActivity(
            title: title,
            isFailure: false,
            start: Date(timeIntervalSince1970: 0),
            attachments: attachments,
            subActivities: subActivities
        )
    }

    /// Renders parsed activities into model `Activity` values, which is what
    /// `TestScreenshotFlow` consumes.
    static func activities(_ parsed: [ParsedActivity]) -> [Activity] {
        let provider = payloads
        return parsed.enumerated().map { index, item in
            Activity(
                activity: item,
                identifierPath: IdentifierPath.root.appending("activity-\(index)"),
                file: provider,
                renderingMode: .linking,
                downsizeImagesEnabled: false,
                downsizeScaleFactor: 0.5
            )
        }
    }

    static func textAttachment() -> ParsedAttachment {
        ParsedAttachment(
            name: "Log",
            filename: "FileName with DoubleQuote\"SingleQuote'LessThan<GreaterThan>Ampersand&.txt",
            filenameExtension: "txt",
            payloadReference: textReference
        )
    }

    static func iteration(
        number: Int?,
        status: ParsedStatus,
        activities: [ParsedActivity],
        steps: [ParsedActivity]? = nil,
        expectedFailureReasons: [String] = [],
        isFromRetryRun: Bool = false
    ) -> ParsedIteration {
        ParsedIteration(
            iterationNumber: number,
            status: status,
            duration: 1.5,
            activities: activities,
            steps: steps,
            expectedFailureReasons: expectedFailureReasons,
            isFromRetryRun: isFromRetryRun
        )
    }

    static func testCase(
        name: String,
        iterations: [ParsedIteration],
        executionCount: Int = 1
    ) -> ParsedTestCase {
        ParsedTestCase(
            name: name,
            identifier: "Synthetic/\(name)",
            // Left empty even for the parameterized case below: only the
            // modern format names argument *values*, so a synthetic fixture
            // that filled them would be modelling a shape the legacy backend
            // cannot produce. The count is the part both backends carry, and
            // it is what the report renders.
            arguments: [],
            executionCount: max(executionCount, iterations.count),
            iterations: iterations
        )
    }

    static var parsedRun: ParsedRun {
        let standardActivities = [
            activity(title: "Start Test", attachments: []),
            activity(
                title: "Attachments",
                attachments: [pngAttachment(), textAttachment()]
            ),
            activity(
                title: "Nested",
                subActivities: [activity(title: "Inner step")]
            ),
        ]

        let failureActivity = ParsedActivity(
            title: "Synthetic.swift:42: assertion failed",
            isFailure: true,
            start: Date(timeIntervalSince1970: 1),
            attachments: [pngAttachment()],
            subActivities: [],
            details: "(\n\t0   Synthetic  <main> & more + 42\n)"
        )

        // A failure two steps down (#323): the readers give the HTML a tree
        // with the failure in its step, and everything else a flat timeline.
        let nestedFailure = ParsedActivity(
            title: "Synthetic.swift:52: assertion failed inside a step",
            isFailure: true,
            start: Date(timeIntervalSince1970: 2),
            attachments: [],
            subActivities: []
        )
        func failingStep(_ rows: [ParsedActivity]) -> ParsedActivity {
            activity(title: "Failing step", subActivities: [
                activity(title: "Step that passed"),
                activity(title: "Inner failing step", subActivities: rows),
            ])
        }

        let group = ParsedGroup(
            name: "SyntheticSuite",
            identifier: "SyntheticSuite",
            duration: 6,
            children: [
                .testCase(testCase(
                    name: "testPasses()",
                    iterations: [iteration(
                        number: nil,
                        status: .passed,
                        activities: standardActivities
                    )]
                )),
                .testCase(testCase(
                    name: "testFails()",
                    iterations: [iteration(
                        number: nil,
                        status: .failed,
                        activities: standardActivities
                            + [failureActivity, failingStep([]), nestedFailure],
                        steps: standardActivities
                            + [failureActivity, failingStep([nestedFailure])]
                    )]
                )),
                .testCase(testCase(
                    name: "testSkips()",
                    iterations: [iteration(number: nil, status: .skipped, activities: [])]
                )),
                .testCase(testCase(
                    name: "testExpectedlyFails()",
                    iterations: [iteration(
                        number: nil, status: .expectedFailure, activities: [failureActivity],
                        expectedFailureReasons: ["The server rejects <empty> names"]
                    )]
                )),
                .testCase(testCase(
                    name: "testRetries()",
                    iterations: [
                        iteration(
                            number: 1, status: .failed, activities: [failureActivity],
                            isFromRetryRun: true
                        ),
                        iteration(
                            number: 2, status: .passed, activities: standardActivities,
                            isFromRetryRun: true
                        ),
                    ]
                )),
                // Three executions, one row — the parameterized shape (#439,
                // A3b). Added so the synthetic render exercises the second of
                // the toolbar's two numbers: without it every fixture has as
                // many executions as tests, the counts agree by accident, and
                // both the goldens and the browser suite would pass on a build
                // that dropped `executionCount` entirely.
                .testCase(testCase(
                    name: "testParameterized()",
                    iterations: [iteration(
                        number: nil,
                        status: .passed,
                        activities: standardActivities
                    )],
                    executionCount: 3
                )),
            ]
        )

        return ParsedRun(
            destination: ParsedDestination(
                displayName: "Synthetic Device",
                deviceIdentifier: "00000000-0000-0000-0000-000000000000",
                modelName: "Synthetic Model",
                operatingSystemVersion: "1.0"
            ),
            logReference: logReference,
            testables: [ParsedTestable(targetName: "SyntheticTests", groups: [group])]
        )
    }

    /// One failure whose message has several lines, indentation and special
    /// characters (#155), and one with a single line to compare it with. The
    /// step's own name has a line break too: it is not a message, so it must
    /// still be drawn on one line. A run of its own, so the goldens and the
    /// other browser tests keep the fixture they count.
    static var multilineFailureRun: ParsedRun {
        func failing(_ name: String, _ message: String) -> ParsedNode {
            let failure = ParsedActivity(
                title: message, isFailure: true, start: nil, attachments: [], subActivities: []
            )
            return .testCase(testCase(name: name, iterations: [iteration(
                number: nil,
                status: .failed,
                activities: [activity(title: "Step\n  name", subActivities: [failure])]
            )]))
        }
        return ParsedRun(
            destination: parsedRun.destination,
            logReference: logReference,
            testables: [ParsedTestable(targetName: "SyntheticTests", groups: [ParsedGroup(
                name: "MultilineSuite",
                identifier: "MultilineSuite",
                duration: 3,
                children: [
                    failing("testMultiline()", "Expected: <100> & more\n      Which is: -300"),
                    failing("testSingle()", "Expected: <100> & more"),
                ]
            )])]
        )
    }

    /// The run's one action span (#541): 4.25s, against the 10.50s its tests
    /// add up to. Only the difference matters — it is what lets a test tell
    /// the header's Duration and Test time apart. Real runs usually go the
    /// other way, the action including install, launch and start-up, but
    /// parallel testing can make the tests add up to more.
    static let interval = DateInterval(
        start: Date(timeIntervalSince1970: 0),
        end: Date(timeIntervalSince1970: 4.25)
    )

    static var parsedResult: ParsedResult {
        ParsedResult(runs: [parsedRun], actionSpans: [interval])
    }

    /// `parsedRun` with a second target, whose only suite is named after it.
    static var twoTargetRun: ParsedRun {
        let base = parsedRun
        let suite = ParsedGroup(
            name: "SyntheticUITests",
            identifier: "SyntheticUITests",
            duration: 1.5,
            children: [.testCase(testCase(
                name: "testLaunches()",
                iterations: [iteration(number: nil, status: .skipped, activities: [])]
            ))]
        )
        return ParsedRun(
            destination: base.destination,
            logReference: base.logReference,
            testables: base.testables
                + [ParsedTestable(targetName: "SyntheticUITests", groups: [suite])]
        )
    }

    /// The same tree, run against a second destination (#439, A3a).
    ///
    /// Nothing about the report's *content* needs this; navigating it does. A
    /// merged report is the case the device sidebar existed for, and the shell
    /// that replaced the sidebar has to be shown doing the sidebar's whole job
    /// — list the destinations, switch to one, and switch the log with the
    /// tree, which the old shell could not be caught failing at because both
    /// panes lived inside the run being switched.
    ///
    /// The single-run fixture stays the default everywhere else, including
    /// both goldens, so this adds a case rather than changing one.
    static var secondParsedRun: ParsedRun {
        let base = parsedRun
        return ParsedRun(
            destination: ParsedDestination(
                displayName: "Synthetic Device Two",
                deviceIdentifier: "00000000-0000-0000-0000-000000000001",
                modelName: "Synthetic Model Two",
                operatingSystemVersion: "2.0"
            ),
            logReference: base.logReference,
            testables: base.testables
        )
    }
}

extension SyntheticResult {
    static func payloads(addingEmpty reference: String) -> StubPayloadProvider {
        StubPayloadProvider(
            exports: payloads.exports.merging([reference: Data()]) { $1 }
        )
    }

    /// One attachment of each kind the sheet opens differently, by file name.
    /// The page and the `.dat` holding the same page say so once their own
    /// script has run.
    static let attachmentFiles: [(name: String, contents: Data)] = {
        let script = "document.getElementById('state').textContent = 'script ran'"
        let page = "<!doctype html><p id=\"state\">static</p><script>\(script)</script>"
        let xhtml = "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body>page</body></html>"
        return [
            ("page.html", Data(page.utf8)),
            ("page.dat", Data(page.utf8)),
            ("binary.dat", Data([0, 1, 2, 3, 255, 254, 0, 9])),
            ("note.txt", StubPayloadProvider.plainText),
            ("run.log", StubPayloadProvider.logText),
            ("drawing.svg", Data("<svg xmlns=\"http://www.w3.org/2000/svg\"/>".utf8)),
            ("page.xhtml", Data(xhtml.utf8)),
            ("shot.png", StubPayloadProvider.onePixelPNG),
            (unnamedFile, StubPayloadProvider.plainText),
            ("empty.png", Data()),
        ]
    }()

    /// Nobody named this one, so the report calls it "File".
    static let unnamedFile = "0~id.txt"

    static var attachmentPayloads: StubPayloadProvider {
        StubPayloadProvider(exports: Dictionary(
            uniqueKeysWithValues: attachmentFiles.map { ($0.name, $0.contents) }
                + [(logReference, StubPayloadProvider.logText)]
        ))
    }

    /// One test holding `attachmentFiles`, and one attachment whose file is
    /// missing. Read with `attachmentPayloads`.
    static var attachmentRun: ParsedRun {
        let attachments = (attachmentFiles.map(\.name) + ["missing.bin"]).map { name in
            ParsedAttachment(
                name: name == unnamedFile ? nil : name,
                filename: name,
                filenameExtension: (name as NSString).pathExtension,
                payloadReference: name,
                isEmpty: attachmentPayloads.exports[name]?.isEmpty ?? false
            )
        }
        return ParsedRun(
            destination: parsedRun.destination,
            logReference: logReference,
            testables: [ParsedTestable(targetName: "SyntheticTests", groups: [ParsedGroup(
                name: "AttachmentSuite",
                identifier: "AttachmentSuite",
                duration: 1,
                children: [.testCase(testCase(name: "testAttaches()", iterations: [iteration(
                    number: nil,
                    status: .passed,
                    activities: [activity(title: "Attachments", attachments: attachments)]
                )]))]
            )])]
        )
    }
}
