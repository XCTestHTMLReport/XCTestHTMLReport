//
//  ModernResultReader+RunOrder.swift
//  XCTestHTMLReportCore
//
//  In which order the activities document lists the runs of an argument that
//  ran more than once, as far as the tests document tells (#599).
//

import Foundation

extension ModernResultReader {
    /// The repetitions of one node, by their indices, in the order the activities
    /// document most likely has their runs in.
    ///
    /// Arguments with the same description share a node. It lists them by
    /// repetition: the first of each, then the second of each. In a serialized
    /// suite all runs of one argument end before those of the next, so there the
    /// repetitions are sorted by argument. Arguments that ran in parallel end in
    /// any order, which shows if one repetition does not list them in theirs.
    /// The list is then the closer one.
    ///
    /// In a merged bundle with repetitions neither is reliable. See
    /// `attemptOrders(of:among:mayFitRoughly:)`.
    static func likelyRunOrder(of repetitions: [TestNode]) -> [Int] {
        let byArgument = Dictionary(grouping: repetitions.indices) {
            duplicateNumber(of: repetitions[$0])
        }
        .sorted { $0.key < $1.key }
        .map(\.value)
        let isOneRun = byArgument.allSatisfy {
            $0.map { repetitionNumber(of: repetitions[$0]) } == Array(1 ... $0.count)
        }
        let isUnrepeated = repetitions.allSatisfy { repetitionNumber(of: $0) == 0 }
        let isSerialized = zip(repetitions, repetitions.dropFirst()).allSatisfy {
            repetitionNumber(of: $0) != repetitionNumber(of: $1)
                || duplicateNumber(of: $0) <= duplicateNumber(of: $1)
        }
        return (isOneRun || isUnrepeated) && !isSerialized
            ? Array(repetitions.indices) : byArgument.flatMap { $0 }
    }

    /// `nil` for a node that is no repetition, or does not say.
    static func repetitionNumber(of node: TestNode) -> Int? {
        node.nodeType == "Repetition" ? node.nodeIdentifier.flatMap(Int.init) : nil
    }

    /// Which of the arguments with the same description a repetition is of, from
    /// the `disc=1` in its URL. The first has none, and neither does a
    /// bundle that does not say, whose repetitions so stay in their order.
    private static func duplicateNumber(of repetition: TestNode) -> Int {
        repetition.nodeIdentifierURL.map { TestArgumentURL($0).duplicateNumber } ?? 0
    }
}
