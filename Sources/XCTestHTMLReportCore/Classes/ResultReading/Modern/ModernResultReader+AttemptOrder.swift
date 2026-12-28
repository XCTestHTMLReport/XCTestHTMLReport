//
//  ModernResultReader+AttemptOrder.swift
//  XCTestHTMLReportCore
//
//  Which run of the activities document each attempt of a test is, in a merged
//  bundle (#630, #649).
//

import Foundation

extension ModernResultReader {
    /// For each repetition of a test without arguments, the index of its run.
    ///
    /// The tests document takes the runs as the activities document lists them
    /// and sorts them by name. So the two agree if the test was repeated in one
    /// test run only. In a merged bundle a run moves only if it is certain which
    /// repetition it is. The others stay at their position, or take what is
    /// left, in order.
    func runIndices(
        of repetitions: [TestNode], in runs: [TestActivities.TestRun]
    ) -> [Int] {
        let positions = Array(repetitions.indices)
        guard let certain = certainRepetitions(of: runs, among: repetitions) else {
            return positions
        }

        var runOfRepetition = [Int?](repeating: nil, count: repetitions.count)
        for case let (run, repetition?) in zip(runs.indices, certain) {
            runOfRepetition[repetition] = run
        }
        var left = Set(runs.indices.filter { certain[$0] == nil })
        for index in positions where runOfRepetition[index] == nil && left.contains(index) {
            runOfRepetition[index] = index
            left.remove(index)
        }
        var rest = left.sorted().makeIterator()
        return runOfRepetition.map { $0 ?? rest.next() ?? 0 }
    }

    /// The index of the repetition each run is, `nil` where that is not certain.
    ///
    /// `AttemptOrder` finds each way in which the runs can have been sorted into
    /// the repetitions. A run is certain if it is the same repetition in all of
    /// them.
    ///
    /// - Parameters:
    ///   - repetitions: All of one node, in the order of the document.
    ///   - mayFitRoughly: Whether to look for a way in which repetitions have
    ///     messages without a row, such as a crash, if there is no other.
    /// - Returns: `nil` if the two agree by position, or no way is found.
    func certainRepetitions(
        of runs: [TestActivities.TestRun], among repetitions: [TestNode],
        mayFitRoughly: Bool = true
    ) -> [Int?]? {
        let numbers = repetitions.map(Self.repetitionNumber)
        guard
            repetitions.count == runs.count,
            numbers != repetitions.indices.map({ $0 + 1 }), !numbers.allSatisfy({ $0 == 0 }),
            let order = AttemptOrder(repetitions)
        else {
            return nil
        }
        let attached = runs.map { attachedRepetitionNumber(in: $0.activities ?? []) }
        let fits = fitting(of: runs, to: repetitions)
        return (mayFitRoughly ? [false, true] : [false]).lazy.compactMap { roughly in
            order.certainRepetitions { run, repetition in
                (attached[run] == nil || attached[run] == numbers[repetition])
                    && fits(run, repetition, roughly)
            }
        }.first
    }

    /// The number of the repetition that made the attachments of a run, as the
    /// manifest of the export has it. `nil` if there are none, or it is not said.
    private func attachedRepetitionNumber(in activities: [ActivityNode]) -> Int? {
        func numbers(_ activity: ActivityNode) -> [Int] {
            (activity.attachments ?? []).compactMap { attachment in
                attachment.uuid.flatMap { payloadStore?.repetitionNumber(uuid: $0) }
            } + (activity.childActivities ?? []).flatMap(numbers)
        }
        let all = Set(activities.flatMap(numbers))
        return all.count == 1 ? all.first : nil
    }
}

// MARK: - AttemptOrder

/// The ways in which the runs of a merged bundle can have been sorted into the
/// repetitions of a test, or of the arguments with one description.
///
/// - A run that was not repeated has the number 0, and its name is its position
///   among the runs: `Repetition 4` is the fourth of them.
/// - The runs of one argument in one test run are in the order of their numbers.
///   Others can stand between them.
/// - Runs with the same name stay in their order, whatever their argument.
///
/// So the repetitions with one name are a row that fills from its start. The
/// first of each number of an argument make up a lane, the second of each
/// another, and so on, separately for retries. Those fill from their start too.
private struct AttemptOrder {
    /// `nil` if the names or numbers are not of that kind.
    init?(_ repetitions: [TestNode]) {
        var byName: [Name: [Int]] = [:]
        var byArgument: [Argument: [Int: [Int]]] = [:]
        for (index, repetition) in repetitions.enumerated() {
            guard let number = ModernResultReader.repetitionNumber(of: repetition) else {
                return nil
            }
            guard number == 0 else {
                let isRetry = ModernResultReader.isFromRetryRun(repetition)
                let argument = Argument(
                    url: repetition.nodeIdentifierURL.map(TestArgumentURL.init), isRetry: isRetry
                )
                byName[Name(number: number, isRetry: isRetry), default: []].append(index)
                byArgument[argument, default: [:]][number, default: []].append(index)
                continue
            }
            let words = (repetition.name ?? "").split(separator: " ")
            guard
                words.count == 2, let position = Int(words[1]),
                repetitions.indices.contains(position - 1),
                fixed.updateValue(index, forKey: position - 1) == nil
            else {
                return nil
            }
        }
        var lanes: [[Int]] = []
        for byNumber in byArgument.values {
            guard let own = Self.lanes(of: byNumber) else {
                return nil
            }
            lanes += own
        }
        // Each repetition is in one row and in one lane. To know how many of each
        // row are taken is to know it of each lane, so the fewer ones will do.
        let rows = Array(byName.values)
        let others: [[Int]]
        (chains, others) = lanes.count <= rows.count ? (lanes, rows) : (rows, lanes)
        count = repetitions.count
        var places = [Place?](repeating: nil, count: count)
        for (chain, members) in chains.enumerated() {
            for (depth, repetition) in members.enumerated() {
                places[repetition] = Place(chain: chain, depth: depth)
            }
        }
        for members in others {
            for (repetition, next) in zip(members, members.dropFirst()) {
                placeBefore[next] = places[repetition]
            }
        }
    }

    /// The repetition of each run that is the same in every way that fits, and
    /// `nil` for the other runs.
    ///
    /// - Returns: `nil` if no way fits, or there are too many to look at.
    func certainRepetitions(fits: (_ run: Int, _ repetition: Int) -> Bool) -> [Int?]? {
        // How many of each chain can be taken before each run.
        var reachable: [Set<[Int]>] = [[chains.map { _ in 0 }]]
        var steps: [[Step]] = []
        var stepCount = 0
        for run in 0 ..< count {
            var known: [Int: Bool] = [:]
            let next = reachable[run].flatMap { taken in
                self.steps(from: taken, at: run).filter { step in
                    let isFitting = known[step.repetition] ?? fits(run, step.repetition)
                    known[step.repetition] = isFitting
                    return isFitting
                }
            }
            stepCount += next.count
            guard !next.isEmpty, stepCount <= Self.maximumStepCount else {
                return nil
            }
            steps.append(next)
            reachable.append(Set(next.map(\.end)))
        }
        // Only the steps on a way to the end count.
        var ends = reachable[count]
        var certain = [Int?](repeating: nil, count: count)
        for run in (0 ..< count).reversed() {
            let used = steps[run].filter { ends.contains($0.end) }
            let repetitions = Set(used.map(\.repetition))
            certain[run] = repetitions.count == 1 ? repetitions.first : nil
            ends = Set(used.map(\.start))
        }
        return certain
    }

    // MARK: Private

    private struct Name: Hashable {
        let number: Int
        let isRetry: Bool
    }

    /// The URL tells arguments with the same description apart.
    private struct Argument: Hashable {
        let url: TestArgumentURL?
        let isRetry: Bool
    }

    private struct Place {
        let chain: Int
        let depth: Int
    }

    /// One run taken for one repetition.
    private struct Step {
        let start: [Int]
        let end: [Int]
        let repetition: Int
    }

    /// Two test runs of 100 attempts each that all fit each other need this
    /// many, and the number grows with the square of the attempts.
    private static let maximumStepCount = 20000

    private let count: Int
    /// The repetition of a run, by the position of the run.
    private var fixed: [Int: Int] = [:]
    /// The rows or the lanes, whichever are fewer.
    private let chains: [[Int]]
    /// The place of the repetition before one, in its row if the chains are the
    /// lanes, else in its lane.
    private var placeBefore: [Int: Place] = [:]

    /// The first of each number, the second of each, and so on. `nil` if a number
    /// is missing.
    private static func lanes(of byNumber: [Int: [Int]]) -> [[Int]]? {
        let sorted = byNumber.sorted { $0.key < $1.key }
        let sizes = sorted.map(\.value.count)
        guard
            sorted.map(\.key) == Array(1 ... sorted.count),
            zip(sizes, sizes.dropFirst()).allSatisfy({ $0 >= $1 })
        else {
            return nil
        }
        return (0 ..< sizes[0]).map { lane in
            sorted.map(\.value).filter { $0.count > lane }.map { $0[lane] }
        }
    }

    private func steps(from taken: [Int], at run: Int) -> [Step] {
        if let repetition = fixed[run] {
            return [Step(start: taken, end: taken, repetition: repetition)]
        }
        return chains.indices.compactMap { chain in
            guard taken[chain] < chains[chain].count else {
                return nil
            }
            let repetition = chains[chain][taken[chain]]
            if let before = placeBefore[repetition], taken[before.chain] <= before.depth {
                return nil
            }
            var end = taken
            end[chain] += 1
            return Step(start: taken, end: end, repetition: repetition)
        }
    }
}
