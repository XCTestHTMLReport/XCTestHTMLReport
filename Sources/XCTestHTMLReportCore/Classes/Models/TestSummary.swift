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
        [
            "UUID": uuid,
            "TESTS": tests.reduce("") { $0 + $1.html },
        ]
    }
}

extension TestSummary: ContainingAttachment {
    var allAttachments: [Attachment] {
        tests.map(\.allAttachments).reduce([], +)
    }
}
