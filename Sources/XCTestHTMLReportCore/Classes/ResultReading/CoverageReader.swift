//
//  CoverageReader.swift
//  XCTestHTMLReportCore
//
//  Reads the coverage of each target with `xccov`. Neither result reader has it:
//  the modern commands of `xcresulttool` do not mention coverage, so this is the
//  same for both.
//

import Foundation

struct CoverageReader {
    enum Answer: Equatable {
        /// The bundle has no coverage, which is not a fault.
        case absent
        case targets([TargetCoverage])
        /// There may be coverage, but this is why it is not in the report.
        case failed(String)
    }

    /// `xccov` of the selected Xcode, or `nil` to have `xcrun` find it.
    var tool: URL? = Self.resolvedTool
    /// It takes under a second. This is only so that one that hangs does not
    /// take the report with it.
    var timeout: TimeInterval = 60

    /// Starts reading, so that it happens while the bundle's tests are read.
    func start(_ client: XCResultToolInvoking, bundle: URL) -> PendingCoverage {
        PendingCoverage { read(client, bundle: bundle) }
    }

    func read(_ client: XCResultToolInvoking, bundle: URL) -> Answer {
        guard Self.hasCoverage(client) != false else {
            return .absent
        }
        do {
            return try report(of: bundle)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: Private

    /// What `xccov` writes if a bundle has no coverage. The same from Xcode 26.6
    /// to 27.3, and its exit code is 1 for everything.
    private static let noCoverage = "No coverage data in result bundle"

    /// Beside `xcresulttool` in every Xcode, so no second `xcrun --find`.
    private static let resolvedTool: URL? = XCResultToolClient.resolvedTool.flatMap {
        let tool = $0.deletingLastPathComponent().appendingPathComponent("xccov")
        return FileManager.default.isExecutableFile(atPath: tool.path) ? tool : nil
    }

    /// Whether the bundle says that it has coverage, or `nil` if it cannot be
    /// asked. Most have none, and `xccov` takes about 0.75 seconds to say so where
    /// this takes 0.03. Once Xcode has no legacy commands, `xccov` is always asked.
    private static func hasCoverage(_ client: XCResultToolInvoking) -> Bool? {
        guard let record = try? client.jsonUnversioned(
            ["get", "--legacy", "--format", "json"], as: InvocationRecord.self
        ), let actions = record.actions?.values, !actions.isEmpty else {
            return nil
        }
        // Xcode 26 leaves the value out where Xcode 27 writes `false`.
        return actions.contains {
            $0.actionResult?.coverage?.hasCoverageData?.value == "true"
                || $0.actionResult?.coverage?.reportRef != nil
        }
    }

    private func report(of bundle: URL) throws -> Answer {
        // It leaves the report it read in the temporary directory.
        let own = TemporaryFolders.shared.makeChildDirectory("xccov")
        defer { (own?.folder).map(TemporaryFolders.shared.remove) }

        let process = Process()
        process.executableURL = tool ?? URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = (tool == nil ? ["xccov"] : [])
            + ["view", "--report", "--only-targets", "--json", bundle.path]
        if let own {
            process.environment = own.environment
        }
        if let lifeline = TemporaryFolders.shared.lifeline {
            process.standardInput = lifeline
        }
        let (out, err) = (Pipe(), Pipe())
        process.standardOutput = out
        process.standardError = err
        try process.run()

        let deadline = Date(timeIntervalSinceNow: timeout)
        let (output, errors) = (
            PipeDrain(out.fileHandleForReading), PipeDrain(err.fileHandleForReading)
        )
        guard let data = output.wait(until: deadline),
              let errorData = errors.wait(until: deadline),
              Self.waitForExit(of: process, until: deadline)
        else {
            Self.stop(process)
            return .failed("xccov did not finish within \(Int(timeout)) seconds")
        }
        guard process.terminationStatus == 0 else {
            let message = (String(data: errorData, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return message.contains(Self.noCoverage)
                ? .absent
                : .failed("xccov exited \(process.terminationStatus): \(message)")
        }
        guard let targets = try? JSONDecoder().decode([Target].self, from: data) else {
            return .failed("xccov printed something that is not a list of targets")
        }
        return targets.isEmpty ? .absent : .targets(targets.map(\.coverage))
    }

    private static func waitForExit(of process: Process, until deadline: Date) -> Bool {
        while process.isRunning {
            guard Date() < deadline else {
                return false
            }
            Thread.sleep(forTimeInterval: 0.005)
        }
        return true
    }

    private static func stop(_ process: Process) {
        process.terminate()
        if !waitForExit(of: process, until: Date(timeIntervalSinceNow: 1)) {
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
        }
    }
}

// MARK: - PendingCoverage

/// An answer of `CoverageReader` that is on its way. On a thread of its own, not
/// on GCD's, which the readers can use up: see `XCResultToolClient.execute`.
final class PendingCoverage {
    // MARK: Lifecycle

    init(_ read: @escaping () -> CoverageReader.Answer) {
        let thread = Thread { [self] in
            answer = read()
            done.signal()
        }
        thread.name = "coverage"
        thread.start()
    }

    // MARK: Internal

    /// Waits for the answer. To be called once.
    func wait() -> CoverageReader.Answer {
        done.wait()
        return answer
    }

    // MARK: Private

    private let done = DispatchSemaphore(value: 0)
    private var answer = CoverageReader.Answer.absent
}

// MARK: - Documents

/// An element of what `xccov view --report --only-targets --json` prints.
private struct Target: Decodable {
    let name: String
    let coveredLines: Int
    let executableLines: Int
    let buildProductPath: String?

    /// By the product, because targets are free to have any name. In
    /// `App.xctest/Contents/MacOS/App` it is not the last part of the path.
    var coverage: TargetCoverage {
        let product = (buildProductPath ?? "").split(separator: "/") + [Substring(name)]
        return TargetCoverage(
            name: name,
            coveredLines: coveredLines,
            executableLines: executableLines,
            isTestTarget: product.contains { $0.hasSuffix(".xctest") }
        )
    }
}

/// The part of the legacy invocation record that says whether there is coverage.
private struct InvocationRecord: Decodable {
    let actions: LegacyArray?
}

private struct LegacyArray: Decodable {
    enum CodingKeys: String, CodingKey { case values = "_values" }

    let values: [LegacyAction]
}

private struct LegacyAction: Decodable {
    let actionResult: LegacyActionResult?
}

private struct LegacyActionResult: Decodable {
    let coverage: LegacyCoverage?
}

private struct LegacyCoverage: Decodable {
    let hasCoverageData: LegacyValue?
    let reportRef: LegacyReference?
}

private struct LegacyValue: Decodable {
    enum CodingKeys: String, CodingKey { case value = "_value" }

    let value: String
}

private struct LegacyReference: Decodable {}
