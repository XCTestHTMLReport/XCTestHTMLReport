//
//  Activity.swift
//  XCTestHTMLReport
//
//  Created by Titouan van Belle on 22.07.17.
//  Copyright © 2017 Tito. All rights reserved.
//

import Foundation

struct Activity: HTML {
    /// Path-derived, like every other element id (#430). An activity uuid
    /// would have been a field only the legacy backend could populate; a path
    /// digest is backend-neutral and keeps renders byte-reproducible.
    let uuid: String
    let padding: Int
    let attachments: [Attachment]

    var title: String
    var subActivities: [Activity]
    /// All that survives of the legacy activity taxonomy — see "Deciding the
    /// model before the port", answer 2.
    let isFailure: Bool
    let failureContent: ParsedActivity.FailureContent
    let details: ActivityDetails?

    var hasGlobalAttachment: Bool {
        let hasDirectAttachment = !attachments.isEmpty
        let subActivitesHaveAttachments = subActivities
            .reduce(false) { $0 || $1.hasGlobalAttachment }
        return hasDirectAttachment || subActivitesHaveAttachments
    }

    var hasFailingSubActivities: Bool {
        failingActivityRecursive != nil
    }

    var failingActivity: Activity? {
        isFailure ? self : nil
    }

    var failingActivityRecursive: Activity? {
        subActivities.first(where: { $0.failingActivityRecursive != nil }) ?? failingActivity
    }

    /// Whether a failure is drawn somewhere below this row. Such a step starts
    /// open, so expanding a test shows its failures without a second click.
    private var containsFailure: Bool {
        subActivities.contains(where: \.hasFailingSubActivities)
    }

    /// Every row holding a failure is drawn as one, but only the failure's own
    /// title is a message, which keeps its line breaks (#155).
    var cssClasses: String {
        if isFailure {
            return "activity-assertion-failure failure-message"
        }
        return hasFailingSubActivities ? "activity-assertion-failure" : ""
    }

    init(
        activity: ParsedActivity,
        identifierPath: IdentifierPath,
        file: PayloadProviding,
        padding: Int = 0,
        renderingMode: Summary.RenderingMode,
        downsizeImagesEnabled: Bool,
        downsizeScaleFactor: CGFloat
    ) {
        uuid = identifierPath.identifier
        title = activity.title
        isFailure = activity.isFailure
        failureContent = activity.failureContent
        details = activity.details.map { ActivityDetails(text: $0, padding: padding + 18) }
        subActivities = activity.subActivities.enumerated().map { index, sub in
            Activity(
                activity: sub,
                identifierPath: identifierPath.appending("activity\(index)"),
                file: file,
                padding: padding + 10,
                renderingMode: renderingMode,
                downsizeImagesEnabled: downsizeImagesEnabled,
                downsizeScaleFactor: downsizeScaleFactor
            )
        }
        attachments = activity.attachments.map { attachment in
            autoreleasepool {
                Attachment(
                    attachment: attachment,
                    file: file,
                    padding: padding + 16,
                    renderingMode: renderingMode,
                    downsizeImagesEnabled: downsizeImagesEnabled,
                    downsizeScaleFactor: downsizeScaleFactor
                )
            }
        }
        self.padding = padding
    }

    // PRAGMA MARK: - HTML

    var htmlTemplate = HTMLTemplates.activity

    var htmlPlaceholderValues: [String: String] {
        [
            "UUID": uuid,
            "TITLE": title.stringByEscapingXMLChars,
            "PAPER_CLIP_CLASS": hasGlobalAttachment ? "inline-block" : "none",
            "PADDING": (subActivities.isEmpty && attachments.isEmpty) ? String(padding + 18) :
                String(padding),
            "DETAILS": details?.html ?? "",
            "ACTIVITY_TYPE_CLASS": cssClasses,
            "HAS_SUB-ACTIVITIES_CLASS": (subActivities.isEmpty && attachments.isEmpty) ?
                "no-drop-down" : "",
            "DROPPED_CLASS": containsFailure ? " dropped" : "",
            "PANEL_STYLE": containsFailure ? " style=\"display: block\"" : "",
            "SUB_ACTIVITY": subActivities.accumulateHTMLAsString,
            "ATTACHMENTS": attachments.accumulateHTMLAsString,
        ]
    }
}

/// What a failure says beyond its message (#656), folded below its row.
struct ActivityDetails: HTML {
    let text: String
    let padding: Int

    var htmlTemplate = HTMLTemplates.activityDetails

    var htmlPlaceholderValues: [String: String] {
        ["TEXT": text.stringByEscapingXMLChars, "PADDING": String(padding)]
    }
}

extension Activity: ContainingAttachment {
    var screenshotAttachments: [Attachment] {
        allAttachments.filter(\.isScreenshot)
    }

    var allAttachments: [Attachment] {
        attachments + subAttachments
    }

    var subAttachments: [Attachment] {
        subActivities.map(\.allAttachments).reduce([], +)
    }
}
