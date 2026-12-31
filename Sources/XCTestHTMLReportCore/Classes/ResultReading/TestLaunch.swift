//
//  TestLaunch.swift
//  XCTestHTMLReportCore
//
//  What the action log says about how a test target was launched (#682).
//

import Foundation

/// What tests on a Mac ran as. Xcode gives both the same device and SDK.
public enum MacPlatform: Hashable {
    case macOS
    case macCatalyst

    /// What one test action ran as, or `nil` if its launches do not say, or
    /// contradict each other. One target that says so is enough, as an action has
    /// one destination.
    init?(ofActionWith launches: [TestLaunch]) {
        let known = Set(launches.compactMap(\.platform))
        guard known.count == 1, let platform = known.first else {
            return nil
        }
        self = platform
    }
}

/// One launch of a test target, from the environment Xcode lists in the action
/// log. Both formats have the same text.
struct TestLaunch: Equatable {
    /// The name of the test bundle without its extension.
    let target: String
    let deviceIdentifier: String?
    /// What the target ran as, if known. Not in the text of the launch: see
    /// `LogSection.launches`.
    var architecture: String?
    /// What the tests ran as, or `nil` if the log does not say.
    ///
    /// Tests without a host app are run by `xctest`, a macOS program, and Xcode
    /// makes `dyld` run it as Catalyst: 6 is `PLATFORM_MACCATALYST` in
    /// `mach-o/loader.h`. So without that variable, they ran as macOS.
    ///
    /// A host app is built for Catalyst and needs no such thing, and the variable
    /// has no effect if a user sets it. Then only the build folder differs, which a
    /// project can name as it likes, so it proves nothing.
    let platform: MacPlatform?

    /// - Parameter commandDetails: Lists the launch arguments, if there are any,
    ///   and then the environment, one variable per line. A value with a line feed
    ///   is not marked as such, so its next line can look like a variable.
    /// - Returns: `nil` if this is not the launch of a test target.
    init?(commandDetails: String) {
        let environment = commandDetails.components(separatedBy: "\n")
            .drop { $0 != "Environment variables:" }
        func values(of variable: String) -> [String] {
            environment.filter { $0.hasPrefix("\(variable)=") }
                .map { String($0.dropFirst(variable.count + 1)) }
        }
        guard let path = values(of: "XCTestBundlePath").first, !path.isEmpty else {
            return nil
        }
        target = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        deviceIdentifier = values(of: "RUN_DESTINATION_DEVICE_UDID").first

        // The path is relative to the host app, or to the runner of UI tests.
        let hasNoHost = path.hasPrefix("/") && values(of: "XCInjectBundleInto").isEmpty
        let isOnMac = values(of: "RUN_DESTINATION_DEVICE_PLATFORM_IDENTIFIER")
            == ["com.apple.platform.macosx"]
        switch (hasNoHost && isOnMac, values(of: "DYLD_FORCE_PLATFORM")) {
        case (true, []): platform = .macOS
        case (true, ["6"]): platform = .macCatalyst
        default: platform = nil
        }
    }
}
