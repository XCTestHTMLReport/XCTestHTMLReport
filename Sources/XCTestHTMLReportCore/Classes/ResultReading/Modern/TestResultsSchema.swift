//
//  TestResultsSchema.swift
//  XCTestHTMLReportCore
//
//  Codable mirrors of `xcresulttool get test-results ...` and
//  `xcresulttool export attachments`. Field names match the JSON exactly, so
//  no CodingKeys are needed.
//
//  Almost everything is optional: xcresulttool omits empty collections and
//  inapplicable fields rather than emitting nulls, and a missing key must
//  degrade rather than fail the whole read.
//

import Foundation

// MARK: - TestResultsDevice

struct TestResultsDevice: Decodable {
    let deviceId: String?
    let deviceName: String?
    let modelName: String?
    let osVersion: String?
    let platform: String?
    let architecture: String?
    let osBuildNumber: String?
}

// MARK: - TestResultsSummary

struct TestResultsSummary: Decodable {
    struct DeviceAndConfiguration: Decodable {
        let device: TestResultsDevice?
    }

    let title: String?
    let environmentDescription: String?
    let totalTestCount: Int?
    let devicesAndConfigurations: [DeviceAndConfiguration]?
}

// MARK: - TestResultsTests

struct TestResultsTests: Decodable {
    let devices: [TestResultsDevice]?
    /// Optional with an empty default: xcresulttool omits collection keys
    /// rather than emitting empty arrays, and a bundle with no tests must
    /// decode to an empty result rather than throwing keyNotFound.
    let testNodes: [TestNode]?
}

// MARK: - TestNode

/// One node of the test tree. `nodeType` is the discriminator; the published
/// `TestNodeType` enum (`xcresulttool get test-results tests --schema`,
/// schema 0.1.0) lists `Test Plan`, `Unit test bundle`, `UI test bundle`,
/// `Test Suite`, `Test Case`, `Device`, `Test Plan Configuration`,
/// `Arguments`, `Repetition`, `Test Case Run`, `Failure Message`,
/// `Source Code Reference`, `Attachment`, `Expression`, `Test Value`, and
/// `Runtime Warning`. `Arguments`, `Expression` and `Test Value` come from
/// the schema alone — no fixture produces them yet — so nothing here may
/// require their presence.
struct TestNode: Decodable {
    /// Where a `Failure Message` fired, from Xcode 27.1 on. Through Xcode 26
    /// the same two facts were the prefix of `name`
    /// (`"FirstSuite.swift:86: XCTAssertTrue failed - Test failed"`); 27.1
    /// moved them here and left `name` as the bare message — under the pinned
    /// `--schema-version 0.1.0` as well, so the pin does not shield a reader
    /// from it. Present on assertion failures only: skip reasons and expected
    /// failures carried no prefix before and carry no location now.
    struct SourceLocation: Decodable, Equatable {
        /// Absolute, as recorded on the machine that ran the tests.
        let filePath: String?
        let lineNumber: Int?
    }

    let name: String?
    let nodeType: String?
    let nodeIdentifier: String?
    let nodeIdentifierURL: String?
    var result: String?
    var durationInSeconds: Double?
    let details: String?
    let sourceLocation: SourceLocation?
    /// Not in the document: whether `isKnownIssue` is known for this message.
    var isKindCertain = false
    var children: [TestNode]?
    /// Not in the document: set by `markingKnownIssues(in:)`.
    var isKnownIssue = false
    /// Not in the document: set by `markingKnownIssues(in:)` on the reason of a skip.
    var isSkipReason = false
    /// Not in the document: set on tests by
    /// `ModernResultReader.restricting(_:to:of:)`.
    var deviceScope: DeviceScope?

    private enum CodingKeys: CodingKey {
        case name, nodeType, nodeIdentifier, nodeIdentifierURL, result, durationInSeconds, details,
             sourceLocation, children
    }
}

// MARK: - TestActivities

struct TestActivities: Decodable {
    struct TestRun: Decodable {
        let device: TestResultsDevice?
        let testPlanConfiguration: TestPlanConfiguration?
        /// Absent for a test that takes no arguments.
        let arguments: [ActivityArgument]?
        var activities: [ActivityNode]?
    }

    let testIdentifier: String?
    let testIdentifierURL: String?
    let testName: String?
    /// Optional for the same reason as `TestResultsTests.testNodes`: an
    /// omitted key must decode, not throw.
    var testRuns: [TestRun]?
}

// MARK: - TestPlanConfiguration

struct TestPlanConfiguration: Decodable {
    /// The `nodeIdentifier` of its `Test Plan Configuration` nodes.
    let configurationId: String?
    let configurationName: String?
}

// MARK: - ActivityArgument

struct ActivityArgument: Decodable {
    let value: String?
}

// MARK: - ActivityNode

struct ActivityNode: Decodable {
    let title: String?
    let startTime: Double?
    let isAssociatedWithFailure: Bool?
    /// Stated on steps, never on the row of a failure, by Xcode 27.1. Not in
    /// the older documents this reader was written against, so its absence
    /// means nothing on its own.
    let activityType: String?
    var attachments: [ActivityAttachment]?
    var childActivities: [ActivityNode]?
    /// Not in the document: set by
    /// `ModernResultReader.addingIssueDescriptions(to:)`.
    var issueDescription: String?

    private enum CodingKeys: CodingKey {
        case title, startTime, isAssociatedWithFailure, activityType, attachments, childActivities
    }
}

// MARK: - ActivityAttachment

struct ActivityAttachment: Decodable {
    let name: String?
    let payloadId: String?
    let uuid: String?
    let timestamp: Double?
    let lifetime: String?
}

// MARK: - AttachmentManifestEntry

/// `manifest.json` written by `xcresulttool export attachments`.
struct AttachmentManifestEntry: Decodable {
    struct ManifestAttachment: Decodable {
        let exportedFileName: String?
        let suggestedHumanReadableName: String?
        let isAssociatedWithFailure: Bool?
        let timestamp: Double?
        /// From 1. Absent if the test was not repeated in its test run.
        let repetitionNumber: Int?
        let deviceId: String?
        let configurationName: String?
        /// Absent for a test that takes no arguments.
        let arguments: [String]?
    }

    let testIdentifier: String?
    let testIdentifierURL: String?
    let attachments: [ManifestAttachment]?
}

// MARK: - LogSection

/// Section of `xcresulttool get log`. Note there is no `emittedOutput`; the
/// new format carries structured `messages` instead.
struct LogSection: Decodable {
    struct LogMessage: Decodable {
        let title: String?
        let shortTitle: String?
        let type: String?
    }

    /// Never fails to decode: only the name of a device depends on it.
    struct CommandInvocation: Decodable {
        let commandDetails: String?

        init(from decoder: Decoder) {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            commandDetails = try? container?.decode(String.self, forKey: .commandDetails)
        }

        private enum CodingKeys: CodingKey {
            case commandDetails
        }
    }

    /// Never fails to decode, like `CommandInvocation`.
    struct TestDetails: Decodable {
        let testName: String?
        let suiteName: String?
        let summary: String?

        init(from decoder: Decoder) {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            testName = try? container?.decode(String.self, forKey: .testName)
            suiteName = try? container?.decode(String.self, forKey: .suiteName)
            summary = try? container?.decode(String.self, forKey: .summary)
        }

        private enum CodingKeys: CodingKey {
            case testName, suiteName, summary
        }
    }

    let title: String?
    let domainType: String?
    /// Seconds since 1970, to the millisecond. Present on an action's own
    /// section; absent on the "Action Log" container a multi-action bundle
    /// wraps its actions in (#541, `ModernResultReader.readActionLog`).
    let startTime: Double?
    let duration: Double?
    let result: String?
    let messages: [LogMessage]?
    let subsections: [LogSection]?
    let commandInvocationDetails: CommandInvocation?
    let testDetails: TestDetails?
    /// `Test plan <name>` on the section of a configuration.
    let subtitle: String?

    /// The launches of test targets in this section, at any depth.
    ///
    /// Xcode writes the architecture of a launch as a message of the section
    /// around it, "Launch AppTests" around "Launching AppTests" (#729).
    var launches: [TestLaunch] {
        launches(as: nil)
    }

    /// - Parameter outer: The architecture that the section around this one states.
    private func launches(as outer: String?) -> [TestLaunch] {
        let prefix = "Target Architecture: "
        let stated = Set((messages ?? []).compactMap(\.title).filter { $0.hasPrefix(prefix) })
        // Two that differ say nothing.
        let architecture = stated.isEmpty
            ? outer
            : stated.count == 1 ? stated.first.map { String($0.dropFirst(prefix.count)) } : nil
        var own = commandInvocationDetails?.commandDetails
            .flatMap { TestLaunch(commandDetails: $0) }
        own?.architecture = architecture
        return (own.map { [$0] } ?? [])
            + (subsections ?? []).flatMap { $0.launches(as: architecture) }
    }

    /// The backend-neutral shape the exporter formats. `messages` is the log
    /// on this side of the format boundary, and — since the legacy document
    /// describes the same tree with the same messages — on the other side
    /// too, which is what lets the two exports be byte-identical (#480).
    var runLogSection: RunLogSection {
        RunLogSection(
            title: title ?? "",
            messages: (messages ?? []).map { $0.title ?? $0.shortTitle ?? "" },
            subsections: (subsections ?? []).map(\.runLogSection)
        )
    }
}
