//
//  SyntheticResult+Coverage.swift
//
//  Code coverage (#313), which `xccov` prints and no `ParsedRun` holds.
//

@testable import XCTestHTMLReportCore

extension SyntheticResult {
    static let hostileTargetName = "<img src=x onerror=alert(1)> & \"Co\" [[TITLE]]"
    static let longTargetName = String(repeating: "AVeryLongTargetName", count: 8)

    /// Not in the order in which the report shows them.
    static let coverage = BundleCoverage(title: "", targets: [
        target("AppTests.xctest", 90, of: 100, isTest: true),
        target("Shop.app", 1234, of: 1953),
        target(hostileTargetName, 1, of: 3),
        target("Package", 0, of: 0),
        target(longTargetName, 12345, of: 12346),
    ])

    /// Two bundles with 50 targets together.
    static let coverageOfManyTargets = ["iPhone", "iPad"].map { title in
        BundleCoverage(title: title, targets: (1 ... 25).map {
            target("Feature\($0).framework", $0 * 4, of: 100)
        })
    }

    static var passingRun: ParsedRun {
        ParsedRun(
            destination: parsedRun.destination,
            logReference: logReference,
            testables: [ParsedTestable(targetName: "SyntheticTests", groups: [ParsedGroup(
                name: "SyntheticSuite",
                identifier: "SyntheticSuite",
                duration: 1,
                children: [.testCase(testCase(
                    name: "testPasses()",
                    iterations: [iteration(number: nil, status: .passed, activities: [])]
                ))]
            )])]
        )
    }

    static func target(
        _ name: String, _ covered: Int, of executable: Int, isTest: Bool = false
    ) -> TargetCoverage {
        TargetCoverage(
            name: name, coveredLines: covered, executableLines: executable, isTestTarget: isTest
        )
    }
}
