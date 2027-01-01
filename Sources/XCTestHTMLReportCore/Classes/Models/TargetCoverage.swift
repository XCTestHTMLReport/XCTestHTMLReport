//
//  TargetCoverage.swift
//  XCTestHTMLReportCore
//
//  Code coverage as the summary shows it (#313): one number per target. There is
//  no total. Xcode's counts the test targets too, and a test target covers itself.
//

import Foundation

/// How much of one target the tests ran.
struct TargetCoverage: Equatable {
    /// As Xcode wrote it, so untrusted text.
    let name: String
    let coveredLines: Int
    let executableLines: Int
    /// The target is a test bundle. Its own code runs because it is the test, so
    /// its number says little about what is tested, and the report marks it.
    let isTestTarget: Bool

    /// `63.2%`, or `nil` for a target without a line that could run: that is no
    /// 0%, though `xccov` writes it as one. Xcode 27 lists package products so.
    ///
    /// Rounded, but 0% and 100% are kept for none and all of the lines.
    var percentage: String? {
        guard executableLines > 0 else {
            return nil
        }
        var value = 100 * Double(coveredLines) / Double(executableLines)
        if coveredLines > 0, coveredLines < executableLines {
            value = min(max(value, 0.1), 99.9)
        }
        return String(format: "%.1f%%", value)
    }
}

/// The coverage of one result bundle.
struct BundleCoverage: Equatable {
    /// Names the bundle if the report has more than one, and is empty otherwise.
    /// Their numbers stay apart: an average would be wrong, and what `xccov`
    /// prints does not say which lines two bundles both ran.
    let title: String
    /// Test targets last, each part by name.
    let targets: [TargetCoverage]

    init(title: String, targets: [TargetCoverage]) {
        self.title = title
        self.targets = targets.sorted {
            guard $0.isTestTarget == $1.isTestTarget else {
                return $1.isTestTarget
            }
            // As numbers, so that `Feature2` comes before `Feature10`. Two targets
            // of one name keep an order too, whatever order `xccov` has.
            let order = $0.name.compare($1.name, options: .numeric)
            return order == .orderedSame
                ? ($0.executableLines, $0.coveredLines) < ($1.executableLines, $1.coveredLines)
                : order == .orderedAscending
        }
    }

    /// The `title` of each bundle, in argument order. It has the position in it if
    /// two bundles have the same name. `nil` for a path that was given before,
    /// whose coverage is then not shown twice.
    static func titles(for paths: [String]) -> [String?] {
        let urls = paths.map { URL(fileURLWithPath: $0).standardizedFileURL }
        let names = Set(urls).map { $0.deletingPathExtension().lastPathComponent }
        var seen = Set<URL>()
        return urls.enumerated().map { index, url in
            guard seen.insert(url).inserted else {
                return nil
            }
            guard names.count > 1 else {
                return ""
            }
            let name = url.deletingPathExtension().lastPathComponent
            let isShared = names.filter { $0 == name }.count > 1
            return isShared ? "\(name) (bundle \(index + 1))" : name
        }
    }
}
