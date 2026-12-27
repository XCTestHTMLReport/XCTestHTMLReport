//
//  ModernResultReader+ArgumentNames.swift
//  XCTestHTMLReportCore
//
//  Which runs of the activities document are of which `Arguments` node, by the
//  descriptions of the values (#660, #670).
//

import Foundation

/// What a run and an `Arguments` node have in common if they are of the same
/// argument. Several nodes, and arguments, can share one.
struct ArgumentKey: Hashable {
    let name: String
    /// Whether white space is collapsed in the name.
    let isCollapsed: Bool
    /// Which of the nodes with this name it is, if that is known.
    var position = 0

    var withoutPosition: ArgumentKey {
        ArgumentKey(name: name, isCollapsed: isCollapsed)
    }
}

extension ModernResultReader {
    /// The key of each run and of each node, `nil` for a run without arguments.
    ///
    /// The name of a node has the first 256 characters of the description, with a
    /// space for each line feed and all other white space as it is. A name is
    /// taken as it is if both documents have as many runs with it. In what is
    /// left, white space is collapsed and nothing is cut: a run can be missing, or
    /// the tool can write the names in another way.
    ///
    /// So `"a b"` and `"a\nb"` have two nodes with the same name, as have two long
    /// descriptions that begin alike. Those are in the order in which the
    /// arguments first ran.
    static func argumentKeys(
        of runs: [TestActivities.TestRun], and nodes: [TestNode]
    ) -> (runs: [ArgumentKey?], nodes: [ArgumentKey]) {
        let descriptions = runs.map { run in
            run.arguments.map { $0.compactMap(\.value).joined(separator: ", ") }
        }
        let nodesByName = Dictionary(grouping: nodes.indices) { nodes[$0].name ?? "" }
        let written = descriptions.map { description in
            description.map { name(of: $0) { nodesByName[$0] != nil } }
        }
        let runsByName = Dictionary(grouping: runs.indices) { written[$0] }

        func collapsed(_ name: String) -> ArgumentKey {
            ArgumentKey(name: collapsingWhitespace(name), isCollapsed: true)
        }
        var runKeys = descriptions.map { $0.map(collapsed) }
        var nodeKeys = nodes.map { collapsed($0.name ?? "") }
        for (name, ownNodes) in nodesByName {
            let ownRuns = runsByName[name] ?? []
            let runCounts = ownNodes.map { runCount(of: nodes[$0]) }
            guard ownRuns.count == runCounts.reduce(0, +) else {
                continue
            }
            var positions: [String: Int] = [:]
            var descriptionCounts: [Int] = []
            for description in ownRuns.compactMap({ descriptions[$0] }) {
                if let position = positions[description] {
                    descriptionCounts[position] += 1
                } else {
                    positions[description] = descriptionCounts.count
                    descriptionCounts.append(1)
                }
            }
            let isOrdered = descriptionCounts == runCounts
            let key = ArgumentKey(name: name, isCollapsed: false)
            for (position, index) in ownNodes.enumerated() {
                nodeKeys[index] = key
                nodeKeys[index].position = isOrdered ? position : 0
            }
            for index in ownRuns {
                runKeys[index] = key
                runKeys[index]?.position = isOrdered
                    ? descriptions[index].flatMap { positions[$0] } ?? 0 : 0
            }
        }
        return (runKeys, nodeKeys)
    }

    /// The name a node has for a description. It is only cut if a node has the
    /// name then and none has the whole one: another version of the tool may not
    /// cut the names.
    ///
    /// The tool cuts first, so `\r\n` is one of the 256 characters.
    private static func name(of description: String, isName: (String) -> Bool) -> String {
        let whole = replacingLineFeeds(description)
        guard !isName(whole) else {
            return whole
        }
        let cut = replacingLineFeeds(String(description.prefix(256)))
        return isName(cut) ? cut : whole
    }

    /// How many runs a node without configurations tells of.
    private static func runCount(of node: TestNode) -> Int {
        max(1, (node.children ?? []).filter { $0.nodeType == "Repetition" }.count)
    }

    /// By scalars, because Swift takes `\r\n` for one character. Its `\r` stays.
    private static func replacingLineFeeds(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.map { $0 == "\n" ? " " : $0 })
        return String(scalars)
    }

    private static func collapsingWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
