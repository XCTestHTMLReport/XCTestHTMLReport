//
//  FormatAgreementTests.swift
//
//  The JSON and JUnit reports have the same real failures, statuses and totals as the
//  HTML report (#712). See `FormatAgreement`.
//

import XCTest
@testable import XCTestHTMLReportCore

final class FormatAgreementTests: XCTestCase {
    // MARK: Internal

    /// Every set of documents of Xcode 26.6 there is, so a new one is compared too.
    func testTheFormatsAgreeOnTheDocumentsOfXcode26() throws {
        let names = try OlderXcodeTests.documentNames()
        XCTAssertFalse(names.isEmpty)
        for name in names {
            let summary = try summary(OlderXcodeTests.parsedRuns(of: name))
            let agreement = try FormatAgreement(of: summary, except: Self.exceptions[name] ?? [])
            XCTAssertEqual(agreement.differences, [], name)
        }
        XCTAssertEqual(Set(Self.exceptions.keys).subtracting(names), [])
    }

    // MARK: What it finds

    func testAFailureWithoutARowIsFound() throws {
        let both = [failure("F.swift:1: one"), failure("F.swift:2: two")]
        XCTAssertEqual(try differences(both, drawn: both), [])
        XCTAssertEqual(try differences(both, drawn: [both[0]]), [
            "Synthetic/t(): in JSON, but not in HTML: F.swift:2: two",
            "Synthetic/t(): in JUnit, but not in HTML: F.swift:2: two",
        ])
        // Also if another failure has the same message.
        XCTAssertEqual(try differences([both[0], both[0]], drawn: [both[0]]), [
            "Synthetic/t(): in JSON, but not in HTML: F.swift:1: one",
            "Synthetic/t(): in JUnit, but not in HTML: F.swift:1: one",
        ])
    }

    func testAFailureThatIsOnlyDrawnIsFound() throws {
        XCTAssertEqual(try differences([], drawn: [failure("F.swift:1: one")]), [
            "Synthetic/t(): not in JSON, but in HTML: F.swift:1: one",
            "Synthetic/t(): not in JUnit, but in HTML: F.swift:1: one",
            "Synthetic/t(): in JUnit, but not in HTML: Test status: failure",
        ])
    }

    /// A step is no failure, and one can be drawn in another place.
    func testTheStepOfAFailureDoesNotMatter() throws {
        let one = failure("F.swift:1: <one> & \"two\"\nthree")
        let step = SyntheticResult.activity(title: "step", subActivities: [one])
        let flat = [SyntheticResult.activity(title: "step"), one]
        XCTAssertEqual(try differences(flat, drawn: [step]), [])
    }

    func testAnExceptionIsForOneMessageAndHasToBeNeeded() throws {
        let one = failure("F.swift:1: one")
        let exception = FormatAgreement.Exception(
            test: "Synthetic/t()", message: one.title, reason: "For this test"
        )
        XCTAssertEqual(try differences([one], drawn: [], except: [exception]), [])
        XCTAssertEqual(
            try differences([one, failure("two")], drawn: [], except: [exception]),
            [
                "Synthetic/t(): in JSON, but not in HTML: two",
                "Synthetic/t(): in JUnit, but not in HTML: two",
            ]
        )
        XCTAssertEqual(
            try differences([one], drawn: [one], except: [exception]),
            [
                "Synthetic/t(): no exception in JSON any more: F.swift:1: one",
                "Synthetic/t(): no exception in JUnit any more: F.swift:1: one",
            ]
        )
        // Once in each format.
        XCTAssertEqual(try differences([one, one], drawn: [], except: [exception]), [
            "Synthetic/t(): in JSON, but not in HTML: F.swift:1: one",
            "Synthetic/t(): in JUnit, but not in HTML: F.swift:1: one",
        ])
    }

    // MARK: Private

    /// Where the formats differ on purpose, by the name of the documents.
    private static let exceptions: [String: [FormatAgreement.Exception]] = [
        "mergedRuns": [.init(
            test: "P/u7()", message: "clash",
            reason: "The reason of a known issue beside a real failure. 26.6 lists it as one "
                + "more failure, so JSON and JUnit keep it (#598), and HTML goes by its row."
        )],
    ]

    private func failure(_ title: String) -> ParsedActivity {
        ParsedActivity(
            title: title,
            isFailure: true,
            start: nil,
            attachments: [],
            subActivities: []
        )
    }

    private func differences(
        _ activities: [ParsedActivity], drawn steps: [ParsedActivity],
        except exceptions: [FormatAgreement.Exception] = []
    ) throws -> [String] {
        let iteration = ParsedIteration(
            iterationNumber: nil, status: .failed, duration: 1, activities: activities, steps: steps
        )
        let testCase = SyntheticResult.testCase(name: "t()", iterations: [iteration])
        let run = ParsedRun(
            destination: SyntheticResult.parsedRun.destination, logReference: nil,
            testables: [ParsedTestable(targetName: "T", groups: [ParsedGroup(
                name: "S", identifier: "S", duration: 0, children: [.testCase(testCase)]
            )])]
        )
        return try FormatAgreement(of: summary([run]), except: exceptions).differences
    }

    private func summary(_ runs: [ParsedRun]) -> Summary {
        Summary(
            parsedRuns: runs, payloads: SyntheticResult.payloads, renderingMode: .linking,
            downsizeImagesEnabled: false, downsizeScaleFactor: 0.5, bundleNames: ["Synthetic"]
        )
    }
}

/// In an extension to share the cached summaries.
extension DifferentialTests {
    func testTheFormatsAgreeOnRealBundles() throws {
        var backends = [ResultBackend.modern]
        if case .use(.legacy) = ResultBackend.legacy.resolve() {
            backends.append(.legacy)
        }
        for backend in backends {
            for fixture in ["TestResults", "RetryResults"] {
                let agreement = try FormatAgreement(of: summary(fixture, backend))
                XCTAssertEqual(agreement.differences, [], "\(fixture), \(backend.rawValue)")
            }
        }
    }
}
