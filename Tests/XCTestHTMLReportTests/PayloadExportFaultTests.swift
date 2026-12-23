//
//  PayloadExportFaultTests.swift
//
//  The legacy provider's payload-export seam (#388). `FaultReportingTests`
//  covers the model-level post-conditions; these cover the call site that
//  decides whether an export happened at all.
//

import XCTest
@testable import XCTestHTMLReportCore

final class PayloadExportFaultTests: XCTestCase {
    /// A legacy provider over a bundle that does not exist, so every export
    /// fails.
    private func providerOverMissingBundle(_ collector: FaultCollector) -> ResultFile {
        ResultFile(
            url: URL(fileURLWithPath: NSTemporaryDirectory() + "/DoesNotExist.xcresult"),
            faultCollector: collector
        )
    }

    func testInlinePayloadExportFailureIsRecordedAsFault() {
        // `XCResultFile.exportPayload(id:)` hands back its temp path whether
        // or not the export ran, so the old `guard let` never fired and this
        // path returned nil having recorded nothing: an inline render dropped
        // the attachment and still exited 0 (#388).
        let collector = FaultCollector()
        let file = providerOverMissingBundle(collector)

        XCTAssertNil(file.exportPayloadData(reference: "0~bogus"))
        XCTAssertEqual(
            collector.faults.map(\.kind), [.payloadExportFailed],
            "A payload export that produced no bytes must be recorded as degradation"
        )
    }

    func testLinkingPayloadExportFailureIsRecordedOnce() {
        let collector = FaultCollector()
        let file = providerOverMissingBundle(collector)

        XCTAssertNil(file.exportPayload(reference: "0~bogus", fileName: "bogus.png"))
        XCTAssertEqual(
            collector.faults.map(\.kind), [.payloadExportFailed],
            "One failed export is one fault, whichever check catches it"
        )
    }

    func testExportedPayloadIsOnlyAcceptedWhenItHasBytes() throws {
        // The live replacement for the dead nil-guard: an export that produced
        // nothing leaves either no file or an empty one.
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchr-export-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }

        let empty = directory.appendingPathComponent("empty")
        let populated = directory.appendingPathComponent("populated")
        let folder = directory.appendingPathComponent("folder")
        try Data().write(to: empty)
        try Data("payload".utf8).write(to: populated)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        XCTAssertFalse(
            ResultFile.exportProducedPayload(at: directory.appendingPathComponent("missing"))
        )
        XCTAssertFalse(ResultFile.exportProducedPayload(at: empty))
        // A directory reports a nonzero size of its own, so rejecting it takes
        // more than the size test.
        XCTAssertFalse(ResultFile.exportProducedPayload(at: folder))
        XCTAssertTrue(ResultFile.exportProducedPayload(at: populated))
    }

    func testInlineExportDoesNotLeaveItsTempFileBehind() throws {
        // Unlike the linking export this one never moves the staged file away,
        // so left in place every inline export would leak a full copy.
        let url = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "TestResults", withExtension: "xcresult")
        )
        let collector = FaultCollector()
        let file = ResultFile(url: url, faultCollector: collector)
        let parsed = try XCTUnwrap(LegacyResultReader(file: file).read())
        let reference = try XCTUnwrap(
            Self.firstPayloadReference(in: parsed),
            "Fixture is expected to carry at least one attachment payload"
        )

        XCTAssertNotNil(file.exportPayloadData(reference: reference))

        XCTAssertEqual(
            try Self.stagingDirectories(), [],
            "The inline export must not leave its staging directory behind"
        )
        // Where every export of an id was staged before #547.
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: URL(fileURLWithPath: NSTemporaryDirectory())
                    .appendingPathComponent(reference).path
            ),
            "The inline export must not leave its temp file behind"
        )
        XCTAssertEqual(collector.faults, [], "A payload that exported is not degradation")
    }

    /// #547: every export of an id used to be staged at
    /// `NSTemporaryDirectory()/<id>`, and ids are content-addressed, so two
    /// runs over one attachment consumed each other's file and one exited 3.
    /// The per-id lock lives in the provider, so separate providers contend
    /// exactly as separate processes do.
    func testProvidersExportingTheSamePayloadAtOnceDoNotCollide() throws {
        let url = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "TestResults", withExtension: "xcresult")
        )
        let parsed = try XCTUnwrap(
            LegacyResultReader(file: ResultFile(url: url, faultCollector: FaultCollector())).read()
        )
        let reference = try XCTUnwrap(Self.firstPayloadReference(in: parsed))

        let collector = FaultCollector()
        let providers = (0 ..< 6).map { _ in ResultFile(url: url, faultCollector: collector) }
        let expected = try XCTUnwrap(providers[0].exportPayloadData(reference: reference))

        let lock = NSLock()
        var mismatches = 0
        DispatchQueue.concurrentPerform(iterations: providers.count) { index in
            for _ in 0 ..< 5 where
                providers[index].exportPayloadData(reference: reference) != expected
            {
                lock.lock()
                mismatches += 1
                lock.unlock()
            }
        }

        XCTAssertEqual(mismatches, 0, "Every provider must read back the whole payload")
        XCTAssertEqual(collector.faults, [], "Sharing a payload id is not degradation")
    }

    /// #547, the other path two runs over one bundle share: the exported
    /// file's place in the bundle. Replacing it must never leave a moment with
    /// nothing there, or the other run finds its payload missing.
    func testReexportingALinkedPayloadNeverLeavesTheBundleWithoutIt() throws {
        let source = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "TestResults", withExtension: "xcresult")
        )
        // In the temporary directory, so staging and bundle share a volume:
        // only there can the replacement be atomic.
        let bundle = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchr-relink-\(UUID().uuidString).xcresult")
        addTeardownBlock { try? FileManager.default.removeItem(at: bundle) }
        try FileManager.default.copyItem(at: source, to: bundle)

        let collector = FaultCollector()
        let providers = (0 ..< 4).map { _ in ResultFile(url: bundle, faultCollector: collector) }
        let parsed = try XCTUnwrap(LegacyResultReader(file: providers[0]).read())
        let reference = try XCTUnwrap(Self.firstPayloadReference(in: parsed))
        XCTAssertNotNil(providers[0].exportPayload(reference: reference, fileName: "linked"))

        let exporters = DispatchGroup()
        for provider in providers {
            DispatchQueue.global().async(group: exporters) {
                for _ in 0 ..< 10 {
                    _ = provider.exportPayload(reference: reference, fileName: "linked")
                }
            }
        }
        let destination = bundle.appendingPathComponent("linked").path
        var absences = 0
        while exporters.wait(timeout: .now()) == .timedOut {
            if access(destination, F_OK) != 0 {
                absences += 1
            }
        }

        XCTAssertEqual(absences, 0, "The payload must stay in place while it is replaced")
        XCTAssertEqual(collector.faults, [], "Replacing a payload is not degradation")
    }

    /// #547: nothing staged outlives the run, on the clean path or on the one
    /// that exits 3. Run through the CLI because cleaning up in `deinit` looks
    /// right in process and is not: the tool exits without running it.
    func testRunLeavesNoStagingDirectoryWhetherOrNotItSucceeds() throws {
        let source = try XCTUnwrap(
            Bundle.testBundle.url(forResource: "TestResults", withExtension: "xcresult")
        )
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("xchr-staging-\(UUID().uuidString)")
        let bundle = scratch.appendingPathComponent("TestResults.xcresult")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: scratch) }
        try FileManager.default.copyItem(at: source, to: bundle)

        for mode in ["linking", "inline"] {
            let run = try legacyRun(over: bundle, renderingMode: mode)
            XCTAssertEqual(run.status, 0, "\(mode): a readable bundle exits 0")
            XCTAssertEqual(try Self.stagingDirectories(of: run.pid), [], mode)
        }

        // Take one payload's bytes out of the bundle: everything else still
        // exports, and that one attachment is a fault.
        let parsed = try XCTUnwrap(
            LegacyResultReader(file: ResultFile(url: bundle, faultCollector: FaultCollector()))
                .read()
        )
        let reference = try XCTUnwrap(Self.firstPayloadReference(in: parsed))
        try FileManager.default.removeItem(
            at: bundle.appendingPathComponent("Data/data.\(reference)")
        )

        let failed = try legacyRun(over: bundle, renderingMode: "inline")
        XCTAssertEqual(failed.status, 3, "A payload that cannot be exported is a fault")
        XCTAssertEqual(try Self.stagingDirectories(of: failed.pid), [])
    }

    /// Runs the tool to completion and says which process it was, which
    /// `xchtmlreportCmd` does not.
    private func legacyRun(
        over bundle: URL, renderingMode: String
    ) throws -> (status: Int32, pid: Int32) {
        let process = Process()
        process.executableURL = productsDirectory.appendingPathComponent("xchtmlreport")
        process.arguments = [
            "--result-reader", "legacy", "--rendering-mode", renderingMode, bundle.path,
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return (process.terminationStatus, process.processIdentifier)
    }

    /// Names of the staging directories `pid` has in the temporary directory.
    /// By process, so another run on this machine cannot show up here.
    private static func stagingDirectories(
        of pid: Int32 = ProcessInfo.processInfo.processIdentifier
    ) throws -> Set<String> {
        try Set(
            FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory())
                .filter { $0.hasPrefix("xchtmlreport-export-\(pid)-") }
        )
    }

    private static func firstPayloadReference(in result: ParsedResult) -> String? {
        func search(activities: [ParsedActivity]) -> String? {
            for activity in activities {
                if let reference = activity.attachments.compactMap(\.payloadReference).first {
                    return reference
                }
                if let nested = search(activities: activity.subActivities) {
                    return nested
                }
            }
            return nil
        }
        func search(nodes: [ParsedNode]) -> String? {
            for node in nodes {
                switch node {
                case let .group(group):
                    if let found = search(nodes: group.children) {
                        return found
                    }
                case let .testCase(testCase):
                    for iteration in testCase.iterations {
                        if let found = search(activities: iteration.activities) {
                            return found
                        }
                    }
                }
            }
            return nil
        }
        return result.runs
            .flatMap(\.testables)
            .flatMap(\.groups)
            .lazy
            .compactMap { search(nodes: $0.children) }
            .first
    }
}
