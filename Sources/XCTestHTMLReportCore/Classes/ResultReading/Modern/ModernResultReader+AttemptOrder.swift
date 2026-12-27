//
//  ModernResultReader+AttemptOrder.swift
//  XCTestHTMLReportCore
//
//  Which run of the activities document each attempt of a test without
//  arguments is, in a merged bundle (#630).
//

import Foundation

extension ModernResultReader {
    /// For each repetition, the index of its run.
    ///
    /// The tests document takes the runs as the activities document lists them
    /// and sorts them by name. So the two agree if the test was repeated in one
    /// test run only. For a merged bundle, `AttemptOrder` finds each way in
    /// which the runs can have been sorted into the repetitions. A run moves
    /// only if it is the same repetition in all of them. The others stay at
    /// their position, or take what is left, in order.
    func runIndices(
        of repetitions: [TestNode], in runs: [TestActivities.TestRun]
    ) -> [Int] {
        let positions = Array(repetitions.indices)
        let numbers = repetitions.map(Self.repetitionNumber)
        guard
            repetitions.count == runs.count,
            numbers != positions.map({ $0 + 1 }), !numbers.allSatisfy({ $0 == 0 }),
            let order = AttemptOrder(repetitions)
        else {
            return positions
        }
        let attached = runs.map { attachedRepetitionNumber(in: $0.activities ?? []) }
        let fits = fitting(of: runs, to: repetitions)
        // A crash can be a message without a row, which only fits roughly.
        let certain = [false, true].lazy.compactMap { roughly in
            order.certainRepetitions { run, repetition in
                (attached[run] == nil || attached[run] == numbers[repetition])
                    && fits(run, repetition, roughly)
            }
        }.first
        guard let certain else {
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
/// repetitions of a test.
///
/// - A run that was not repeated has the number 0, and its name is its position
///   among the runs: `Repetition 4` is the fourth of them.
/// - The runs of one test run are in the order of their numbers. Other test
///   runs can stand between them.
/// - Runs with the same name stay in their order.
///
/// So the first of each number make up a lane, the second of each another, and
/// so on, separately for retries. The runs fill each lane from its start, and
/// no lane gets ahead of the one before it.
private struct AttemptOrder {
    /// `nil` if the names or numbers are not of that kind.
    init?(_ repetitions: [TestNode]) {
        var levels: [Bool: [Int: [Int]]] = [:]
        for (index, repetition) in repetitions.enumerated() {
            guard let number = ModernResultReader.repetitionNumber(of: repetition) else {
                return nil
            }
            guard number == 0 else {
                let isRetry = ModernResultReader.isFromRetryRun(repetition)
                levels[isRetry, default: [:]][number, default: []].append(index)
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
        for byNumber in levels.values {
            let sorted = byNumber.sorted { $0.key < $1.key }
            let sizes = sorted.map(\.value.count)
            guard
                sorted.map(\.key) == Array(1 ... sorted.count),
                zip(sizes, sizes.dropFirst()).allSatisfy({ $0 >= $1 })
            else {
                return nil
            }
            for lane in 0 ..< sizes[0] {
                lanes.append(sorted.map(\.value).filter { $0.count > lane }.map { $0[lane] })
                isFirstLane.append(lane == 0)
            }
        }
        count = repetitions.count
    }

    /// The repetition of each run that is the same in every way that fits, and
    /// `nil` for the other runs.
    ///
    /// - Returns: `nil` if no way fits, or there are too many to look at.
    func certainRepetitions(fits: (_ run: Int, _ repetition: Int) -> Bool) -> [Int?]? {
        // How many of each lane can be taken before each run.
        var reachable: [Set<[Int]>] = [[lanes.map { _ in 0 }]]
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
    private var lanes: [[Int]] = []
    private var isFirstLane: [Bool] = []

    private func steps(from taken: [Int], at run: Int) -> [Step] {
        if let repetition = fixed[run] {
            return [Step(start: taken, end: taken, repetition: repetition)]
        }
        return lanes.indices.compactMap { lane in
            guard
                taken[lane] < lanes[lane].count,
                isFirstLane[lane] || taken[lane] < taken[lane - 1]
            else {
                return nil
            }
            var end = taken
            end[lane] += 1
            return Step(start: taken, end: end, repetition: lanes[lane][taken[lane]])
        }
    }
}
