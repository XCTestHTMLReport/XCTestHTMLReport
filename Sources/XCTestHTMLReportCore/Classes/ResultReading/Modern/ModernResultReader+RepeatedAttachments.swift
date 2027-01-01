//
//  ModernResultReader+RepeatedAttachments.swift
//  XCTestHTMLReportCore
//
//  The activities list an attachment on the step that made it and again on every
//  step around that one (#733).
//

import Foundation

extension ModernResultReader {
    /// `document` with each attachment only on the innermost row that lists it, which
    /// is where the legacy format has it.
    ///
    /// Only the `uuid` says that two are the same one. Equal screenshots share their
    /// `payloadId` and can share their name, but each has an id of its own, also if a
    /// test adds one `XCTAttachment` twice.
    ///
    /// This comes before all else that reads the rows, because `isAttachmentShadow`
    /// takes a row for that of an attachment its parent lists, and a repeated one has
    /// no row there.
    static func removingRepeatedAttachments(from document: TestActivities) -> TestActivities {
        /// - Returns: The ids of all attachments in `nodes`.
        func clean(_ nodes: inout [ActivityNode]) -> Set<String> {
            var ids: Set<String> = []
            for index in nodes.indices {
                var children = nodes[index].childActivities ?? []
                let inner = clean(&children)
                if !inner.isEmpty {
                    nodes[index].childActivities = children
                    nodes[index].attachments?.removeAll { $0.uuid.map(inner.contains) ?? false }
                }
                ids.formUnion(inner)
                ids.formUnion((nodes[index].attachments ?? []).compactMap(\.uuid))
            }
            return ids
        }

        var document = document
        document.testRuns = document.testRuns?.map { run in
            var run = run
            var activities = run.activities ?? []
            if !clean(&activities).isEmpty {
                run.activities = activities
            }
            return run
        }
        return document
    }
}
