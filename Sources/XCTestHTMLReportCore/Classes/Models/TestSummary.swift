//
//  TestSummary.swift
//  XCTestHTMLReport
//
//  Created by Titouan van Belle on 21.07.17.
//  Copyright © 2017 Tito. All rights reserved.
//

import Foundation

struct TestSummary: HTML {
    let uuid: String
    let testName: String
    /// Whether this is the only target its run shows. See `targetHeading`.
    let isOnlyTarget: Bool
    /// The target's suites, and its tests that belong to none.
    let tests: [Test]
    /// A failure anywhere fails the target. Otherwise it has a status only when
    /// everything in it agrees, so the order of its tests never matters.
    var status: Status {
        let statuses = Set(tests.map(\.status))
        if statuses.isEmpty {
            return .success
        }
        if statuses.contains(.failure) {
            return .failure
        }
        // TODO: Include mixed status
        return statuses.count == 1 ? statuses.first ?? .unknown : .unknown
    }

    var allTests: [Test] {
        tests.flatMap { test -> [Test] in
            guard let group = test as? TestGroup, !group.subTests.isEmpty else {
                return [test]
            }
            return group.descendantSubTests
        }
    }

    init(
        testable: ParsedTestable,
        isOnlyTarget: Bool,
        identifierPath: IdentifierPath,
        file: PayloadProviding,
        renderingMode: Summary.RenderingMode,
        downsizeImagesEnabled: Bool,
        downsizeScaleFactor: CGFloat
    ) {
        let targetName = testable.targetName
        let path = identifierPath.appending(targetName)
        uuid = path.identifier
        testName = targetName
        self.isOnlyTarget = isOnlyTarget
        // TODO: Reduce this with iterations & accum with hashmap
        tests = TestGroup.tests(
            from: testable.nodes,
            identifierPath: path,
            file: file,
            renderingMode: renderingMode,
            downsizeImagesEnabled: downsizeImagesEnabled,
            downsizeScaleFactor: downsizeScaleFactor
        )
    }

    // PRAGMA MARK: - HTML

    var htmlTemplate = HTMLTemplates.testSummary

    var htmlPlaceholderValues: [String: String] {
        let rows = tests.flatMap { ($0 as? TestGroup)?.rows ?? [$0] }
        return [
            "UUID": uuid,
            "TESTS": rows.reduce(targetHeading(above: rows)) { $0 + $1.html },
        ]
    }

    /// The target's name above its suites, because the `<target>.xctest` level
    /// that used to state it is no longer drawn (#267). Left out when the run's
    /// only target holds one row that already reads the same, as it does in a
    /// template project. Next to another target the label stays: without it
    /// the row would read as one more suite of the target above.
    private func targetHeading(above rows: [Test]) -> String {
        guard !testName.isEmpty, !rows.isEmpty else {
            return ""
        }
        if isOnlyTarget, rows.map(\.title) == [testName] {
            return ""
        }
        return HTMLTemplates.targetHeading
            .replacingOccurrences(of: "[[TARGET_NAME]]", with: testName.stringByEscapingXMLChars)
    }
}

extension TestSummary: ContainingAttachment {
    var allAttachments: [Attachment] {
        tests.map(\.allAttachments).reduce([], +)
    }
}
