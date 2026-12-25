import ArgumentParser
import Foundation
import XCTestHTMLReportCore

struct JUnitOptions: ParsableArguments {
    @Flag(name: .shortAndLong, help: ArgumentHelp("Provide JUnit XML output"))
    var junitEnabled = false

    @Flag(
        name: .shortAndLong,
        help: ArgumentHelp(
            "Excludes the run destination information from the generated junit report"
        )
    )
    var excludeRunDestinationInfo = false
}

struct JsonOptions: ParsableArguments {
    @Flag(name: .customLong("json"), help: ArgumentHelp("Output result.json"))
    var jsonEnabled = false
}

struct HtmlOptions: ParsableArguments {
    @Option(
        name: .shortAndLong,
        parsing: .next,
        help: ArgumentHelp(
            "Output directory (created if missing), defaults to the first provided xcresult"
        ),
        completion: .directory
    )
    var output: String?

    @Flag(
        name: .shortAndLong,
        help: ArgumentHelp(
            "DEPRECATED: Delete this tool's own exports that the report does not link.\n"
                + "No longer shrinks the bundle, and will be removed in a later release."
        )
    )
    var deleteUnattachedFiles = false
}

struct SummaryOptions: ParsableArguments {
    @ArgumentParser.Argument(
        help: ArgumentHelp(stringLiteral: "Path to one or more .xcresult bundles"),
        completion: .file(extensions: ["xcresult"])
    )
    var results: [String] = []

    @available(*, deprecated, message: "Result bundle paths may be passed as arguments.")
    @Option(
        name: .shortAndLong,
        help: ArgumentHelp(
            "Path to a result bundle (allows multiple)\nDEPRECATED: Result bundle paths may be passed as arguments."
        )
    )
    var resultBundlePath: [String] = []

    var finalResults: [String] {
        results + resultBundlePath
    }

    @Flag(name: .customShort("z"), help: ArgumentHelp("Downsize image screenshots"))
    var downsizeImages = false

    @Option(
        name: .long,
        help: ArgumentHelp(
            "Downsize scale factor. A float between 0 and 1. No effect unless downsizeImages is enabled (-z)."
        )
    )
    var downsizeScaleFactor = 0.25

    @Option(help: ArgumentHelp("Render attachments inline or as linked assets"))
    var renderingMode: Summary.RenderingMode = .linking

    @Flag(name: .short, help: ArgumentHelp("Render attachments inline or as linked assets"))
    var inline = false

    var finalRenderingMode: Summary.RenderingMode {
        if renderingMode == .inline || inline {
            return .inline
        }
        return .linking
    }

    @Option(
        name: .long,
        help: ArgumentHelp(
            "Which result reader to use: auto, legacy, or modern. Defaults to $XCHR_RESULT_READER if set, else auto, which prefers the legacy reader while the toolchain supports it."
        )
    )
    var resultReader: ResultBackend = .fromEnvironment()
}

@main
struct XCTestHtmlReport: ParsableCommand {
    static var configuration = CommandConfiguration(
        commandName: "xchtmlreport",
        version: version,
        shouldDisplay: true
    )

    @Flag(name: .shortAndLong, help: ArgumentHelp("Provide additional logs"))
    var verbose = false

    @Flag(
        name: .long,
        help: ArgumentHelp(
            "Exit successfully even when the report is degraded (pre-3.0 behaviour)"
        )
    )
    var lenient = false

    @Flag(
        name: .long,
        help: ArgumentHelp(
            "Report progress on standard error even when it is not a terminal"
        )
    )
    var progress = false

    @Flag(name: .shortAndLong, help: ArgumentHelp("Suppress progress reporting"))
    var quiet = false

    @OptionGroup
    var htmlOptions: HtmlOptions

    @OptionGroup
    var junitOptions: JUnitOptions

    @OptionGroup
    var summaryOptions: SummaryOptions

    @OptionGroup
    var jsonOptions: JsonOptions

    private static func fileSizeDescription(of path: String) -> String {
        guard let size = try? FileManager.default
            .attributesOfItem(atPath: path)[.size] as? Int64
        else {
            return "size unknown"
        }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    /// `-d` used to shrink a bundle by deleting Xcode's own files, which left
    /// it unreadable (#220). It now deletes only this tool's stale exports, so
    /// anyone relying on it for size is told so on every run.
    static let deleteUnattachedFilesDeprecation =
        "-d/--delete-unattached-files is deprecated and will be removed in a later release. "
            + "It no longer shrinks the result bundle: it deletes only files this tool exported "
            + "that the report does not link, and leaves everything Xcode wrote in place."

    private func warnAboutDeprecatedFlags() {
        if htmlOptions.deleteUnattachedFiles {
            Logger.warning(Self.deleteUnattachedFilesDeprecation)
        }
    }

    /// Kept for the life of the process: a source stops when it is released.
    private static var signalSources: [DispatchSourceSignal] = []

    /// Has Ctrl-C and the other polite ways to stop the tool remove the
    /// exported attachments first (#565). The process then dies of the same
    /// signal, so the caller sees what it always did.
    private static func removeExportsWhenInterrupted() {
        for number in [SIGINT, SIGTERM, SIGHUP] {
            // An empty handler rather than `SIG_IGN`, which the `xcresulttool`
            // processes would inherit.
            let previous = signal(number) { _ in }
            // Ignored by whoever started the tool, as `nohup` does: keep it so.
            if unsafeBitCast(previous, to: Int.self) == unsafeBitCast(SIG_IGN, to: Int.self) {
                signal(number, SIG_IGN)
                continue
            }
            let source = DispatchSource.makeSignalSource(
                signal: number, queue: DispatchQueue(label: "com.xchtmlreport.interrupted")
            )
            source.setEventHandler {
                ExportDirectories.removeAll {
                    signal(number, SIG_DFL)
                    kill(getpid(), number)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    func run() throws {
        Self.removeExportsWhenInterrupted()
        Logger.verbose = verbose
        // git's rule (see `Logger.shouldShowProgress`): a redirected run stays
        // as silent as it was before this feature existed.
        Logger.progressEnabled = Logger.shouldShowProgress(
            isTerminal: isatty(STDERR_FILENO) == 1,
            forced: progress,
            quiet: quiet
        )
        warnAboutDeprecatedFlags()
        // Outer phase: every other phase nests inside it, so its elapsed time
        // is the whole run. Closed once the report has been written.
        Logger.beginPhase("Wrote report")

        guard let path = htmlOptions.output ?? summaryOptions.finalResults.first?
            .dropLastPathComponent()
        else {
            throw ExitCode(EXIT_FAILURE)
        }

        let indexPath = path.addPathComponent("index.html")

        Logger.substep("Writing report to \(path)")

        try createOutputDirectory(at: path)

        let faultCollector = FaultCollector()
        let summary = Summary(
            resultPaths: summaryOptions.finalResults,
            renderingMode: summaryOptions.finalRenderingMode,
            downsizeImagesEnabled: summaryOptions.downsizeImages,
            downsizeScaleFactor: summaryOptions.downsizeScaleFactor,
            faultCollector: faultCollector,
            backend: summaryOptions.resultReader,
            // Linked assets are addressed relative to this directory (#538).
            outputDirectory: path
        )

        Logger.step("Building HTML..")
        let html = summary.generatedHtmlReport()

        Logger.beginPhase("Writing report")
        do {
            try html.write(toFile: indexPath, atomically: false, encoding: .utf8)
        } catch {
            Logger.error("An error has occured while creating the report")
            throw error
        }
        Logger.endPhase()

        // Closes the phase opened at the top of `run()`. The size is what makes
        // the total meaningful: a slow run on a huge report is not the same
        // complaint as a slow run on a small one (#237).
        Logger.endPhase("Wrote \(indexPath) (\(Self.fileSizeDescription(of: indexPath)))")

        Logger.success("\nReport successfully created at \(indexPath)")

        if summaryOptions.finalRenderingMode == .linking, htmlOptions.deleteUnattachedFiles {
            Logger.substep("Deleting unattached files from result bundle")
            summary.deleteUnattachedFiles()
        }

        if junitOptions.junitEnabled {
            let junitXml = summary
                .generatedJunitReport(
                    includeRunDestinationInfo: !junitOptions
                        .excludeRunDestinationInfo
                )
            let junitPath = path.addPathComponent("report.junit")
            Logger.substep("Writing JUnit report to \(junitPath)")

            do {
                try junitXml.write(toFile: junitPath, atomically: false, encoding: .utf8)
                Logger.success("\nJUnit report successfully created at \(junitPath)")
            } catch {
                Logger.error("An error has occured while creating the JUnit report.")
                throw error
            }
        }

        if jsonOptions.jsonEnabled {
            let json = summary.generatedJsonReport()
            let jsonPath = path.addPathComponent("report.json")
            Logger.substep("Writing JSON report to \(jsonPath)")

            do {
                try json.write(toFile: jsonPath, atomically: false, encoding: .utf8)
                Logger.success("\nJSON report successfully created at \(jsonPath)")
            } catch {
                Logger.error("An error has occurred while creating the JSON report.")
                throw error
            }
        }

        summary.validate()
        let faults = summary.faults
        guard !faults.isEmpty else {
            return
        }

        Logger.warning("Report is degraded: \(faults.count) fault(s)")
        for fault in faults {
            Logger.warning("  \(fault.kind.rawValue): \(fault.detail)")
        }

        if lenient {
            Logger.warning("Continuing anyway because --lenient was passed")
            return
        }

        Logger.error("Exiting non-zero. Pass --lenient to ignore faults.")
        throw ExitCode(3)
    }

    /// Called up front, before any parsing, rendering or attachment exporting.
    ///
    /// Until #446 a missing output directory surfaced only at the final
    /// `write(toFile:)` — minutes in, as ArgumentParser's `The file
    /// "index.html" doesn't exist.`, which names the wrong file and arrives
    /// after the work is done (in linking mode, after payloads have already
    /// been exported into the bundle). Creating it is what every CLI this one
    /// sits next to does, and it is a no-op when the directory already exists,
    /// which is the overwhelmingly common case.
    ///
    /// A directory that genuinely cannot be created — no write permission on
    /// the parent, a file in the way — is a usage error, not a degraded
    /// report: `ValidationError` exits 64 like the tool's other usage errors
    /// rather than 3, which is reserved for collected faults.
    private func createOutputDirectory(at path: String) throws {
        do {
            try FileManager.default.createDirectory(
                atPath: path,
                withIntermediateDirectories: true
            )
        } catch {
            throw ValidationError(
                "Could not create output directory \(path): \(error.localizedDescription)"
            )
        }
    }

    func validate() throws {
        guard !summaryOptions.finalResults.isEmpty else {
            throw ValidationError("Bundles must be provided either by args or the -r option")
        }

        for result in summaryOptions.finalResults {
            guard FileManager.default.fileExists(atPath: result) else {
                throw ValidationError("Bundle \(result) not found")
            }
        }

        // An explicit `legacy` request the toolchain cannot honour is an
        // error, never a silent substitution with the modern reader.
        if case .legacyUnavailable = summaryOptions.resultReader.resolve() {
            throw ValidationError(
                "--result-reader legacy was requested, but this toolchain no longer "
                    + "provides the legacy xcresulttool commands."
            )
        }
    }
}

extension ResultBackend: ExpressibleByArgument {}

extension Summary.RenderingMode: ExpressibleByArgument {
    public init?(argument: String) {
        switch argument {
        case "inline":
            self = .inline
        default:
            self = .linking
        }
    }
}
