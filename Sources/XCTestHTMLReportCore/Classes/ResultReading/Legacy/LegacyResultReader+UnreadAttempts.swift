//
//  LegacyResultReader+UnreadAttempts.swift
//  XCTestHTMLReportCore
//
//  Test attempts whose stored summary cannot be read (#594): the fault they
//  are reported with, and what is still known about them.
//

import Foundation
import XCResultKit

extension LegacyResultReader {
    /// Reports the attempts whose summary the bundle should hold and that could
    /// not be read, so the run exits 3 like any other degraded report (#594),
    /// and those of which a part could not be decoded (#569).
    ///
    /// Called after the concurrent reads rather than from inside them, so the
    /// faults are listed in tree order, not completion order.
    func recordUnreadable<Attempts: Sequence>(_ attempts: Attempts)
        where Attempts.Element == (
            ActionTestMetadata, (iteration: ParsedIteration?, losses: LegacyLosses)
        )
    {
        for (metadata, attempt) in attempts {
            let identifier = metadata.identifier ?? metadata.name ?? "unnamed test"
            if attempt.iteration == nil, Self.lostItsSummary(metadata) {
                Logger.warning("Can't read the summary of an attempt of \(identifier)")
                file.faultCollector.record(.missingActivities, identifier)
            } else if !attempt.losses.isEmpty {
                file.faultCollector.record(
                    .undecodableData, "\(identifier): \(attempt.losses.description)"
                )
            }
        }
    }

    /// Reports what could not be decoded of the invocation record and of the
    /// test plans (#569).
    ///
    /// Called only once some run was read: see `recordUnreadablePlans`.
    func recordUndecodable(
        record: (lostRuns: [String], other: [String]), plans: [LegacyLosses]
    ) {
        for detail in record.lostRuns + record.other {
            file.faultCollector.record(
                .undecodableData, "\(detail) in \(file.url.relativePath)"
            )
        }
        for plan in plans where !plan.isEmpty {
            file.faultCollector.record(.undecodableData, plan.description)
        }
    }

    /// Whether an entry with no readable summary is missing something. One that
    /// points to no summary is complete unless it says there were activities
    /// or failures, which the report then lacks.
    static func lostItsSummary(_ metadata: ActionTestMetadata) -> Bool {
        metadata.summaryRef != nil
            || (metadata.activitySummariesCount ?? 0) > 0
            || (metadata.failureSummariesCount ?? 0) > 0
    }

    /// One test's attempts, with what its entries say in place of each summary
    /// that could not be read: the result and the duration, but no activities.
    ///
    /// Only the summary states the attempt's number and the kind of run, and
    /// without them a rescued failure counts (#594). The test's other attempts
    /// can settle both. The format keeps merged runs apart, so these are the
    /// attempts of one run, numbered from 1 for each argument set. If the
    /// numbers that were read leave exactly as many gaps as there are unread
    /// entries, those are theirs, in the order listed.
    ///
    /// Anything less certain is left without a number and outside a retry run,
    /// so that a failure is counted rather than hidden.
    static func fillingInUnread(
        _ entries: [ActionTestMetadata], read: [ParsedIteration?]
    ) -> [ParsedIteration] {
        let known = read.compactMap { $0 }
        guard known.count < read.count else {
            return known
        }
        let argumentsIDs = zip(entries, read).map { entry, iteration in
            iteration.map(\.argumentsID) ?? argumentsID(in: entry.identifierURL)
        }
        // An entry that names no argument set beside ones that do cannot be
        // told to belong to any of them.
        let canTellArgumentsApart = Set(argumentsIDs.map { $0 == nil }).count == 1
        let isRetryRun = known.contains { $0.isFromRetryRun }
            && known.allSatisfy(\.isFromRetryRun)

        var numbers: [Int: Int] = [:]
        if canTellArgumentsApart, known.contains(where: { $0.iterationNumber != nil }) {
            for positions in Dictionary(grouping: read.indices, by: { argumentsIDs[$0] }).values {
                let unread = positions.filter { read[$0] == nil }
                let taken = positions.compactMap { read[$0]?.iterationNumber }
                let gaps = Set(1 ... positions.count).subtracting(taken).sorted()
                if gaps.count == unread.count {
                    numbers.merge(zip(unread, gaps)) { $1 }
                }
            }
        }
        return entries.indices.map { index in
            read[index] ?? ParsedIteration(
                iterationNumber: numbers[index],
                status: status(entries[index].testStatus),
                duration: entries[index].duration ?? 0,
                activities: [],
                argumentsID: argumentsIDs[index],
                isFromRetryRun: numbers[index] != nil && isRetryRun
            )
        }
    }
}
