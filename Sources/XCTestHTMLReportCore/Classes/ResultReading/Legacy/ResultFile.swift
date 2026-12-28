//
//  ResultFile.swift
//  Rainbow
//
//  Created by Pierre Felgines on 04/10/2019.
//

import Foundation
import XCResultKit

/// Wrapper of XCResultFile because XCResultFile do not expose `url` property yet.
///
/// The legacy backend's `PayloadProviding` implementation, and the accessor
/// surface `LegacyResultReader` reads the object graph through. Lives beside
/// the reader because both leave together when Apple removes the legacy
/// commands.
class ResultFile {
    let url: URL
    /// The bundle's path as the report links to it; see `ReportLinks`.
    let linkPrefix: String
    private let relativeUrl: URL
    private let file: XCResultFile
    /// Everything but the attachments is read from `xcresulttool` directly.
    /// XCResultKit decodes the objects, but does not say what it left out
    /// (`LegacyLosses`), and loses most of a run log (`LegacyRunLogDocument`).
    /// Injectable so a test can fail one subcommand on demand, the same seam
    /// the modern backend already uses.
    private let toolClient: XCResultToolInvoking
    let faultCollector: FaultCollector

    private let payloadLockTable = DispatchQueue(label: "com.xchtmlreport.payload-lock-table")
    private var payloadLocks: [String: NSLock] = [:]
    /// See `noteSize(_:ofPayload:)`. Guarded by `payloadLockTable` too.
    private var isEmptyByPayload: [String: Bool] = [:]
    private var statedSizes: [String: Int] = [:]
    private let bundleExports = BundleExports()

    private let firstExportLock = NSLock()
    private var hasExported = false

    /// Decoded run logs by reference. The reader reads each action's log for
    /// its span (#541) and the run renders the same log afterwards; without
    /// this that is a second identical subprocess per action.
    private let runLogLock = NSLock()
    private var runLogs: [String: LegacyRunLogDocument] = [:]

    /// `linkPrefix` is the bundle's path as the report addresses it (see
    /// `ReportLinks`); nil means the bundle's name, which is right when the
    /// report is written next to the bundle.
    init(
        url: URL,
        faultCollector: FaultCollector,
        toolClient: XCResultToolInvoking? = nil,
        linkPrefix: String? = nil
    ) {
        self.url = url
        self.faultCollector = faultCollector
        self.linkPrefix = linkPrefix ?? url.lastPathComponent
        relativeUrl = URL(fileURLWithPath: self.linkPrefix)
        file = XCResultFile(url: url)
        self.toolClient = toolClient ?? XCResultToolClient(bundleURL: url)
    }

    // MARK: - Public

    // Each of these hands `inspect` the JSON the object was decoded from, because
    // XCResultKit leaves out what it cannot decode: see `LegacyLosses`.

    func getInvocationRecord(
        inspect: (LegacyLosses.Object) -> Void = { _ in }
    ) -> ActionsInvocationRecord? {
        storedObject(id: nil, inspect: inspect)
    }

    /// The stored test plan, without the groups that stand for no test: see
    /// `LegacyPlaceholders`. `inspect` gets the plan as it is stored, since a
    /// group whose tests cannot be read may be taken for one without any.
    ///
    /// `logReference` is the action's log, for the groups the plan alone does not
    /// explain. It is only read if there is one, and rendering needs it anyway.
    /// If it cannot be read they stay, and rendering reports it.
    func getTestPlanRunSummaries(
        id: String, logReference: String? = nil,
        inspect: (LegacyLosses.Object) -> Void = { _ in }
    ) -> ActionTestPlanRunSummaries? {
        // Not `flatMap(suiteLog)`: Xcode 16 does not build that in a `lazy var`.
        lazy var log = logReference.flatMap { suiteLog(reference: $0) }
        return storedObject(id: id, inspect: inspect, preparing: { plan in
            LegacyPlaceholders.removed(from: plan) { suite, target in
                log?.ranNothing(suite: suite, target: target) ?? false
            }
        })
    }

    func getActionTestSummary(
        id: String, inspect: (LegacyLosses.Object) -> Void = { _ in }
    ) -> ActionTestSummary? {
        storedObject(id: id, inspect: inspect)
    }

    /// Whether the modern reader finds tests in this bundle. One call, the first
    /// that reader makes.
    func modernReaderHasTests() -> Bool {
        let tests = try? toolClient.json(
            ["get", "test-results", "tests"], as: TestResultsTests.self
        )
        return tests.map { !ModernResultReader.devices(of: $0).isEmpty } ?? false
    }

    /// One span per action that produced a run, each from that action's run
    /// log (#541).
    ///
    /// All or nothing: a Duration built from some of the actions would
    /// understate the run. And no fault when a log cannot be read: rendering
    /// reads the same log again and records `.logExportFailed` there, so
    /// recording one here too would report one failure twice.
    func actionSpans(logReferences: [String?]) -> [DateInterval]? {
        var spans: [DateInterval] = []
        for reference in logReferences {
            guard
                let reference,
                let span = (try? runLogDocument(reference: reference))?.span
            else {
                return nil
            }
            spans.append(span)
        }
        return spans
    }

    /// Whether the log of an action says that its tests ran as Mac Catalyst.
    ///
    /// One target is enough, as an action has one destination. No fault when the
    /// log cannot be read, for the same reason as in `actionSpans`.
    func ranAsMacCatalyst(logReference: String?) -> Bool {
        logReference.flatMap { try? runLogDocument(reference: $0) }?
            .root.launches.contains(where: \.isMacCatalyst) ?? false
    }

    /// Notes the size the bundle states for a payload with one attachment, and
    /// says whether that attachment is empty. If all that share the payload are,
    /// exporting it writes an empty file, which is then no failure (#638). Call
    /// it before the first export.
    ///
    /// The id has to agree: a wrong size alone would excuse lost bytes.
    @discardableResult
    func noteSize(_ size: Int?, ofPayload id: String) -> Bool {
        let isEmpty = size == 0 && ParsedAttachment.isEmptyPayload(id: id)
        payloadLockTable.sync {
            isEmptyByPayload[id] = isEmpty && isEmptyByPayload[id] != false
            statedSizes[id] = max(size ?? 0, statedSizes[id] ?? 0)
        }
        return isEmpty
    }

    /// Whether an export actually produced a payload at `url`.
    ///
    /// `XCResultFile.exportAttachment` returns nothing and never inspects the
    /// exit status of the `xcresulttool export` it wraps (#388). The file on
    /// disk is the only evidence there is. A failed export leaves nothing
    /// behind. An empty file is what an attachment without bytes gives, but
    /// also one whose bytes the bundle has lost, so it only counts if the
    /// bundle says that the payload `isEmpty` (#638).
    ///
    /// A directory is rejected outright rather than measured: a directory's
    /// reported size is its own bookkeeping, not a payload's, so a size test
    /// alone would pass one. `withStagedPayload(id:)` always exports
    /// `ExportType.file`, so a directory here is not a payload of ours.
    ///
    /// Not private so a test can pin each arm.
    static func exportProducedPayload(at url: URL, isEmpty: Bool = false) -> Bool {
        guard let size = size(ofFileAt: url) else {
            return false
        }
        return size > 0 || isEmpty
    }

    /// `nil` if there is no regular file.
    static func size(ofFileAt url: URL) -> UInt64? {
        guard
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            (attributes[.type] as? FileAttributeType) == .typeRegular
        else {
            return nil
        }
        return (attributes[.size] as? NSNumber)?.uint64Value
    }

    /// The size of the file the bundle keeps a payload in, which may be
    /// compressed. `nil` if there is no such file.
    static func storedSize(ofPayload id: String, in bundle: URL) -> UInt64? {
        size(ofFileAt: bundle.appendingPathComponent("Data/data.\(id)"))
    }

    /// Puts a copy of `source` at `destination` in one step, for when the two
    /// are on different volumes and `rename(2)` cannot.
    ///
    /// The slow half, the copy, goes to a file of its own beside the
    /// destination, and a rename on that volume then replaces whatever is
    /// there. Copying straight to the destination let a second `xchtmlreport`
    /// over this bundle remove or read a half-written payload (#547).
    ///
    /// The copy's name starts with a dot, so it is neither a name the report
    /// links nor one `isOwnExportFileName` lets another run's `-d` delete.
    ///
    /// Not private so a test can reach it without a second volume.
    static func copyIntoPlace(_ source: URL, at destination: URL) throws {
        let fileManager = FileManager.default
        let copy = destination.deletingLastPathComponent()
            .appendingPathComponent(".xchtmlreport-copy-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: copy) }
        try fileManager.copyItem(at: source, to: copy)

        // A directory is no payload of ours, and a file cannot be renamed over
        // one. Anything else the rename replaces.
        let existing = try? fileManager.attributesOfItem(atPath: destination.path)
        if (existing?[.type] as? FileAttributeType) == .typeDirectory {
            try fileManager.removeItem(at: destination)
        }
        guard rename(copy.path, destination.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    // MARK: - Private

    /// Exports `id` into a directory of its own, hands `body` the path the
    /// payload should be at, and removes the directory once `body` is done.
    ///
    /// Not `XCResultFile.exportPayload(id:)`, which stages at
    /// `NSTemporaryDirectory()/<id>`. Payload ids are content-addressed, so two
    /// processes reading one attachment shared that path, consumed each
    /// other's file, and one of them exited 3 (#547).
    ///
    /// One directory per export rather than one per provider, because a
    /// provider has no reliable moment to clean up in: the tool exits without
    /// its `deinit` having run. The UUID makes the name unique; the process id
    /// says whose it is.
    ///
    /// Whether the payload is there is for `exportProducedPayload(at:)` to
    /// say. That covers a directory that could not be created, since
    /// `xcresulttool` then has nowhere to write.
    private func withStagedPayload<T>(id: String, _ body: (URL) -> T) -> T {
        let processID = ProcessInfo.processInfo.processIdentifier
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchtmlreport-export-\(processID)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let staged = directory.appendingPathComponent(id)
        exportWithXCResultKit(id: id, to: staged)
        return body(staged)
    }

    /// XCResultKit asks `xcrun` for its version before its first command and
    /// keeps the answer in a property nothing guards. Exports overlap, so the
    /// first one runs alone.
    private func exportWithXCResultKit(id: String, to destination: URL) {
        firstExportLock.lock()
        if !hasExported {
            defer { firstExportLock.unlock() }
            file.exportAttachment(id: id, outputPath: destination.path, type: .file)
            hasExported = true
            return
        }
        firstExportLock.unlock()
        file.exportAttachment(id: id, outputPath: destination.path, type: .file)
    }

    /// The object XCResultKit makes of a stored one, or of the invocation record
    /// for a `nil` id, once `prepare` changed it. `nil` when the tool does not
    /// give it or it does not decode.
    private func storedObject<T: XCResultObject>(
        id: String?, inspect: (LegacyLosses.Object) -> Void,
        preparing prepare: (LegacyLosses.Object) -> LegacyLosses.Object = { $0 }
    ) -> T? {
        let reference = id.map { ["--id", $0] } ?? []
        do {
            let data = try toolClient.runUnversioned(
                ["get", "--legacy"] + reference + ["--format", "json"]
            )
            guard
                let json = try JSONSerialization.jsonObject(with: data) as? LegacyLosses.Object,
                let object = T(prepare(json))
            else {
                return nil
            }
            inspect(json)
            return object
        } catch {
            Logger.warning(error.localizedDescription)
            return nil
        }
    }

    private func isEmptyPayload(id: String) -> Bool {
        payloadLockTable.sync { isEmptyByPayload[id] == true }
    }

    /// Records a fault if a payload has fewer bytes than the bundle states, as
    /// `xcresulttool` exports what is left of it without an error (#654). The
    /// report still shows that part.
    ///
    /// The exported file alone does not say so. `xcresulttool` takes an attached
    /// `.zst` file for its own compression and exports what is in it, which may be
    /// smaller. So the stored file is looked at: if it has the stated size, it is
    /// complete. If it is not where it is expected, nothing is reported.
    private func reportIfCut(_ file: URL, reference: String) {
        guard
            let stated = payloadLockTable.sync(execute: { statedSizes[reference] }),
            let size = Self.size(ofFileAt: file), size < stated,
            let stored = Self.storedSize(ofPayload: reference, in: url), stored != stated
        else {
            return
        }
        let detail = "payload id \(reference) (\(size) of \(stated) bytes)"
        Logger.warning("Can't export all of \(detail)")
        faultCollector.record(.payloadExportFailed, detail)
    }

    /// Lock guarding every export of `id`, created on first use.
    private func payloadLock(for id: String) -> NSLock {
        payloadLockTable.sync {
            if let existing = payloadLocks[id] {
                return existing
            }
            let created = NSLock()
            payloadLocks[id] = created
            return created
        }
    }
}

// MARK: PayloadProviding

extension ResultFile: PayloadProviding {
    func exportPayload(reference: String, fileName: String?) -> URL? {
        // Distinct attachments can share a single payload ref — screen
        // recordings under `-retry-tests-on-failure` routinely do — and they
        // share its destination too, so concurrent exports of one id race on
        // the removal and move below. Parsing is concurrent (see `Run.swift`
        // and `Test.swift`), so serialize per id. Different ids still export
        // in parallel.
        let lock = payloadLock(for: reference)
        lock.lock()
        defer { lock.unlock() }

        return withStagedPayload(id: reference) { stagedURL in
            moveIntoBundle(stagedURL, reference: reference, resolvedName: fileName ?? reference)
        }
    }

    /// The second half of `exportPayload(reference:fileName:)`. Call with the
    /// id's lock held.
    private func moveIntoBundle(
        _ stagedURL: URL, reference: String, resolvedName: String
    ) -> URL? {
        let fileManager = FileManager.default
        let destination = url.appendingPathComponent(resolvedName)
        bundleExports.willExport(to: destination)
        let isEmpty = isEmptyPayload(id: reference)

        guard Self.exportProducedPayload(at: stagedURL, isEmpty: isEmpty) else {
            // The same belt and braces the move's catch applies below.
            // Destinations are named after the payload id, so a file already
            // there *is* this payload and our export producing nothing is not
            // a degradation (#449).
            if Self.exportProducedPayload(at: destination, isEmpty: isEmpty) {
                // An earlier report may have left a cut one. A `.jpeg` may be
                // smaller because `-z` replaced it with its own result.
                if destination.pathExtension != "jpeg" {
                    reportIfCut(destination, reference: reference)
                }
                return relativeUrl.appendingPathComponent(resolvedName)
            }
            Logger.warning("Can't export payload with id \(reference)")
            faultCollector.record(.payloadExportFailed, "payload id \(reference)")
            return nil
        }
        // Not the file at the destination: with `-z`, another attachment that
        // shares the payload may already have replaced that with a smaller image.
        reportIfCut(stagedURL, reference: reference)

        do {
            // `rename(2)` replaces whatever file is there in one step, so a
            // second `xchtmlreport` over this bundle never finds the payload
            // missing. It cannot cross volumes, and `$TMPDIR` and the bundle
            // may be on different ones.
            if rename(stagedURL.path, destination.path) != 0 {
                try Self.copyIntoPlace(stagedURL, at: destination)
            }
            return relativeUrl.appendingPathComponent(resolvedName)
        } catch {
            // Belt and braces against any remaining source of contention (a
            // second `xchtmlreport` over the same bundle, for instance): if the
            // payload is sitting at the destination, it was exported, and this
            // move losing the race is not a degradation.
            if Self.exportProducedPayload(at: destination, isEmpty: isEmpty) {
                return relativeUrl.appendingPathComponent(resolvedName)
            }
            Logger
                .warning(
                    "Can't move item from \(stagedURL) to \(destination). \(error.localizedDescription)"
                )
            faultCollector.record(.payloadExportFailed, "payload id \(reference) (\(resolvedName))")
            return nil
        }
    }

    func createdExport(named fileName: String) -> Bool {
        bundleExports.created(fileName)
    }

    func exportPayloadData(reference: String) -> Data? {
        withStagedPayload(id: reference) { stagedURL in
            let isEmpty = isEmptyPayload(id: reference)
            guard Self.exportProducedPayload(at: stagedURL, isEmpty: isEmpty) else {
                Logger.warning("Can't export payload with id \(reference)")
                faultCollector.record(.payloadExportFailed, "payload id \(reference)")
                return nil
            }
            reportIfCut(stagedURL, reference: reference)
            do {
                return try Data(contentsOf: stagedURL)
            } catch {
                // An exported file we cannot read is a real failure, not a
                // format limitation — the same call the modern store already
                // makes (`ModernPayloadStore.exportPayloadData`). Without the
                // fault an inline render drops the attachment and still exits 0.
                Logger.warning("Can't get content of \(stagedURL). \(error.localizedDescription)")
                faultCollector.record(.payloadExportFailed, "payload id \(reference)")
                return nil
            }
        }
    }

    func exportLogs(reference: String, fileName: String) -> URL? {
        guard let text = runLogText(reference: reference) else {
            // `runLogText` already named the cause.
            return nil
        }
        let url = url.appendingPathComponent(fileName)
        let fileManager = FileManager.default
        do {
            try? fileManager.removeItem(at: url)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return relativeUrl.appendingPathComponent(fileName)
        } catch {
            Logger.warning("Can't write output to \(url). \(error.localizedDescription)")
            // A log that read but failed to write would otherwise ship a
            // report missing it and still exit 0.
            faultCollector.record(.logExportFailed, "log id \(reference)")
            return nil
        }
    }

    func exportLogsData(reference: String) -> Data? {
        runLogText(reference: reference)?.data(using: .utf8)
    }

    // MARK: Private

    /// The run log, formatted by the same code the modern backend formats
    /// its own document with, so one bundle exports one log whichever reader
    /// read it (#480).
    ///
    /// `--legacy` unconditionally: `ResultBackend.resolve()` only ever hands
    /// out this reader on a toolchain that offers the legacy commands, and on
    /// those `get` refuses to run without the flag. A toolchain that has
    /// dropped them fails here as a fault, which is the same thing every other
    /// XCResultKit call in this file would do.
    private func runLogText(reference: String) -> String? {
        do {
            return try runLogDocument(reference: reference).runLogSection.formatted()
        } catch {
            Logger.warning("Can't get logs with id \(reference). \(error.localizedDescription)")
            faultCollector.record(.logExportFailed, "log id \(reference)")
            return nil
        }
    }

    /// Only successes are cached: a failed read is retried by the next caller,
    /// which is the one that records the fault.
    private func runLogDocument(reference: String) throws -> LegacyRunLogDocument {
        runLogLock.lock()
        let cached = runLogs[reference]
        runLogLock.unlock()
        if let cached {
            return cached
        }
        let document = try toolClient.jsonUnversioned(
            ["get", "--legacy", "--id", reference, "--format", "json"],
            as: LegacyRunLogDocument.self
        )
        runLogLock.lock()
        runLogs[reference] = document
        runLogLock.unlock()
        return document
    }

    /// The same log, read for what it says about each suite. Rendering needs the
    /// document next, so it is kept, and the log costs one call all the same.
    private func suiteLog(reference: String) -> LegacySuiteLog? {
        guard let data = try? toolClient.runUnversioned(
            ["get", "--legacy", "--id", reference, "--format", "json"]
        ) else {
            return nil
        }
        if let document = try? JSONDecoder().decode(LegacyRunLogDocument.self, from: data) {
            runLogLock.lock()
            runLogs[reference] = document
            runLogLock.unlock()
        }
        return LegacySuiteLog(data)
    }
}
