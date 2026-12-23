//
//  PayloadCopyTests.swift
//
//  How a linked payload reaches a bundle that is on another volume than the
//  temporary directory, where `rename(2)` cannot take it (#547). These call
//  the copy directly, because one volume is all a test can count on;
//  `PayloadExportFaultTests` covers the export around it.
//

import XCTest
@testable import XCTestHTMLReportCore

final class PayloadCopyTests: XCTestCase {
    /// Another run may read the payload at any moment, so readers check the
    /// whole contents: half a copy is as bad as none.
    func testCopyingAPayloadIntoPlaceNeverExposesAMissingOrPartialFile() throws {
        let scratch = try makeScratchDirectory()
        let bundle = scratch.appendingPathComponent("bundle")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let destination = bundle.appendingPathComponent("0~payload.bin")
        let payload = Data(repeating: 7, count: 4000000)
        try payload.write(to: destination)

        let lock = NSLock()
        var failures: [String] = []
        let writers = DispatchGroup()
        for writer in 0 ..< 3 {
            DispatchQueue.global().async(group: writers) {
                for round in 0 ..< 20 {
                    let staged = scratch.appendingPathComponent("staged-\(writer)-\(round)")
                    do {
                        try payload.write(to: staged)
                        try ResultFile.copyIntoPlace(staged, at: destination)
                    } catch {
                        lock.lock()
                        failures.append("\(error)")
                        lock.unlock()
                    }
                }
            }
        }
        var badReads = 0
        while writers.wait(timeout: .now()) == .timedOut {
            if (try? Data(contentsOf: destination)) != payload {
                badReads += 1
            }
        }

        XCTAssertEqual(badReads, 0, "A reader must always find the whole payload")
        XCTAssertEqual(failures, [], "Losing the race to another run is not a failure")
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: bundle.path),
            [destination.lastPathComponent],
            "No temporary copy may be left in the bundle"
        )
    }

    /// A directory is no payload of ours, and `rename(2)` will not replace one.
    func testCopyingAPayloadIntoPlaceReplacesADirectory() throws {
        let scratch = try makeScratchDirectory()
        let staged = scratch.appendingPathComponent("staged")
        try Data("payload".utf8).write(to: staged)
        let destination = scratch.appendingPathComponent("destination")
        try FileManager.default.createDirectory(
            at: destination.appendingPathComponent("nested"), withIntermediateDirectories: true
        )

        try ResultFile.copyIntoPlace(staged, at: destination)

        XCTAssertEqual(try Data(contentsOf: destination), Data("payload".utf8))
    }

    /// When the bundle cannot be written, a payload an earlier run exported is
    /// kept, and nothing is left beside it.
    func testCopyingAPayloadIntoAReadOnlyBundleThrowsAndKeepsWhatIsThere() throws {
        try XCTSkipIf(getuid() == 0, "root bypasses directory permissions")
        let scratch = try makeScratchDirectory()
        let staged = scratch.appendingPathComponent("staged")
        try Data("new".utf8).write(to: staged)
        let bundle = scratch.appendingPathComponent("bundle")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let destination = bundle.appendingPathComponent("0~payload")
        try Data("old".utf8).write(to: destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: bundle.path)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: bundle.path
            )
        }

        XCTAssertThrowsError(try ResultFile.copyIntoPlace(staged, at: destination))
        XCTAssertEqual(try Data(contentsOf: destination), Data("old".utf8))
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: bundle.path), ["0~payload"]
        )
    }

    private func makeScratchDirectory() throws -> URL {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchr-payload-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: scratch) }
        return scratch
    }
}
