//
//  ModernResultReader+AttemptOrder.swift
//  XCTestHTMLReportCore
//
//  Which run of the activities document each attempt of a test is, in a merged
//  bundle (#630, #649, #650).
//

import Foundation

extension ModernResultReader {
    /// For each repetition of a test without arguments, the index of its run.
    ///
    /// The tests document takes the runs as the activities document lists them
    /// and sorts them by name. So the two agree if the test was repeated in one
    /// test run only. In a merged bundle a run moves only if it is certain which
    /// repetition it is. The others stay at their position, or take what is
    /// left, in order. Those that cannot be what they so got are exchanged.
    func runIndices(
        of repetitions: [TestNode], in runs: [TestActivities.TestRun]
    ) -> [Int] {
        let positions = Array(repetitions.indices)
        guard let orders = attemptOrders(of: runs, among: repetitions) else {
            return positions
        }
        let certain = orders.certain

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
        var repetitionOfRun: [Int?] = positions
        for (repetition, run) in runOfRepetition.enumerated() {
            repetitionOfRun[run ?? rest.next() ?? 0] = repetition
        }
        let corrected = orders.correcting(repetitionOfRun)
        return positions.sorted { corrected[$0] ?? 0 < corrected[$1] ?? 0 }
    }

    /// Which repetition each run can be.
    ///
    /// `AttemptOrder` finds each way in which the runs can have been sorted into
    /// the repetitions.
    ///
    /// - Parameters:
    ///   - repetitions: All of one node, in the order of the document.
    ///   - mayFitRoughly: Whether to look for a way in which repetitions have
    ///     messages without a row, such as a crash, if there is no other.
    /// - Returns: `nil` if the two agree by position, or no way is found.
    func attemptOrders(
        of runs: [TestActivities.TestRun], among repetitions: [TestNode],
        mayFitRoughly: Bool = true
    ) -> AttemptOrders? {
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
            order.orders { run, repetition in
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

// MARK: - AttemptOrders

/// Which repetitions each run of a merged bundle can be, over all the ways in
/// which the runs can have been sorted into them.
struct AttemptOrders {
    /// By the index of the run.
    let possible: [Set<Int>]

    /// The repetition of each run that is the same in every way, and `nil` for
    /// the other runs.
    var certain: [Int?] {
        possible.map { $0.count == 1 ? $0.first : nil }
    }

    /// `repetitions`, one for each run, where runs that cannot be theirs have
    /// exchanged them (#650).
    ///
    /// A run that can be its repetition keeps it, even if no way has all of those
    /// at once. Each of the others is wrong for certain, so this leaves no more
    /// runs in the wrong place than there were. If they cannot all get one that
    /// they can be, or one has none, nothing is exchanged.
    func correcting(_ repetitions: [Int?]) -> [Int?] {
        guard !repetitions.contains(nil) else {
            return repetitions
        }
        let wrong = repetitions.indices.filter { run in
            repetitions[run].map(possible[run].contains) == false
        }
        let free = Set(wrong.compactMap { repetitions[$0] })
        var corrected = repetitions
        wrong.forEach { corrected[$0] = nil }
        var runOfRepetition: [Int: Int] = [:]
        // If what a run can be is taken, the run that has it may take another.
        // Not recursive, as a test can have thousands of attempts.
        for start in wrong {
            var reachedFrom: [Int: Int] = [:]
            var queue = [start]
            var next = 0
            var end: Int?
            while end == nil, next < queue.count {
                let run = queue[next]
                next += 1
                for repetition in possible[run].intersection(free).sorted()
                    where end == nil && reachedFrom[repetition] == nil
                {
                    reachedFrom[repetition] = run
                    if let other = runOfRepetition[repetition] {
                        queue.append(other)
                    } else {
                        end = repetition
                    }
                }
            }
            guard end != nil else {
                return repetitions
            }
            // Each run on the way takes the repetition it reached.
            while let repetition = end, let run = reachedFrom[repetition] {
                end = corrected[run]
                corrected[run] = repetition
                runOfRepetition[repetition] = run
            }
        }
        return corrected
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

    /// What the runs can be in the ways that fit.
    ///
    /// If there are too many to look at, only the names of the runs that were not
    /// repeated tell something: they are their positions (#651).
    ///
    /// - Returns: `nil` if no way fits.
    func orders(fits: (_ run: Int, _ repetition: Int) -> Bool) -> AttemptOrders? {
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
            guard !next.isEmpty else {
                return nil
            }
            guard stepCount <= Self.maximumStepCount else {
                return fixed.allSatisfy(fits) ? withoutSearch : nil
            }
            steps.append(next)
            reachable.append(Set(next.map(\.end)))
        }
        // Only the steps on a way to the end count.
        var ends = reachable[count]
        var possible = [Set<Int>](repeating: [], count: count)
        for run in (0 ..< count).reversed() {
            let used = steps[run].filter { ends.contains($0.end) }
            possible[run] = Set(used.map(\.repetition))
            ends = Set(used.map(\.start))
        }
        return AttemptOrders(possible: possible)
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

    private var withoutSearch: AttemptOrders {
        let others = Set(0 ..< count).subtracting(fixed.values)
        return AttemptOrders(possible: (0 ..< count).map { run in
            fixed[run].map { [$0] } ?? others
        })
    }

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
