//
//  TestScreenshotFlow.swift
//  XCTestHTMLReport
//

import Foundation

struct TestScreenshotFlow {
    var screenshots: [ScreenshotFlowAttachment]
    var screenshotsTail: [ScreenshotFlowAttachment]

    init?(activities: [Activity]?, tailCount: Int = 3) {
        guard let activities = activities else {
            return nil
        }

        let anyScreenshots = activities.trueForAny { !$0.screenshotAttachments.isEmpty }
        guard anyScreenshots else {
            return nil
        }
        screenshots = activities
            .flatMap {
                $0.screenshotAttachments
                    .map { ScreenshotFlowAttachment(attachment: $0, className: "screenshot-flow") }
            }
        screenshotsTail = activities
            .flatMap {
                $0.screenshotAttachments
                    .map {
                        ScreenshotFlowAttachment(
                            attachment: $0, className: "screenshot-tail", opensPreview: true
                        )
                    }
            }
            .suffix(tailCount)
    }

    /// The line of screenshots under the row of a folded test.
    var tailHTML: String {
        "\n        <div class=\"screenshot-tails\">"
            + screenshotsTail.accumulateHTMLAsString + "</div>"
    }
}

private extension Sequence {
    /// Determines whether any element in the Array matches the conditions defined by the specified
    /// predicate.
    func trueForAny(_ predicate: (Element) -> Bool) -> Bool {
        first(where: predicate) != nil
    }
}

struct ScreenshotFlowAttachment: HTML {
    let attachment: Attachment
    let className: String
    /// Makes the picture a button that opens the preview (#736), named by its
    /// `alt`. Not wrapped in one: a box more for each picture is slow in Safari
    /// when there are thousands. The page makes those of the selected test Tab
    /// stops, and handles their keys.
    var opensPreview = false

    var htmlTemplate: String {
        "<img class=\"\(className)\" src=\"[[SRC]]\" id=\"screenshot-[[FILENAME]]\" "
            + "alt=\"[[NAME]]\" loading=\"lazy\""
            + (opensPreview
                ? " role=\"button\" tabindex=\"-1\" title=\"Open preview\""
                + " data-kind=\"screenshot\" onclick=\"openScreenshotTail(this)\"/>"
                : "/>")
    }

    var htmlPlaceholderValues: [String: String] {
        [
            "SRC": (attachment.source ?? "").stringByEscapingXMLChars,
            "FILENAME": attachment.filename.stringByEscapingXMLChars,
            // The display name, not the file name: a real `.xcresult` names
            // its payloads with an 80-character opaque id, and reading that
            // aloud is worse than the missing `alt` this replaces.
            "NAME": attachment.displayName.stringByEscapingXMLChars,
        ]
    }
}
