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
    /// not be read, so the run exits 3 like any other degraded report (#594).
    ///
    /// Called after the concurrent reads rather than from inside them, so the
    /// faults are listed in tree order, not completion order.
    func recordUnreadable(_ entries: [ActionTestMetadata]) {
        for metadata in entries where Self.lostItsSummary(metadata) {
            let name = Self.name(of: metadata)
            Logger.warning("Can't read the summary of an attempt of \(name)")
            file.faultCollector.record(.missingActivities, name)
        }
    }

    /// Reports what could not be decoded of the bundle (#569), one fault for
    /// each kind of loss: something a newer Xcode stores differently would
    /// otherwise be a line for every attempt.
    ///
    /// Called only once some run was read: see `recordUnreadablePlans`.
    func recordUndecodable(_ losses: LegacyLosses) {
        // A newer Xcode may be the cause of something unexpected, and the modern
        // reader the way out. That is asked first, since it costs a call.
        var advice = ""
        if losses.hasUnexpected {
            advice = ". A newer Xcode may have written it"
            if file.modernReaderHasTests() {
                advice += "; try --result-reader modern"
            }
        }
        for line in losses.descriptions(advice: advice) {
            file.faultCollector.record(.undecodableData, line)
        }
    }

    static func name(of metadata: ActionTestMetadata) -> String {
        metadata.identifier ?? metadata.name ?? "unnamed test"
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
            iteration.map(\.argumentsID)
                ?? entry.identifierURL.flatMap { TestArgumentURL($0).argumentsID }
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
