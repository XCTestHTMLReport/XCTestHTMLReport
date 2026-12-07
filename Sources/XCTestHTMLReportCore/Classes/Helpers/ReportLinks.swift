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
        // The output side is taken as given. A browser resolves `..` against
        // the page's URL textually, without following symlinks first, so a
        // path computed from the resolved output directory breaks when that
        // directory is reached through a symlink.
        let from = lexicalComponents(of: outputDirectory)
        let to = bundleComponents(of: bundleDirectory)
        var shared = 0
        while shared < from.count, shared < to.count, from[shared] == to[shared] {
            shared += 1
        }
        let ascents = Array(repeating: "..", count: from.count - shared)
        return (ascents + to[shared...] + [bundleName]).joined(separator: "/")
    }

    /// The bundle directory's components, spelled so that joining them
    /// textually onto the output path names the directory the readers
    /// actually export into.
    ///
    /// The readers hand the path to the filesystem as given, and the
    /// filesystem resolves `..` *after* following a symlink before it:
    /// `/w/alias/../inputs` is `/w/deep/a/inputs` when `alias` links to
    /// `/w/deep/a/b`, not the `/w/inputs` textual removal gives. So the path
    /// as given is used only when its textual form resolves to the same
    /// directory; otherwise the fully resolved path is, which is longer but
    /// right.
    private static func bundleComponents(of directory: URL) -> [String] {
        let lexical = lexicalComponents(of: directory)
        let lexicalPath = "/" + lexical.joined(separator: "/")
        guard let real = realPath(directory.path), realPath(lexicalPath) != real else {
            return lexical
        }
        return real.split(separator: "/").map(String.init)
    }

    /// `realpath(3)`: the path the filesystem itself reaches, with symlinks
    /// followed in order and `..` applied after them. Nil when the path does
    /// not exist.
    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else {
            return nil
        }
        defer { free(resolved) }
        return String(cString: resolved)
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

    /// The filesystem's own spelling of a directory, so that `/tmp/x` and
    /// `/private/tmp/x`, or `a/./b` and `a/b`, compare equal. Falls back to
    /// Foundation's resolution for a path that does not exist.
    private static func canonicalComponents(of url: URL) -> [String] {
        if let real = realPath(url.absoluteURL.path) {
            return real.split(separator: "/").map(String.init)
        }
        return url.absoluteURL.standardizedFileURL.resolvingSymlinksInPath()
            .pathComponents
            .filter { $0 != "/" }
    }
}
