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
    let tests: [TestGroup]
    var status: Status {
        let currentTests = tests
        var status: Status = .unknown

        if currentTests.count == 0 {
            return .success
        }

        // TODO: Include mixed status
        status = currentTests.reduce(.unknown) { (accumulator: Status, test: TestGroup) -> Status in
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
            let subTests = test.descendantSubTests
            if subTests.isEmpty {
                return [test]
            }
            return subTests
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
        tests = testable.groups.enumerated().map { index, group in
            TestGroup(
                group: group,
                identifierPath: path.appending("group\(index)"),
                file: file,
                renderingMode: renderingMode,
                downsizeImagesEnabled: downsizeImagesEnabled,
                downsizeScaleFactor: downsizeScaleFactor
            )
        }
    }

    // PRAGMA MARK: - HTML

    var htmlTemplate = HTMLTemplates.testSummary

    var htmlPlaceholderValues: [String: String] {
        let rows = tests.flatMap(\.rows)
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
