//
//  FaultCollector.swift
//  XCTestHTMLReportCore
//
//  Records degradation encountered while assembling a report so the CLI can
//  exit non-zero instead of claiming success on an incomplete report.
//

import Foundation

/// A single instance of report degradation.
public struct Fault: Equatable {
    public enum Kind: String {
        /// A result bundle yielded no invocation record, so none of its runs
        /// are in the report. Usually an unreadable, truncated, or
        /// non-`.xcresult` path.
        case missingInvocationRecord
        /// The stored test plan of one run could not be read, so that run is
        /// not in the report while the bundle's other runs are (#606). A bundle
        /// with no readable run at all is a `missingInvocationRecord`.
        case missingTestPlan
        /// Something the bundle stores could not be decoded, so the report
        /// lacks it: a run, a test, or a part of one such as an activity, a
        /// failure or an attachment (#569). Recorded by the legacy reader, whose
        /// decoder leaves such things out without saying so. A test status that
        /// either reader does not know counts too, since it may hide a failure
        /// (#640, #648).
        /// Data the report would not show is not flagged, with one exception: a
        /// group without tests is checked before it is taken out of the plan,
        /// because a class whose list of tests is damaged also looks empty.
        case undecodableData
        /// An attachment survived parsing but resolved to no content, so the
        /// report references it with nothing behind it. Found by
        /// `Summary.validate()` after the model is assembled, which catches
        /// nested decode failures that the call sites below cannot see.
        case unresolvedAttachment
        /// A HEIC image could not be converted to a format browsers show
        /// (#322). The report keeps the original as a download, but most
        /// browsers cannot display it. Found by `Summary.validate()`.
        case imageConversionFailed
        /// A run's log reference survived parsing but resolved to no content,
        /// so the report ships without that run's log. The log analogue of
        /// `unresolvedAttachment`, found by `Summary.validate()` for the same
        /// reason (#386). A run carrying no log reference at all is structural
        /// absence, not degradation, and is never flagged.
        case unresolvedLog
        /// The activity tree for a test could not be read, so the test appears
        /// in the report with no activities. A genuine read failure, distinct
        /// from a backend that structurally cannot provide a field.
        case missingActivities
        /// The bundle has more tests than the modern reader was given, so some
        /// are not in the report at all. Seen on bundles merged from runs of
        /// different test plans (#609). Also recorded when the count that would
        /// show it cannot be read.
        case missingTests
        /// The bundle has several devices with one ID, one Mac tested as arm64
        /// and as x86_64 for example, and nothing in it says which of them had
        /// which result of a test (#618). All of them show the same result, a
        /// failure if there was one.
        ///
        /// Also one Mac tested as macOS and as Mac Catalyst, which the modern
        /// reader is given as one device (#682).
        case undistinguishedDevices
        /// An attachment's payload could not be exported, the bundle lost its
        /// bytes (#654), or the exported file could not be moved into the
        /// bundle. The attachment is missing from the report, or only a part of
        /// it is there if the bundle holds no more.
        case payloadExportFailed
        /// XCResultKit could not produce a log section, or it could not be
        /// written next to the report. The log is missing from the report.
        case logExportFailed
        /// The code coverage of a bundle could not be read, so the summary does
        /// not show it (#313). A bundle without coverage is not flagged.
        case missingCoverage
        /// An explicit `legacy` reader was requested on a toolchain that no
        /// longer provides the legacy commands. The report was produced with
        /// the modern reader instead, which is a different reader than the
        /// caller asked for.
        case legacyReaderUnavailable
        /// A host-application or system failure row, which both formats file
        /// under a group Apple names `System Failures`. Direct evidence the
        /// run did not complete, whatever else survived into the report (#478).
        ///
        /// This is the whole of the in-tool truncation signal. A second kind
        /// that flagged a *selected* target holding zero test rows was written
        /// and withdrawn: only the legacy reader can observe that shape — the
        /// modern node tree prunes the emptied bundle node instead — and on
        /// legacy an ordinary suite-granular `-skip-testing` produces it, so
        /// the kind faulted healthy runs on the default reader. Bundles missing
        /// whole targets are caught outside the tool instead, by the per-bundle
        /// floors in `scripts/verify_fixtures.sh`.
        case systemFailure
    }

    public let kind: Kind
    public let detail: String

    public init(kind: Kind, detail: String) {
        self.kind = kind
        self.detail = detail
    }
}

/// Thread-safe accumulator for `Fault`s.
///
/// Parsing runs concurrently (see `Run.swift` and `Test.swift`), so every
/// mutation is serialized behind a private queue.
public final class FaultCollector {
    private var storage: [Fault] = []
    private let queue = DispatchQueue(label: "com.xchtmlreport.faults")

    public init() {}

    public func record(_ kind: Fault.Kind, _ detail: String) {
        queue.sync { storage.append(Fault(kind: kind, detail: detail)) }
    }

    public var faults: [Fault] {
        queue.sync { storage }
    }

    public var isEmpty: Bool {
        queue.sync { storage.isEmpty }
    }
}
