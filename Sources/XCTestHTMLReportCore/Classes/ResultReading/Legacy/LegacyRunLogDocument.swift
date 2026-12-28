//
//  LegacyRunLogDocument.swift
//  XCTestHTMLReportCore
//
//  Decodes the log document of `xcresulttool get --legacy --format json`.
//  Leaves with the rest of the legacy backend.
//

import Foundation

// MARK: - LegacyRunLogDocument

/// What `xcresulttool get --legacy --id … --format json` answers with, once
/// it is established that the answer is a log document at all.
///
/// The node below reads every field permissively, which is what a document
/// this decoder does not fully recognise needs. Applied to the root as well,
/// that tolerance says yes to anything: `{}` decodes, formats to
/// `--------  --------`, and ships as this run's log with nothing to say it
/// went wrong — the #480 failure again, one layer earlier. So the root, and
/// only the root, has to carry `domainType`. It is on every node of a real
/// document (46 of 46 in `TestResults`, where `duration` is on 37), so no
/// document that is one pays for it, and a document that is not one throws
/// into `runLogText`'s `catch`, which records `.logExportFailed`.
struct LegacyRunLogDocument: Decodable {
    let root: LegacyRunLogNode

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Decoded for its presence, not its value: nothing downstream reads
        // the domain, and a document that omits it is not one to read.
        _ = try container.decode(LegacyValue.self, forKey: .domainType)
        root = try LegacyRunLogNode(from: decoder)
    }

    /// The backend-neutral shape the exporter formats.
    var runLogSection: RunLogSection {
        root.runLogSection
    }

    /// The action's wall-clock span (#541): the root section's start, and
    /// that plus its duration. The root of a legacy action log is the
    /// action's own section ("Test MainScheme"), the same section the modern
    /// action log lists once per action — see `ParsedResult.actionSpans`.
    var span: DateInterval? {
        guard let start = root.start, let duration = root.duration, duration >= 0 else {
            return nil
        }
        return DateInterval(start: start, duration: duration)
    }

    /// Whether no test of a class or suite ran and nothing was raised in it.
    ///
    /// Xcode adds ", 1 uncaught exception" to the count of a class whose `setUp`
    /// raised, so only the bare count says so. The printed output is no use: it
    /// lacks the last lines of the last suite of each test process.
    ///
    /// There is a section for each configuration, and for each launch if tests
    /// are repeated. All of them have to agree.
    ///
    /// A class whose `setUp` crashed has the bare count too. Ask only about a
    /// target that did not fail.
    func ranNothing(suite: String, target: String) -> Bool {
        let counts = root.testCounts(ofSuite: suite, inSection: "Test target \(target)")
        return !counts.isEmpty && counts.allSatisfy { $0 == "0 tests total, 0 passed" }
    }

    // MARK: Private

    private enum CodingKeys: String, CodingKey {
        case domainType
    }
}

// MARK: - LegacyRunLogNode

/// One node of the legacy log document.
///
/// Deliberately not read through XCResultKit, which loses most of the tree in
/// a way callers cannot work around. `XCResultFile.getLogs(id:)` returns an
/// `ActivityLogSection`, and XCResultKit decodes that type's children as
/// `xcArray(element: "subsections", from: json).ofType(ActivityLogSection.self)`
/// — where `ofType` keeps only the elements whose `_type._name` matches
/// *exactly*. The real document is polymorphic: its `ActivityLogUnitTestSection`
/// and `ActivityLogCommandInvocationSection` nodes carry the test targets, the
/// install actions and the launch lines, and every one of them was discarded
/// at decode time, before any code of ours ran (#480).
///
/// So this reads the fields every node shares and ignores `_type` entirely,
/// which is also what makes it indifferent to a node type Apple adds later:
/// an unrecognised subtype keeps its title, its messages and its children
/// rather than vanishing. Requiring anything here would give that up, which
/// is why the check above stops at the root.
struct LegacyRunLogNode: Decodable {
    let title: String
    let messages: [String]
    let subsections: [LegacyRunLogNode]
    /// Read with `try?`, unlike the fields above: these feed only the
    /// header's Duration, and a value this decoder cannot parse should cost
    /// that figure, not the whole log.
    let start: Date?
    let duration: Double?
    /// Also read with `try?`: these only say whether an empty group stands for
    /// a test. A test's own section has the name of its suite too.
    private let suiteName: String?
    private let testName: String?
    private let testCount: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Every key here is absent rather than null when it has nothing in it
        // — in a bundle written by Xcode 26 an empty `messages` array is
        // simply not there — so all three are optional reads with an empty
        // default. A bundle written by Xcode 27.1 holds the empty array's
        // envelope instead; `LegacyValues` reads that as empty too.
        title = try container
            .decodeIfPresent(LegacyValue.self, forKey: .title)?.value ?? ""
        messages = try container
            .decodeIfPresent(LegacyValues<LegacyMessage>.self, forKey: .messages)?
            .values.map(\.text) ?? []
        subsections = try container
            .decodeIfPresent(LegacyValues<LegacyRunLogNode>.self, forKey: .subsections)?
            .values ?? []
        start = (try? container.decodeIfPresent(LegacyValue.self, forKey: .startTime))?
            .flatMap { Self.dateFormatter.date(from: $0.value) }
        duration = (try? container.decodeIfPresent(LegacyValue.self, forKey: .duration))?
            .flatMap { Double($0.value) }
        suiteName = (try? container.decodeIfPresent(LegacyValue.self, forKey: .suiteName))?.value
        testName = (try? container.decodeIfPresent(LegacyValue.self, forKey: .testName))?.value
        testCount = (try? container
            .decodeIfPresent(LegacyValue.self, forKey: .testsPassedString))?.value
    }

    /// What Xcode counted in each section of a suite, inside the sections with
    /// the title `ancestor`. `nil` for one without a count.
    func testCounts(ofSuite suite: String, inSection ancestor: String) -> [String?] {
        guard title != ancestor else {
            return testCounts(ofSuite: suite)
        }
        return subsections.flatMap { $0.testCounts(ofSuite: suite, inSection: ancestor) }
    }

    /// The legacy format's date spelling, `2026-12-07T00:36:15.959-0800`:
    /// milliseconds and the writer's own UTC offset. The same pattern
    /// XCResultKit parses every other legacy date with.
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    /// The backend-neutral shape the exporter formats.
    var runLogSection: RunLogSection {
        RunLogSection(
            title: title,
            messages: messages,
            subsections: subsections.map(\.runLogSection)
        )
    }

    // MARK: Private

    private func testCounts(ofSuite suite: String) -> [String?] {
        let isSuite = suiteName == suite && testName == nil
        return (isSuite ? [testCount] : []) + subsections.flatMap { $0.testCounts(ofSuite: suite) }
    }

    private enum CodingKeys: String, CodingKey {
        case title
        case messages
        case subsections
        case startTime
        case duration
        case suiteName
        case testName
        case testsPassedString
    }
}

// MARK: - LegacyValue

/// A legacy scalar, which is always wrapped: `{"_type": …, "_value": "…"}`.
private struct LegacyValue: Decodable {
    let value: String

    private enum CodingKeys: String, CodingKey {
        case value = "_value"
    }
}

// MARK: - LegacyValues

/// A legacy array, which is always wrapped: `{"_type": …, "_values": [ … ]}`.
///
/// An empty one is spelled two ways, and which one depends on the Xcode that
/// *wrote the bundle*, not on the `xcresulttool` reading it. A bundle written
/// by Xcode 26 leaves the whole key out of its parent. One written by Xcode
/// 27.1 stores the envelope with `_values` left out of *it* —
/// `"messages": {"_type": {"_name": "Array"}}`, on 29 of the 46 nodes of
/// `TestResults` — and `get --legacy` hands back what is stored: the 26.2 and
/// 27.1 tools return byte-identical documents for the same bundle, either
/// way round. So the toolchain a report is rendered on is no guide to which
/// spelling arrives; a bundle from a newer Xcode can be read on an older one.
///
/// Requiring `_values` turned every bare envelope into a `keyNotFound` that
/// failed the whole log, so both spellings read as empty.
///
/// The cost of that tolerance: an array object lacking `_values` for any
/// other reason reads as empty too. If Apple ever renamed the key, sections
/// would lose their messages and children with no fault recorded, where the
/// strict read would have failed loudly. `DifferentialTests` comparing this
/// log with the modern reader's is what would notice.
private struct LegacyValues<Element: Decodable>: Decodable {
    let values: [Element]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        values = try container.decodeIfPresent([Element].self, forKey: .values) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case values = "_values"
    }
}

// MARK: - LegacyMessage

/// An `ActivityLogMessage`. `title` is the line Xcode's Log view shows;
/// `shortTitle` is its abbreviation and stands in only when there is no
/// title, which is the same precedence the modern reader applies.
private struct LegacyMessage: Decodable {
    let text: String

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decodeIfPresent(LegacyValue.self, forKey: .title)?.value
            ?? container.decodeIfPresent(LegacyValue.self, forKey: .shortTitle)?.value
            ?? ""
    }

    private enum CodingKeys: String, CodingKey {
        case title
        case shortTitle
    }
}
