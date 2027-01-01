//
//  Summary.swift
//  XCTestHTMLReport
//
//  Created by Titouan van Belle on 21.07.17.
//  Copyright © 2017 Tito. All rights reserved.
//

import Foundation

public struct Summary {
    let runs: [Run]
    /// The backend-neutral model the runs were built from, retained so
    /// `generatedJsonReport()` can emit it without a second parse.
    private let parsedRuns: [ParsedRun]
    /// Every bundle's action spans together, for the header's Duration
    /// (#541). `nil` as soon as one bundle could not supply its own — see
    /// `ParsedResult.actionSpans`.
    let actionSpans: [DateInterval]?
    /// The coverage of each bundle that has any, for the header (#313).
    let coverage: [BundleCoverage]
    private let faultCollector: FaultCollector
    /// Bundle file names in argument order, duplicates collapsed. Retained
    /// only to title the page — see `title`.
    private let bundleNames: [String]

    public enum RenderingMode {
        case inline
        case linking
    }

    /// All degradation encountered while building this report.
    public var faults: [Fault] {
        faultCollector.faults
    }

    public init(
        resultPaths: [String],
        renderingMode: RenderingMode,
        downsizeImagesEnabled: Bool,
        downsizeScaleFactor: CGFloat,
        faultCollector: FaultCollector = FaultCollector(),
        backend: ResultBackend = .fromEnvironment(),
        outputDirectory: String? = nil
    ) {
        self.init(
            resultPaths: resultPaths,
            renderingMode: renderingMode,
            downsizeImagesEnabled: downsizeImagesEnabled,
            downsizeScaleFactor: downsizeScaleFactor,
            faultCollector: faultCollector,
            backend: backend,
            outputDirectory: outputDirectory,
            coverageReader: CoverageReader()
        )
    }

    /// As the public one, with the reader of the coverage, so that tests can
    /// have `xccov` fail or hang.
    init(
        resultPaths: [String],
        renderingMode: RenderingMode,
        downsizeImagesEnabled: Bool,
        downsizeScaleFactor: CGFloat,
        faultCollector: FaultCollector,
        backend: ResultBackend,
        outputDirectory: String? = nil,
        coverageReader: CoverageReader
    ) {
        var runs: [Run] = []
        var parsedRuns: [ParsedRun] = []
        var actionSpans: [DateInterval]? = []
        var coverage: [BundleCoverage] = []
        let coverageTitles = BundleCoverage.titles(for: resultPaths)
        self.faultCollector = faultCollector

        bundleNames = Self.bundleNames(from: resultPaths)

        let resolved = Self.resolveBackend(backend, faultCollector: faultCollector)

        for (resultIndex, resultPath) in resultPaths.enumerated() {
            Logger.step("Parsing \(resultPath)")
            Logger.beginPhase(Self.readingPhaseLabel(
                path: resultPath, index: resultIndex, total: resultPaths.count
            ))
            // `defer` rather than a call at the end of the body: this loop
            // `continue`s on an unreadable bundle, which would otherwise leave
            // the phase open and mis-pair every phase after it.
            defer { Logger.endPhase() }

            let url = URL(fileURLWithPath: resultPath)
            // Linked assets are addressed relative to where `index.html` is
            // written, not to the bundle's parent (#538).
            let linkPrefix = ReportLinks.bundlePrefix(
                bundleURL: url,
                outputDirectory: outputDirectory.map { URL(fileURLWithPath: $0) }
            )
            let resultFile = ResultFile(
                url: url, faultCollector: faultCollector, linkPrefix: linkPrefix
            )

            // Beside the reader, so that it takes next to no extra time.
            let pendingCoverage = coverageTitles[resultIndex].map {
                (title: $0, answer: coverageReader.start(
                    XCResultToolClient(bundleURL: url), bundle: url
                ))
            }

            let (reader, payloads) = Self.makeReader(
                resolved: resolved,
                resultFile: resultFile,
                faultCollector: faultCollector
            )
            // Here, not in the provider's `deinit`, which does not run before
            // the command-line tool exits (#565). Building a `Run` resolves
            // every attachment it has, so nothing asks for a payload later.
            defer { payloads.removeTemporaryFiles() }

            guard let parsed = reader.read() else {
                // So that nothing is left running. What `xccov` says about such a
                // bundle adds nothing to the fault.
                _ = pendingCoverage?.answer.wait()
                Logger.warning("Can't find invocation record for : \(resultPath)")
                faultCollector.record(.missingInvocationRecord, resultPath)
                // This bundle's time is unknown, so a Duration over the others
                // would understate the run (#541).
                actionSpans = nil
                // Previously `break`, which silently abandoned every remaining
                // bundle when multiple were passed.
                continue
            }
            parsedRuns.append(contentsOf: parsed.runs)
            actionSpans = RunSummary.combining(actionSpans, parsed.actionSpans)
            // Identifiers are derived from the bundle's position in the
            // argument list rather than from its path, so moving a bundle
            // between directories still renders the same report. See
            // `IdentifierPath`.
            let resultRuns = parsed.runs.enumerated()
                .compactMap { actionIndex, run in
                    Run(
                        run: run,
                        identifierPath: IdentifierPath.root
                            .appending("bundle\(resultIndex)")
                            .appending("action\(actionIndex)"),
                        file: payloads,
                        renderingMode: renderingMode,
                        downsizeImagesEnabled: downsizeImagesEnabled,
                        downsizeScaleFactor: downsizeScaleFactor
                    )
                }
            runs.append(contentsOf: resultRuns)

            if let pendingCoverage {
                coverage += Self.coverage(
                    pendingCoverage.answer.wait(), title: pendingCoverage.title, of: url,
                    faultCollector: faultCollector
                )
            }
        }
        let deviceNames = DeviceNames(of: parsedRuns)
        self.runs = runs.map { $0.renamingDevice(with: deviceNames) }
        self.parsedRuns = parsedRuns.map { $0.renamingDevice(with: deviceNames) }
        self.actionSpans = actionSpans
        self.coverage = coverage
    }

    /// Builds a summary from already-parsed runs, bypassing result reading.
    ///
    /// #391 made `ParsedResult` the contract between reading and rendering;
    /// this injects at that boundary rather than bolting a back door onto an
    /// unrelated type. Tests use it to render from constants, which is what
    /// makes committed golden files possible at all — renders driven by the
    /// generated .xcresult fixtures cannot support one, because the fixtures
    /// are regenerated on every run.
    ///
    /// Internal, not public, because `PayloadProviding` is internal.
    /// `@testable import` reaches it; library consumers keep the path-based
    /// initialiser.
    init(
        parsedRuns: [ParsedRun],
        payloads: PayloadProviding,
        renderingMode: RenderingMode,
        downsizeImagesEnabled: Bool,
        downsizeScaleFactor: CGFloat,
        faultCollector: FaultCollector = FaultCollector(),
        actionSpans: [DateInterval]? = nil,
        coverage: [BundleCoverage] = [],
        bundleNames: [String]
    ) {
        self.coverage = coverage
        self.faultCollector = faultCollector
        self.actionSpans = actionSpans
        self.bundleNames = bundleNames
        let deviceNames = DeviceNames(of: parsedRuns)
        self.parsedRuns = parsedRuns.map { $0.renamingDevice(with: deviceNames) }
        // Mirrors the path-based initialiser's shape above
        // (`bundle\(resultIndex)`/`action\(actionIndex)`), rather than the
        // unrelated `run-\(index)`, so the goldens pin an identifier set a
        // real report could actually produce. There is one synthetic action
        // per run here, hence the literal `action0`.
        runs = parsedRuns.enumerated().compactMap { index, run in
            Run(
                run: run,
                identifierPath: IdentifierPath.root
                    .appending("bundle\(index)")
                    .appending("action0"),
                file: payloads,
                renderingMode: renderingMode,
                downsizeImagesEnabled: downsizeImagesEnabled,
                downsizeScaleFactor: downsizeScaleFactor
            )?.renamingDevice(with: deviceNames)
        }
    }

    /// Bundle file names for the title, in argument order.
    ///
    /// Names, not paths: the title has to survive a bundle moving directories
    /// for the same reason the identifiers minted in `init` do. Duplicates are
    /// collapsed because the same bundle may legitimately be passed twice.
    private static func bundleNames(from resultPaths: [String]) -> [String] {
        var seen = Set<String>()
        return resultPaths.compactMap { path in
            let name = URL(fileURLWithPath: path)
                .deletingPathExtension()
                .lastPathComponent
            guard !name.isEmpty, seen.insert(name).inserted else {
                return nil
            }
            return name
        }
    }

    /// Reader and payload provider for one bundle on the resolved backend.
    private static func makeReader(
        resolved: ResultBackend,
        resultFile: ResultFile,
        faultCollector: FaultCollector
    ) -> (reader: ResultReader, payloads: PayloadProviding) {
        switch resolved {
        case .legacy, .auto:
            // `resolve()` never returns `.use(.auto)`, so the `.auto` arm is
            // unreachable; it exists because `ResultBackend` is the parameter
            // type and Swift requires exhaustiveness.
            return (LegacyResultReader(file: resultFile), resultFile)
        case .modern:
            let client = XCResultToolClient(bundleURL: resultFile.url)
            let store = ModernPayloadStore(
                client: client,
                bundleURL: resultFile.url,
                faultCollector: faultCollector,
                linkPrefix: resultFile.linkPrefix
            )
            let reader = ModernResultReader(
                client: client, payloadStore: store, faultCollector: faultCollector
            )
            return (reader, store)
        }
    }

    /// Generate HTML report
    /// - Returns: Generated HTML report string
    public func generatedHtmlReport() -> String {
        Logger.beginPhase("Rendering")
        // Counted on the way out rather than up front: the count is only worth
        // reporting alongside the time it took to render them.
        defer {
            let count = runs.reduce(0) { $0 + $1.allTests.count }
            Logger.endPhase("Rendering \(count) test\(count == 1 ? "" : "s")")
        }
        return html
    }

    /// Generate JUnit report
    /// - Returns: Generated JUnit XML report string
    public func generatedJunitReport(includeRunDestinationInfo: Bool) -> String {
        junit(includeRunDestinationInfo: includeRunDestinationInfo).xmlString
    }

    /// Delete all unattached files in runs
    public func deleteUnattachedFiles() {
        Logger.substep("Deleting unattached files..")
        var deletedFilesCount = 0
        deletedFilesCount = removeUnattachedFiles(runs: runs)
        Logger.substep("Deleted \(deletedFilesCount) unattached files")
    }

    /// Emits the parsed model as JSON, per the contract in
    /// docs/json-schema.md.
    ///
    /// Before 4.0 this dumped `xcresulttool`'s legacy object graph verbatim.
    /// That graph is Apple's internal shape and disappears with the legacy
    /// commands, so the output is now our own documented, versioned schema —
    /// identical on both backends.
    public func generatedJsonReport() -> String {
        JsonReport(runs: parsedRuns).encoded()
    }

    /// Check post-conditions on the assembled model and record any degradation.
    ///
    /// Call-site checks catch failures XCResultKit surfaces as `nil`. They do
    /// not catch failures in *nested* decoding, where a parent object still
    /// decodes but a child field comes back empty. The observable symptoms are
    /// an attachment whose payload resolved to no content and a run whose log
    /// reference resolved to no content, so check for both directly.
    /// Attachments that never had a payload and runs that never had a log
    /// reference are skipped: their content is empty by construction, not
    /// through degradation (#387, #386).
    ///
    /// One fault per distinct detail, however many times it is reached: both
    /// within a single pass and across repeated calls. The sets are seeded
    /// from what is already recorded and then grown as this pass records, so
    /// passing the same bundle twice — two runs on one device, two copies of
    /// one unresolved attachment — yields one entry rather than two
    /// indistinguishable ones. Dedup keys on `Attachment.faultDescription`
    /// and `Run.logFaultDescription`, which assume `allAttachments` and `runs`
    /// are stable for this value's lifetime — they are, since `runs` is a
    /// `let`. Not safe to call concurrently with itself: the read of `faults`
    /// and the subsequent `record` are separately synchronized, not atomic as
    /// a unit.
    public func validate() {
        let recorded = faultCollector.faults
        var flaggedAttachments = Set(
            recorded.filter { $0.kind == .unresolvedAttachment }.map(\.detail)
        )
        var flaggedLogs = Set(
            recorded.filter { $0.kind == .unresolvedLog }.map(\.detail)
        )

        for attachment in allAttachments {
            guard attachment.failedToResolve,
                  flaggedAttachments.insert(attachment.faultDescription).inserted
            else {
                continue
            }
            faultCollector.record(.unresolvedAttachment, attachment.faultDescription)
        }

        var flaggedConversions = Set(
            recorded.filter { $0.kind == .imageConversionFailed }.map(\.detail)
        )
        for attachment in allAttachments where attachment.imageConversionFailed {
            let detail = "\(attachment.faultDescription) kept as HEIC, "
                + "which most browsers cannot display"
            guard flaggedConversions.insert(detail).inserted else {
                continue
            }
            faultCollector.record(.imageConversionFailed, detail)
        }

        for run in runs {
            guard run.logFailedToResolve,
                  flaggedLogs.insert(run.logFaultDescription).inserted
            else {
                continue
            }
            faultCollector.record(.unresolvedLog, run.logFaultDescription)
        }

        validateSystemFailures(recorded: recorded)
    }

    /// Records the signal that a run stopped early (#478).
    ///
    /// Reads `parsedRuns` — the model *both* readers produce — rather than the
    /// rendered tree or either backend's document, so one implementation serves
    /// both. That matters more here than elsewhere: this fault exists because a
    /// beta toolchain broke fixture generation, and a rule that keyed on the
    /// toolchain, or on one reader's vocabulary, would be measuring a proxy for
    /// the loss rather than the loss.
    ///
    /// Sharing the implementation is necessary but not sufficient, and the
    /// distinction cost this file a second fault kind. A rule that flagged a
    /// *selected* target holding zero test rows was written here, read the same
    /// shared model, and still fired on one backend only: legacy keeps a
    /// zero-row `ActionTestableSummary` where the modern node tree prunes the
    /// bundle node outright, so the same code saw different input and — worse —
    /// faulted a healthy suite-granular `-skip-testing`, which is ordinary CI
    /// practice. It was withdrawn. What survives is keyed on a node both
    /// readers demonstrably produce for the same bundle, checked by
    /// `SystemFailureCanaryTests` against a bundle the current toolchain just
    /// generated. Bundles missing whole targets are caught before the tool
    /// sees them, by the per-bundle floors in `scripts/verify_fixtures.sh`.
    ///
    /// Deduped and idempotent on the same terms as the loops above, so the CLI
    /// and a library caller that validates twice see the same fault set.
    private func validateSystemFailures(recorded: [Fault]) {
        var flaggedSystemFailures = Set(
            recorded.filter { $0.kind == .systemFailure }.map(\.detail)
        )

        for run in parsedRuns {
            for testable in run.testables {
                for group in testable.systemFailureGroups {
                    // The bucket's presence is the signal; its rows only name
                    // it. An empty bucket is still a system failure, so fall
                    // back to the group's own name rather than recording
                    // nothing.
                    let rows = group.allTestCases.map(\.name)
                    for row in rows.isEmpty ? [group.name] : rows {
                        let detail = "\(testable.targetName): \(row)"
                        guard flaggedSystemFailures.insert(detail).inserted else {
                            continue
                        }
                        faultCollector.record(.systemFailure, detail)
                    }
                }
            }
        }
    }
}

extension Summary {
    /// Tab title. Constant `XCHTMLReport` until #439: parked tabs from
    /// different runs were indistinguishable (UI audit, finding 7).
    ///
    /// Derived from the bundle file names rather than from anything read out
    /// of a bundle, which keeps it byte-identical across the legacy and
    /// modern readers — the differential gate holds by construction rather
    /// than by allow-list. Falls back to the product name when no bundle
    /// yielded a usable name, so the title is never empty.
    var title: String {
        guard !bundleNames.isEmpty else {
            return "XCTestHTMLReport"
        }
        return "\(bundleNames.joined(separator: ", ")) — XCTestHTMLReport"
    }
}

extension Summary: HTML {
    var htmlTemplate: String {
        HTMLTemplates.index
    }

    var htmlPlaceholderValues: [String: String] {
        let resultClass: String
        if runs.contains(where: { $0.status == .failure }) {
            resultClass = "failure"
        } else if runs.contains(where: { $0.status == .success }) {
            resultClass = "success"
        } else {
            resultClass = "skip"
        }
        // One view model, two renderings of it. The band and the picker are
        // built from the same `RunSummary` — the same tallies, the same
        // destinations, in the same order — so the ring, the bars and the
        // options cannot describe different runs (#439, A3a).
        let summary = RunSummary(runs: runs, actionSpans: actionSpans, coverage: coverage)
        return [
            "RESULT_CLASS": resultClass,
            // Rendered before it gets here, and not searched again: the
            // substitution reads the index template alone.
            "RUN_SUMMARY": summary.html,
            // Only with coverage, so that a report without is as it was.
            "COVERAGE_STYLES": coverage.isEmpty ? "" : HTMLTemplates.coverageStyles,
            "DEVICE_PICKER": summary.pickerHTML,
            // The per-view split (#439, A3a): a run contributes one slice to
            // each view rather than one pane holding both, so the views are
            // contiguous regions of the document and each can be a tabpanel.
            "TESTS_VIEWS": runs.map(\.testsViewHTML).joined(),
            "LOGS_VIEWS": runs.map(\.logsViewHTML).joined(),
            "TITLE": title.stringByEscapingXMLChars,
        ]
    }
}

extension Summary: JUnitRepresentable {
    func junit(includeRunDestinationInfo: Bool) -> JUnitReport {
        JUnitReport(summary: self, includeRunDestinationInfo: includeRunDestinationInfo)
    }
}

extension Summary: ContainingAttachment {
    var allAttachments: [Attachment] {
        runs.map(\.allAttachments).reduce([], +)
    }
}
