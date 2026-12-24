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
        let from = canonicalComponents(of: outputDirectory)
        let to = canonicalComponents(of: bundleURL.deletingLastPathComponent())
        // Siblings link through the bare name, so the same directory spelled
        // two ways (`/tmp` and `/private/tmp`) keeps the report's bytes.
        if from == to {
            return bundleName
        }
        var shared = 0
        while shared < from.count, shared < to.count, from[shared] == to[shared] {
            shared += 1
        }
        let ascents = Array(repeating: "..", count: from.count - shared)
        return (ascents + to[shared...] + [bundleName]).joined(separator: "/")
    }

    /// Escapes the characters that would end or corrupt a relative URL's
    /// path: `%` (the escape character itself), `#` (starts a fragment), `?`
    /// (starts a query), `\` (read as `/`), control characters and a leading
    /// space (some are dropped), and a `:` before the first `/`, which would
    /// make what precedes it a URL scheme. Nothing else is touched — other
    /// spaces, quotes and non-ASCII work unescaped in `src` and `href`, and
    /// leaving them alone is what keeps a report of an ordinary bundle
    /// byte-identical. `/` is a separator, never part of a segment here, so it
    /// is left alone too.
    ///
    /// Applied once, to the whole link as it is rendered (`Attachment.source`),
    /// so the directories, the bundle's own name and the exported file's name
    /// are all covered. The prefix itself stays a plain path: the readers
    /// build file URLs from it.
    static func encodedPath(_ path: String) -> String {
        // Unicode scalars, not `Character`s: a `#` followed by a combining
        // mark is one grapheme cluster, which would never equal "#".
        var encoded = ""
        var isFirstSegment = true
        for scalar in path.unicodeScalars {
            let needsEscape: Bool
            switch scalar {
            case "%", "#", "?", "\\", "\u{0}" ... "\u{1F}": needsEscape = true
            case ":": needsEscape = isFirstSegment
            case " ": needsEscape = encoded.isEmpty
            default: needsEscape = false
            }
            if needsEscape {
                encoded += String(format: "%%%02X", scalar.value)
            } else {
                encoded.unicodeScalars.append(scalar)
            }
            isFirstSegment = isFirstSegment && scalar != "/"
        }
        return encoded
    }

    /// The directory as the filesystem itself spells it: `realpath(3)`, with
    /// every symlink followed in order and `..` applied after the symlink
    /// before it, exactly as the readers' exports and the CLI's `index.html`
    /// write land.
    ///
    /// Both sides are resolved, and the traversal computed between the real
    /// directories, for three reasons the review of #543 found:
    /// - `-o alias/../out` writes `index.html` where the filesystem goes, so a
    ///   link computed from the textual `out` misses.
    /// - `-o /tmp/x` with a bundle under `/private/tmp/x` shares no textual
    ///   prefix, and the link climbs to `/` — broken when opened through the
    ///   real path and after the two directories move together.
    /// - Real directories are what move together, so links between them are
    ///   the ones that survive a joint move.
    ///
    /// The cost: a report opened through a symlink to its output directory,
    /// whose target sits at a different depth, resolves `..` from the link's
    /// spelling and misses. Opened through its real path, it works.
    ///
    /// A path that does not exist (only possible from library callers and
    /// tests) falls back to textual standardization.
    private static func canonicalComponents(of url: URL) -> [String] {
        let path = url.absoluteURL.path
        if let resolved = realpath(path, nil) {
            defer { free(resolved) }
            return String(cString: resolved).split(separator: "/").map(String.init)
        }
        return url.absoluteURL.standardized.pathComponents.filter { $0 != "/" }
    }
}
