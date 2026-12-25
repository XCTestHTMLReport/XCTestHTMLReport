//
//  ExportDirectories.swift
//  XCTestHTMLReportCore
//
//  The temporary directories the modern reader exports attachments into. Each
//  holds a full copy of a bundle's attachments, so none may outlive the run
//  (#565). `Summary` removes each one as soon as its bundle has been read;
//  this keeps track of them for the one ending that never gets that far, a
//  signal.
//

import Foundation

public enum ExportDirectories {
    // MARK: Public

    /// Stops any export still running, removes every directory still in use,
    /// then calls `exit`, which must end the process.
    ///
    /// For a program that is being interrupted, and only for that: the reports
    /// being built lose the attachments they have not copied yet. The lock is
    /// never released, so no other thread can start again between the removal
    /// and the end of the process.
    public static func removeAll(thenExit exit: () -> Void) {
        lock.lock()
        // `xcresulttool` makes its output directory if it is missing, so one
        // that outlived us would put back what is removed here.
        for export in exports where export.isRunning {
            kill(export.processIdentifier, SIGKILL)
            export.waitUntilExit()
        }
        for directory in directories {
            try? FileManager.default.removeItem(at: directory)
        }
        exit()
    }

    // MARK: Internal

    /// The process id in the name says whose directory it is; the UUID makes
    /// it unique.
    static func create() throws -> URL {
        let processID = ProcessInfo.processInfo.processIdentifier
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchtmlreport-attachments-\(processID)-\(UUID().uuidString)")
        lock.lock()
        defer { lock.unlock() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directories.insert(directory)
        return directory
    }

    static func remove(_ directory: URL) {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: directory)
        directories.remove(directory)
    }

    /// Launches a process that writes into one of the directories.
    ///
    /// Under the lock, so an interruption finds it either running or never
    /// started.
    static func launch(_ export: Process) throws {
        lock.lock()
        defer { lock.unlock() }
        try export.run()
        exports.removeAll { !$0.isRunning }
        exports.append(export)
    }

    // MARK: Private

    private static let lock = NSLock()
    private static var directories: Set<URL> = []
    private static var exports: [Process] = []
}
