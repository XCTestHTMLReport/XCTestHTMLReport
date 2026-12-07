//
//  ReportLinks.swift
//  XCTestHTMLReportCore
//

import Foundation

/// How a linked asset exported into a bundle is addressed from the report.
///
/// Linking mode writes payloads and the run log into the bundle and points the
/// report at them with a relative path. That path used to be the bundle's
/// name followed by the file name, which is only correct when `index.html`
/// sits in the bundle's parent directory — the default output directory. With
/// `-o` anywhere else every image and file link was broken (#538). The prefix
/// is now the bundle's path relative to the output directory, which is the
/// bundle's name exactly when the two are siblings, so a report written next
/// to its bundle keeps its bytes.
enum ReportLinks {
    /// The relative path, from `outputDirectory`, of `bundleURL`: the prefix
    /// every linked asset in that bundle is written under.
    ///
    /// Without an output directory there is nothing to be relative to, and
    /// the bundle's name is returned — the pre-#538 behaviour, which library
    /// callers and tests that never name an output directory still get.
    static func bundlePrefix(bundleURL: URL, outputDirectory: URL?) -> String {
        let bundleName = bundleURL.lastPathComponent
        guard let outputDirectory else {
            return bundleName
        }
        let bundleDirectory = bundleURL.deletingLastPathComponent()
        // Siblings are decided on resolved paths, so the same directory
        // spelled two ways (`/tmp` and `/private/tmp`) keeps the bare name and
        // the report keeps its bytes.
        if canonicalComponents(of: outputDirectory) == canonicalComponents(of: bundleDirectory) {
            return bundleName
        }
        // The traversal itself is computed on the paths as given. A browser
        // resolves `..` against the page's URL textually, without following
        // symlinks first, so a path computed between resolved directories
        // breaks when the output directory is reached through a symlink.
        // Joining these components textually onto the output path gives the
        // bundle's path as given, which the filesystem then resolves.
        let from = lexicalComponents(of: outputDirectory)
        let to = lexicalComponents(of: bundleDirectory)
        var shared = 0
        while shared < from.count, shared < to.count, from[shared] == to[shared] {
            shared += 1
        }
        let ascents = Array(repeating: "..", count: from.count - shared)
        return (ascents + to[shared...] + [bundleName]).joined(separator: "/")
    }

    /// Absolute path components with `.` and `..` removed textually, and
    /// symlinks left as they are.
    ///
    /// `standardized`, not `standardizedFileURL`: the latter is documented as
    /// resolving `..` through the filesystem where it can, which is exactly
    /// the resolution a browser does not do. `standardized` is RFC 3986's
    /// textual dot-segment removal, the same a browser applies to the link.
    private static func lexicalComponents(of url: URL) -> [String] {
        url.absoluteURL.standardized.pathComponents.filter { $0 != "/" }
    }

    /// Absolute, standardized, symlink-resolved path components, so that
    /// `/tmp/x` and `/private/tmp/x`, or `a/./b` and `a/b`, compare equal.
    private static func canonicalComponents(of url: URL) -> [String] {
        url.absoluteURL.standardizedFileURL.resolvingSymlinksInPath()
            .pathComponents
            .filter { $0 != "/" }
    }
}
