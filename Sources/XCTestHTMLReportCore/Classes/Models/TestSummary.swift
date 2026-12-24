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
    var status: Status {
        let currentTests = tests
        var status: Status = .unknown

        if currentTests.count == 0 {
            return .success
        }

        // First, because the fold below forgets a failure that a skipped or
        // expected failure follows.
        if currentTests.contains(where: { $0.status == .failure }) {
            return .failure
        }

        // TODO: Include mixed status
        status = currentTests.reduce(.unknown) { (accumulator: Status, test: Test) -> Status in
            if accumulator == .unknown {
                return test.status
            }

            if test.status == .failure {
                return .failure
            }

            if test.status == .success {
                return accumulator == .failure ? .failure : .success
            }

            return .unknown
        }

        return status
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
