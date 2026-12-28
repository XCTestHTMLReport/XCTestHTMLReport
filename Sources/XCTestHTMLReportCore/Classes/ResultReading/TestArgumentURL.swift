//
//  TestArgumentURL.swift
//  XCTestHTMLReportCore
//
//  Which argument of a test a run is of, from the URL Xcode gives the run.
//

import Foundation

/// The URL of one run of a test, read by the names of its parts:
/// `test://…/Suite/test(_:)?args=6b86b2…&disc=1&i=2`.
///
/// - `args` is Xcode's hash of the argument set.
/// - `disc` tells equal argument sets apart. The first has none.
/// - `i` is the number of the attempt. Only Xcode 27.3 and later write it, also
///   for a test without arguments (#684).
/// - `config` is the name of the test plan configuration, if there are several.
///   It comes first: `?config=A&args=6b86b2…&i=1`. Only Xcode 27.3 and later
///   write it too.
///
/// Only the first two say whose run it is. Any other part is ignored, since
/// what a newer Xcode adds must not make each attempt an argument of its own.
/// The configuration need not be read here: both formats keep them apart.
struct TestArgumentURL: Hashable {
    init(_ url: String) {
        let parts = url.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        test = String(parts[0])
        var values: [Substring: String] = [:]
        for item in parts.dropFirst().joined().split(separator: "&") {
            let pair = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if pair.count == 2 {
                values[pair[0]] = String(pair[1])
            }
        }
        arguments = values["args"]
        duplicate = values["disc"]
    }

    /// The part of the URL that names the test.
    let test: String

    /// Which of the equal argument sets it is, from 0.
    var duplicateNumber: Int {
        duplicate.flatMap(Int.init) ?? 0
    }

    /// The same for all attempts of one argument set, and different for every
    /// other set of the test. `nil` for a test that takes no arguments.
    var argumentsID: String? {
        arguments.map { $0 + (duplicate.map { "&disc=" + $0 } ?? "") }
    }

    // MARK: Private

    private let arguments: String?
    private let duplicate: String?
}
