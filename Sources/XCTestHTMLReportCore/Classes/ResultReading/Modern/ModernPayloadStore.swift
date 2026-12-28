//
//  ModernPayloadStore.swift
//  XCTestHTMLReportCore
//
//  `xcresulttool export attachments` exports every attachment in the bundle in
//  a single call, naming each file after its attachment uuid and writing a
//  manifest alongside. That replaces the legacy one-subprocess-per-payload
//  export, and with it the per-id locking the legacy path needs: there is no
//  shared temp path to race on here. Only the one-shot export itself is
//  guarded, so concurrent parsing does not trigger it twice.
//

import Foundation

final class ModernPayloadStore: PayloadProviding {
    // MARK: Lifecycle

    /// Only a fallback for a store used on its own. The command-line tool ends
    /// without running it, so `Summary` calls `removeTemporaryFiles()` (#565).
    deinit {
        removeTemporaryFiles()
    }

    /// `linkPrefix` is the bundle's path as the report addresses it (see
    /// `ReportLinks`); nil means the bundle's name, which is right when the
    /// report is written next to the bundle.
    init(
        client: XCResultToolInvoking,
        bundleURL: URL,
        faultCollector: FaultCollector,
        linkPrefix: String? = nil
    ) {
        self.client = client
        self.faultCollector = faultCollector
        url = bundleURL
        relativeURL = URL(fileURLWithPath: linkPrefix ?? bundleURL.lastPathComponent)
    }

    // MARK: Internal

    /// The bundle directory — `PayloadProviding` exposes it so attachment
    /// downsizing can reconstruct absolute paths from relative ones.
    let url: URL

    /// The manifest name of the exported payload for an attachment uuid, or
    /// nil when the bundle exported nothing under that uuid. The reader uses
    /// it to type attachments whose own filename carries no extension.
    func exportedFileName(uuid: String) -> String? {
        ensureExported()
        lock.lock()
        defer { lock.unlock() }
        return fileNamesByUUID[uuid]
    }

    /// Which attempt of its test made an attachment, or nil if the manifest does
    /// not say.
    func repetitionNumber(uuid: String) -> Int? {
        ensureExported()
        lock.lock()
        defer { lock.unlock() }
        return repetitionNumbersByUUID[uuid]
    }

    /// Whether the bundle's attachments were exported and this one was not. That
    /// is so if Xcode left it out on purpose (#614), but also if its payload is
    /// missing from the bundle. A failed export left nothing out: it is a fault.
    func leftOut(uuid: String) -> Bool {
        ensureExported()
        lock.lock()
        defer { lock.unlock() }
        return exportDirectory != nil && fileNamesByUUID[uuid] == nil
    }

    /// What Xcode wrote about the issues of a test on one device, in one
    /// configuration and with one set of arguments: the content of each file it
    /// made up for one, in the order of the manifest. Empty if one is unreadable,
    /// because then it is not certain which issue the others are of.
    func issueDescriptions(of origin: IssueOrigin) -> [String] {
        ensureExported()
        lock.lock()
        defer { lock.unlock() }
        guard let directory = exportDirectory, let names = issueDescriptionFiles[origin] else {
            return []
        }
        let texts = names.compactMap {
            try? String(contentsOf: directory.appendingPathComponent($0), encoding: .utf8)
        }
        return texts.count == names.count ? texts : []
    }

    /// Notes the id of an attachment's payload. It tells an attachment without
    /// bytes from one that lost them, which are both exported as an empty file
    /// (#654). Call it before the attachment is asked for.
    func notePayloadID(_ id: String, uuid: String) {
        lock.lock()
        defer { lock.unlock() }
        payloadIDsByUUID[uuid] = id
    }

    func exportPayload(reference: String, fileName: String?) -> URL? {
        guard let source = sourceURL(for: reference) else {
            faultCollector.record(.payloadExportFailed, "attachment \(reference)")
            return nil
        }
        let resolved = fileName ?? source.lastPathComponent
        let destination = url.appendingPathComponent(resolved)
        bundleExports.willExport(to: destination)
        // Destinations are content-addressed (`ParsedAttachment.exportFileName`
        // names them by payload id), so a file already at the destination *is*
        // this payload and the export is idempotent: never remove, never
        // rewrite. The predecessor removed-then-copied, which under Xcode
        // 26.2's shared screen-recording display names raced concurrent
        // exports on one path and intermittently recorded a spurious
        // `.payloadExportFailed` (#449).
        if FileManager.default.fileExists(atPath: destination.path) {
            return relativeURL.appendingPathComponent(resolved)
        }
        do {
            // In one step: a plain copy to a bundle on another volume lets a
            // second run over it read half a file (#570).
            try ResultFile.copyIntoPlace(source, at: destination)
            return relativeURL.appendingPathComponent(resolved)
        } catch {
            // A concurrent writer of the same payload can still beat us to the
            // creation; its bytes are our bytes, so losing that race is
            // success, not degradation.
            if FileManager.default.fileExists(atPath: destination.path) {
                return relativeURL.appendingPathComponent(resolved)
            }
            Logger.warning("Can't copy \(source) to \(destination): \(error)")
            faultCollector.record(.payloadExportFailed, "attachment \(reference)")
            return nil
        }
    }

    func createdExport(named fileName: String) -> Bool {
        bundleExports.created(fileName)
    }

    func exportPayloadData(reference: String) -> Data? {
        guard let source = sourceURL(for: reference) else {
            faultCollector.record(.payloadExportFailed, "attachment \(reference)")
            return nil
        }
        do {
            return try Data(contentsOf: source)
        } catch {
            // An exported file we cannot read is a real failure, not a format
            // limitation, so it earns a fault rather than a silent nil.
            Logger.warning("Can't read exported attachment \(source): \(error)")
            faultCollector.record(.payloadExportFailed, "attachment \(reference)")
            return nil
        }
    }

    func exportLogs(reference: String, fileName: String) -> URL? {
        guard let text = logText(reference: reference) else {
            return nil
        }
        let destination = url.appendingPathComponent(fileName)
        do {
            try? FileManager.default.removeItem(at: destination)
            try text.write(to: destination, atomically: true, encoding: .utf8)
            return relativeURL.appendingPathComponent(fileName)
        } catch {
            // A log we read but could not write is a genuine failure. Without
            // the fault the report ships without it and still exits 0.
            Logger.warning("Can't write log to \(destination): \(error)")
            faultCollector.record(.logExportFailed, "log \(reference)")
            return nil
        }
    }

    func exportLogsData(reference: String) -> Data? {
        logText(reference: reference)?.data(using: .utf8)
    }

    /// Removes the bulk export: a full copy of every attachment in the bundle,
    /// screen recordings included. What the report links or embeds has been
    /// copied out of it by then. Asking for a payload afterwards is a fault.
    func removeTemporaryFiles() {
        lock.lock()
        defer { lock.unlock() }
        if let directory = exportDirectory {
            try? FileManager.default.removeItem(at: directory)
        }
        exportDirectory = nil
    }

    // MARK: Private

    /// The protocol, not the concrete client, so tests can fail the one-shot
    /// export on demand and prove the degradation is recorded — the same seam
    /// `ModernResultReader` already uses.
    private let client: XCResultToolInvoking
    private let relativeURL: URL
    private let faultCollector: FaultCollector
    private let bundleExports = BundleExports()

    private let lock = NSLock()
    private var exportDirectory: URL?
    private var fileNamesByUUID: [String: String] = [:]
    private var repetitionNumbersByUUID: [String: Int] = [:]
    private var issueDescriptionFiles: [IssueOrigin: [String]] = [:]
    private var payloadIDsByUUID: [String: String] = [:]
    private var exportAttempted = false

    /// The exported file of an attachment, or nil if there is none or it lost
    /// its bytes.
    private func sourceURL(for uuid: String) -> URL? {
        ensureExported()
        lock.lock()
        defer { lock.unlock() }
        guard let directory = exportDirectory, let name = fileNamesByUUID[uuid] else {
            return nil
        }
        let source = directory.appendingPathComponent(name)
        // Without an id nothing says which of the two an empty file is. The stored
        // file is looked at because `xcresulttool` takes an attached `.zst` file
        // for its own compression: one of an empty file is exported as nothing,
        // though its bytes are there. Of a cut one it exports no file at all.
        if let id = payloadIDsByUUID[uuid], !ParsedAttachment.isEmptyPayload(id: id),
           ResultFile.size(ofFileAt: source) == 0,
           ResultFile.storedSize(ofPayload: id, in: url) ?? 0 == 0
        {
            Logger.warning("The bundle lost the content of attachment \(uuid)")
            return nil
        }
        return source
    }

    private func ensureExported() {
        lock.lock()
        defer { lock.unlock() }
        guard !exportAttempted else {
            return
        }
        exportAttempted = true

        // One bulk export for the whole bundle, so this phase runs once no
        // matter how many attachments there are. It is also the phase most
        // likely to dominate a large run, which is why it reports its count.
        Logger.beginPhase("Exporting attachments")
        defer {
            let count = fileNamesByUUID.count
            Logger.endPhase("Exporting \(count) attachment\(count == 1 ? "" : "s")")
        }

        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchtmlreport-attachments-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true
            )
            _ = try client.run([
                "export", "attachments", "--output-path", directory.path,
            ])
            let manifestData = try Data(
                contentsOf: directory.appendingPathComponent("manifest.json")
            )
            let manifest = try JSONDecoder().decode(
                [AttachmentManifestEntry].self, from: manifestData
            )
            exportDirectory = directory
            for entry in manifest {
                for attachment in entry.attachments ?? [] {
                    guard let file = attachment.exportedFileName else {
                        continue
                    }
                    // Files are named "<attachment-uuid>.<ext>"; the uuid is
                    // the join key back to the activities document.
                    let uuid = (file as NSString).deletingPathExtension
                    fileNamesByUUID[uuid] = file
                    repetitionNumbersByUUID[uuid] = attachment.repetitionNumber
                    if attachment.timestamp == nil,
                       attachment.suggestedHumanReadableName
                       == ModernResultReader.issueDescriptionName
                    {
                        issueDescriptionFiles[
                            IssueOrigin(of: attachment, in: entry), default: []
                        ].append(file)
                    }
                }
            }
        } catch {
            Logger.warning("Can't export attachments: \(error)")
            faultCollector.record(.payloadExportFailed, "attachment export")
            // `exportDirectory` was never set, so `removeTemporaryFiles()` will
            // not clean the directory the failed export leaves behind — remove
            // it here or every failed run leaks it into NSTemporaryDirectory().
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func logText(reference: String) -> String? {
        do {
            let section = try client.json(
                ["get", "log", "--type", reference], as: LogSection.self
            )
            return section.runLogSection.formatted()
        } catch {
            Logger.warning("Can't get logs (\(reference)): \(error)")
            faultCollector.record(.logExportFailed, "log \(reference)")
            return nil
        }
    }
}
