//
//  BundleExports.swift
//  XCTestHTMLReportCore
//

import Foundation

/// Tells the files one run exported into a bundle from those it found there,
/// which an earlier report may link. `-z` may delete only the former (#628).
///
/// A file is looked for right before the run first exports it, not once at the
/// start: that also spares what another run exported before then. If that was
/// an overlapping or interrupted `-z` run, nobody deletes the original.
///
/// It does not spare what another run exports later. Attachments can share a
/// payload, so until this run has handled the last of them, it may delete a
/// file that a run without `-z` has put back and linked. Looking again before
/// every export is no way out: attachments are built concurrently, so this run
/// would take its own files for another's and leave them behind.
final class BundleExports {
    /// Whether each file was there when this run first exported it. Later
    /// exports do not change the answer: attachments share payloads, and by
    /// then the file may be this run's own.
    private var foundInBundle: [String: Bool] = [:]
    private let lock = NSLock()

    /// Call before every export, while `destination` is still untouched by it.
    func willExport(to destination: URL) {
        lock.lock()
        defer { lock.unlock() }
        let name = destination.lastPathComponent
        if foundInBundle[name] == nil {
            foundInBundle[name] = FileManager.default.fileExists(atPath: destination.path)
        }
    }

    /// False for a file this run never exported.
    func created(_ fileName: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return foundInBundle[fileName] == false
    }
}
