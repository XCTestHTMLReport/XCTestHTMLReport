//
//  TestLaunch.swift
//  XCTestHTMLReportCore
//
//  What the action log says about how a test target was launched (#682).
//

import Foundation

/// One launch of a test target, from the environment Xcode lists in the action
/// log. Both formats have the same text.
struct TestLaunch: Equatable {
    /// The name of the test bundle without its extension.
    let target: String
    let deviceIdentifier: String?
    /// Whether the tests ran as Mac Catalyst for certain. `false` only means that
    /// the log does not say so.
    ///
    /// The device and the SDK are the same as for macOS. But `xctest`, which runs
    /// the tests that have no host app, is a macOS program, and Xcode makes `dyld`
    /// run it as Catalyst: 6 is `PLATFORM_MACCATALYST` in `mach-o/loader.h`. A host
    /// app is built for Catalyst and needs no such thing. Then only the build folder
    /// differs, which a project can name as it likes, so it proves nothing.
    let isMacCatalyst: Bool

    /// - Parameter commandDetails: Lists the launch arguments, if there are any,
    ///   and then the environment, one variable per line.
    /// - Returns: `nil` if this is not the launch of a test target.
    init?(commandDetails: String) {
        let environment = commandDetails.components(separatedBy: "\n")
            .drop { $0 != "Environment variables:" }
        func value(of variable: String) -> String? {
            environment.first { $0.hasPrefix("\(variable)=") }
                .map { String($0.dropFirst(variable.count + 1)) }
        }
        guard let path = value(of: "XCTestBundlePath"), !path.isEmpty else {
            return nil
        }
        target = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        deviceIdentifier = value(of: "RUN_DESTINATION_DEVICE_UDID")
        isMacCatalyst = value(of: "DYLD_FORCE_PLATFORM") == "6"
    }
}
