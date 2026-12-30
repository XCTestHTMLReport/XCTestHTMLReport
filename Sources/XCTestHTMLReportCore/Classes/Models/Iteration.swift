//
//  Iteration.swift
//
//
//  Created by Tyler Vick on 12/27/21.
//

import Foundation

struct Iteration: Test {
    /// Derived from the path assigned by the owning `TestCase`, which is the
    /// only place that knows this iteration's final position among its
    /// siblings.
    let uuid: String

    let title: String
    let identifier: String
    let nodeKind: NodeKind = .testCase // TODO: Modify html template
    let duration: TimeInterval
    let status: Status
    /// The steps as the report draws them, a failure inside its own step.
    let activities: [Activity]
    /// The flat timeline JUnit writes — see `ParsedIteration.activities`.
    let timeline: [ParsedActivity]
    /// See `ParsedIteration.expectedFailureReasons`.
    let expectedFailureReasons: [String]
    /// 1-based repetition number, `nil` when the backend reports none.
    let iterationNumber: Int?
    /// See `ParsedIteration.configuration`.
    let configurationName: String?

    var testScreenshotFlow: TestScreenshotFlow? {
        TestScreenshotFlow(activities: activities)
    }

    init(
        iteration: ParsedIteration,
        identifierPath: IdentifierPath,
        title: String,
        identifier: String,
        file: PayloadProviding,
        renderingMode: Summary.RenderingMode,
        downsizeImagesEnabled: Bool,
        downsizeScaleFactor: CGFloat
    ) {
        uuid = identifierPath.identifier
        self.title = title
        self.identifier = identifier
        status = Status(iteration.status)
        duration = iteration.duration
        iterationNumber = iteration.iterationNumber
        configurationName = iteration.configuration?.name
        timeline = iteration.activities
        expectedFailureReasons = iteration.expectedFailureReasons
        // The reader already placed the failure rows among the steps, so
        // this is a straight one-to-one mapping. Failure rows render one
        // indentation level shallower than regular activities — the old
        // failure-summary initializer defaulted its padding to 0 where
        // activity summaries were given 20 — and that rendered fact survives
        // the port.
        activities = iteration.steps.enumerated().map { index, activity in
            Activity(
                activity: activity,
                identifierPath: identifierPath.appending("activity\(index)"),
                file: file,
                padding: activity.isFailure ? 0 : 20,
                renderingMode: renderingMode,
                downsizeImagesEnabled: downsizeImagesEnabled,
                downsizeScaleFactor: downsizeScaleFactor
            )
        }
    }
}

extension Iteration {
    /// Why it was expected to fail, above its steps.
    var expectedFailureReasonsHTML: String {
        expectedFailureReasons.map {
            HTMLTemplates.expectedFailureReason
                .fillingPlaceholders(with: ["REASON": $0.stringByEscapingXMLChars])
        }.joined()
    }

    /// Names the configuration if there are several, because each has an
    /// `Iteration 1` of its own. A test that ran once in one has no number there.
    private var label: String {
        guard let configurationName else {
            return "Iteration \(iterationNumber ?? 0)"
        }
        return iterationNumber.map { "Iteration \($0), \(configurationName)" } ?? configurationName
    }

    var htmlPlaceholderValues: [String: String] {
        [
            "UUID": uuid,
            "TITLE": label.stringByEscapingXMLChars,
            "DURATION": duration.formattedSeconds,
            "ICON_CLASS": status.cssClass,
            "EXPECTED_FAILURE_REASONS": expectedFailureReasonsHTML,
            "SCREENSHOT_FLOW": testScreenshotFlow?.screenshots.accumulateHTMLAsString ?? "",
            "ACTIVITIES": activities.accumulateHTMLAsString,
        ]
    }

    var htmlTemplate: String {
        HTMLTemplates.iteration
    }
}

extension Iteration: ContainingAttachment {
    var allAttachments: [Attachment] {
        activities.map(\.allAttachments).reduce([], +)
    }
}
