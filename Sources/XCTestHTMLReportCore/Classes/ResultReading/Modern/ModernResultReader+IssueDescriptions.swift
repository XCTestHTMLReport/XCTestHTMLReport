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
    /// failure it is of. Xcode 27.1 writes the runs as the activities list them,
    /// with the descriptions of warnings and without those of expected failures.
    /// So if there is one text for each failure, it is certain which run each is of.
    ///
    /// Inside a run they are in the order in which the failures were recorded. The
    /// activities are in that of their times, which differs if several threads
    /// record at once, and nothing shows that they did. So the order counts for
    /// nothing there: see `pairing`. A wrong text would mislead, and a missing one
    /// was never announced, so it is no fault.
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
        let title: String?
        let isFailure: Bool
    }

    private static func describedRows(
        in activities: [ActivityNode], store: ModernPayloadStore
    ) -> [DescribedRow] {
        var rows: [DescribedRow] = []
        var position = 0
        func visit(_ nodes: [ActivityNode]) {
            for node in nodes {
                let own = position
                position += 1
                // One exported under the id it is listed with is an attachment
                // like any other.
                if (node.attachments ?? []).contains(where: {
                    isIssueDescription($0) && $0.uuid.map(store.leftOut) ?? false
                }) {
                    rows.append(DescribedRow(
                        position: own, title: node.title,
                        isFailure: node.isAssociatedWithFailure == true
                    ))
                }
                visit(node.childActivities ?? [])
            }
        }
        visit(activities)
        return rows
    }

    /// The texts of the failures, or `nil` if it is not certain which they are.
    ///
    /// Most warnings have a description only because they are long, and then it is
    /// the warning itself, which tells it from those of the failures. A short one
    /// has one of its own, which nothing tells apart. Neither does anything if a
    /// failure has the same text as a long warning.
    private static func failureTexts(
        in texts: [String], count: Int, rows: [DescribedRow]
    ) -> [String]? {
        guard texts.count > count else {
            return texts.count == count ? texts : nil
        }
        let failures = Set(rows.filter(\.isFailure).map(\.title))
        var warnings: [String: Int] = [:]
        for row in rows where !row.isFailure {
            guard let title = row.title, title.utf16.count > longestMessageWithoutDescription,
                  !failures.contains(title)
            else {
                return nil
            }
            warnings[title, default: 0] += 1
        }
        let rest = texts.filter { warnings[$0] == nil }
        let isEachOfAWarning = Dictionary(grouping: texts) { $0 }
            .allSatisfy { text, same in warnings[text].map { same.count <= $0 } ?? true }
        return isEachOfAWarning && rest.count == count ? rest : nil
    }

    /// Xcode describes an issue with a longer message by the message itself.
    private static let longestMessageWithoutDescription = 256

    /// The text of each failure of one run whose is certain, by the position of its
    /// row. `texts` are those of `rows`, in an order that says nothing.
    ///
    /// The text of an uncaught exception is certain. So is what is left if it is all
    /// the same, above all the only text of a run. Otherwise a text can begin with
    /// the message of its failure. But it can also quote that of another one, so this
    /// only counts if it holds for each failure that is left.
    private static func pairing(_ rows: [DescribedRow], with texts: [String]) -> [Int: String] {
        var result = pairs(of: rows, and: texts, by: describesException)
        let rows = rows.filter { result[$0.position] == nil }
        let exceptions = Set(result.values)
        let texts = texts.filter { !exceptions.contains($0) }
        if let text = texts.first, Set(texts).count == 1 {
            rows.forEach { result[$0.position] = text }
            return result
        }
        let named = pairs(of: rows, and: texts) { text, message in
            text == message || text.hasPrefix(message + "\n")
        }
        return named.count == rows.count ? result.merging(named) { $1 } : result
    }

    /// The texts that belong to the message of one row only, by the position of that
    /// row. Rows with the same message must all have the same text.
    private static func pairs(
        of rows: [DescribedRow], and texts: [String], by belongs: (String, String) -> Bool
    ) -> [Int: String] {
        var result: [Int: String] = [:]
        let titles = Dictionary(grouping: rows) { $0.title ?? "" }
        for (title, rows) in titles where !title.isEmpty {
            let own = texts.filter { belongs($0, title) }
            if let text = own.first, own.count == rows.count, Set(own).count == 1,
               !titles.keys.contains(where: { $0 != title && belongs(text, $0) })
            {
                rows.forEach { result[$0.position] = text }
            }
        }
        return result
    }

    /// Whether `text` is what XCTest writes for the uncaught exception that
    /// `message` is of: "reason (Name)" is described as
    /// `failed: caught "Name", "reason"` and the call stack.
    private static func describesException(_ text: String, _ message: String) -> Bool {
        // A reason can have parentheses too, but a name has none.
        guard message.hasSuffix(")"), let name = message.range(of: " (", options: .backwards) else {
            return false
        }
        return text.hasPrefix(
            "failed: caught \"\(message[name.upperBound...].dropLast())\", "
                + "\"\(message[..<name.lowerBound])\"\n"
        )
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
