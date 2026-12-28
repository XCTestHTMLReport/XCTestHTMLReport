//
//  ModernResultReader+LeftOutAttachments.swift
//  XCTestHTMLReportCore
//
//  The attachments which `xcresulttool export attachments` leaves out on purpose
//  while the activities still list them: those of expected failures, and the
//  description Xcode adds to an issue.
//

import Foundation

extension ModernResultReader {
    /// `document` without the attachments Xcode does not export under their
    /// id: the ones it made up itself (#633, see `isIssueDescription`), and those
    /// added to an issue that was expected (#614).
    ///
    /// The legacy reader shows neither such an issue nor its attachments. What
    /// a test attaches beside the issue, also inside `XCTExpectFailure`, has a
    /// step of its own and is exported.
    ///
    /// The export says nothing of a payload it cannot find either, so one that
    /// is not there proves nothing by itself. It stays, and is a fault once the
    /// report asks for it, unless its row is that of an expected failure the
    /// tests document knows of.
    ///
    /// - Parameter test: The test the document is of.
    func removingLeftOutAttachments(
        from document: TestActivities, of test: TestNode
    ) -> TestActivities {
        guard let payloadStore else {
            return document
        }
        let messages = Self.unlocatedMessages(in: test)
        let titles = messages.isEmpty
            ? [] : messages.union([Self.expectedFailureWithoutReason])

        func removing(from node: ActivityNode) -> ActivityNode {
            var node = node
            node.attachments = node.attachments?.filter {
                !(Self.isIssueDescription($0) && $0.uuid.map(payloadStore.leftOut) ?? false)
            }
            let attachments = node.attachments ?? []
            if !attachments.isEmpty, titles.contains(node.title ?? ""),
               node.isAssociatedWithFailure != true, hasFrame(node), mayBeFailureRow(node),
               attachments.allSatisfy({ $0.uuid.map(payloadStore.leftOut) ?? false })
            {
                // The row each attachment has below goes with it, or it would
                // pass for a step.
                node.childActivities = node.childActivities?
                    .filter { !isAttachmentShadow($0, in: node) }
                node.attachments = nil
                return node
            }
            node.childActivities = node.childActivities?.map(removing)
            return node
        }

        var document = document
        document.testRuns = document.testRuns?.map { run in
            var run = run
            run.activities = run.activities?.map(removing)
            return run
        }
        return document
    }

    /// Whether this is the "Complete Issue Description.txt" that Xcode 27.1 lists
    /// with any issue that has a detailed description, such as the stack of an
    /// uncaught `NSException`, or a message of more than 256 characters. Most are
    /// runtime warnings, also in a test that passes.
    ///
    /// The bundle records no such attachment, so there is no payload to lose. The
    /// text itself is exported under another id, see `addingIssueDescriptions`. The
    /// missing `payloadId` alone does not say so: a recorded attachment can lack
    /// it too, and is a fault then. But that one has the time it was added.
    static func isIssueDescription(_ attachment: ActivityAttachment) -> Bool {
        attachment.payloadId == nil && attachment.timestamp == nil
            && attachment.name == issueDescriptionName
    }

    static let issueDescriptionName = "Complete Issue Description.txt"

    /// The messages of a test, in any of its runs, that can be of an expected
    /// failure: from Xcode 27.1 on, only a real failure has a location.
    private static func unlocatedMessages(in node: TestNode) -> Set<String> {
        (node.children ?? []).reduce(into: []) { messages, child in
            if child.nodeType == "Failure Message", child.sourceLocation == nil {
                messages.insert(child.name ?? "")
            }
            messages.formUnion(unlocatedMessages(in: child))
        }
    }
}
