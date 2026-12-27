//
//  ModernResultReader+IssueDescriptions.swift
//  XCTestHTMLReportCore
//
//  What an issue says beyond its message, such as the call stack of an uncaught
//  exception, joined to the row of its failure (#656).
//

import Foundation

/// Where the issues come from whose descriptions are in one list of the manifest.
struct IssueOrigin: Hashable {
    let test: String?
    let deviceID: String?
    let configuration: String?
    let arguments: [String]

    init(
        of attachment: AttachmentManifestEntry.ManifestAttachment, in entry: AttachmentManifestEntry
    ) {
        test = entry.testIdentifierURL ?? entry.testIdentifier
        deviceID = attachment.deviceId
        configuration = attachment.configurationName
        arguments = attachment.arguments ?? []
    }

    init(of run: TestActivities.TestRun, in document: TestActivities) {
        test = document.testIdentifierURL ?? document.testIdentifier
        deviceID = run.device?.deviceId
        configuration = run.testPlanConfiguration?.configurationName
        arguments = (run.arguments ?? []).map { $0.value ?? "" }
    }
}

extension ModernResultReader {
    /// `document` with the description of each failure whose is certain.
    ///
    /// The activities only say that an issue has one. The text is exported, but
    /// under an id that Xcode makes up anew each time, so nothing names the
    /// failure it is of. What does tell is the order: Xcode 27.1 writes the runs
    /// as the activities list them, and the failures of a run as they happened.
    /// It writes the descriptions of warnings among them, and none of expected
    /// failures.
    ///
    /// So the texts are only taken if there is one for each failure. A wrong text
    /// would mislead, and a missing one was never announced, so it is no fault.
    func addingIssueDescriptions(to document: TestActivities) -> TestActivities {
        guard let payloadStore, let runs = document.testRuns else {
            return document
        }
        let rows = runs.map { Self.describedRows(in: $0.activities ?? [], store: payloadStore) }
        guard rows.contains(where: { $0.contains(where: \.isFailure) }) else {
            return document
        }
        var texts = runs.map { _ in [Int: String]() }
        for (origin, indices) in Dictionary(
            grouping: runs.indices, by: { IssueOrigin(of: runs[$0], in: document) }
        ) {
            let failures = indices.map { rows[$0].filter(\.isFailure) }
            let count = failures.reduce(0) { $0 + $1.count }
            guard var rest = Self.failureTexts(
                in: payloadStore.issueDescriptions(of: origin),
                count: count, rows: indices.flatMap { rows[$0] }
            )?[...] else {
                continue
            }
            for (run, failures) in zip(indices, failures) {
                texts[run] = Self.pairing(failures, with: Array(rest.prefix(failures.count)))
                rest = rest.dropFirst(failures.count)
            }
        }

        var document = document
        document.testRuns = zip(runs, texts).map { run, texts in
            var run = run
            var position = 0
            run.activities = run.activities.map { Self.adding(texts, to: $0, from: &position) }
            return run
        }
        return document
    }

    /// The row of an issue that has a description.
    private struct DescribedRow {
        /// Among all rows of the run, in the order of the document.
        let position: Int
        /// That of the step around it.
        let parent: Int?
        let title: String?
        let start: Double?
        let isFailure: Bool
    }

    private static func describedRows(
        in activities: [ActivityNode], store: ModernPayloadStore
    ) -> [DescribedRow] {
        var rows: [DescribedRow] = []
        var position = 0
        func visit(_ nodes: [ActivityNode], in parent: Int?) {
            for node in nodes {
                let own = position
                position += 1
                // One exported under the id it is listed with is an attachment
                // like any other.
                if (node.attachments ?? []).contains(where: {
                    isIssueDescription($0) && $0.uuid.map(store.leftOut) ?? false
                }) {
                    rows.append(DescribedRow(
                        position: own, parent: parent, title: node.title, start: node.startTime,
                        isFailure: node.isAssociatedWithFailure == true
                    ))
                }
                visit(node.childActivities ?? [], in: own)
            }
        }
        visit(activities, in: nil)
        return rows
    }

    /// The texts of the failures, or `nil` if it is not certain which they are.
    ///
    /// Most warnings have a description only because they are long, and then it is
    /// the warning itself, which tells it from those of the failures. A short one has
    /// one of its own, and then a text that reads like it is another issue's.
    private static func failureTexts(
        in texts: [String], count: Int, rows: [DescribedRow]
    ) -> [String]? {
        guard texts.count > count else {
            return texts.count == count ? texts : nil
        }
        var texts = texts
        let titles = Set(rows.filter(\.isFailure).map(\.title))
        for row in rows where !row.isFailure && !titles.contains(row.title) {
            if let title = row.title, title.utf16.count > longestMessageWithoutDescription,
               let index = texts.firstIndex(of: title)
            {
                texts.remove(at: index)
            }
        }
        return texts.count == count ? texts : nil
    }

    /// Xcode describes an issue with a longer message by the message itself.
    private static let longestMessageWithoutDescription = 256

    /// The text of each failure of one run, by the position of its row.
    ///
    /// Rows of one step are in the order in which they happened. Those of
    /// different steps are sorted by time, which does not tell if it is the same
    /// to the millisecond. They have no text then.
    private static func pairing(_ rows: [DescribedRow], with texts: [String]) -> [Int: String] {
        guard rows.allSatisfy({ $0.start != nil }) else {
            return [:]
        }
        let sorted = rows.sorted {
            ($0.start ?? 0, $0.position) < ($1.start ?? 0, $1.position)
        }
        let parents = Dictionary(grouping: sorted) { $0.start }
            .mapValues { Set($0.map(\.parent)) }
        return zip(sorted, texts).reduce(into: [:]) { result, pair in
            if parents[pair.0.start]?.count == 1 {
                result[pair.0.position] = pair.1
            }
        }
    }

    private static func adding(
        _ texts: [Int: String], to nodes: [ActivityNode], from position: inout Int
    ) -> [ActivityNode] {
        var result: [ActivityNode] = []
        for var node in nodes {
            node.issueDescription = texts[position]
            position += 1
            node.childActivities = node.childActivities.map {
                adding(texts, to: $0, from: &position)
            }
            result.append(node)
        }
        return result
    }
}
