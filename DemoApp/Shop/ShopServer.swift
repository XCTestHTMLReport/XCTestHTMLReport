import Foundation

/// Stands in for a server. Nothing here uses the network.
enum ShopServer {
    /// Set by `CheckoutTests.testPlaceOrder`: every other order is answered
    /// slowly, starting with the first. The test gives up on the slow one, and
    /// its retry passes, which is how a flaky test looks in a report.
    static let slowEveryOtherOrder = "DEMO_SLOW_EVERY_OTHER_ORDER"

    static func placeOrder() async {
        var seconds: UInt64 = 1
        if ProcessInfo.processInfo.environment[slowEveryOtherOrder] != nil {
            let defaults = UserDefaults.standard
            let lastWasSlow = defaults.bool(forKey: slowEveryOtherOrder)
            defaults.set(!lastWasSlow, forKey: slowEveryOtherOrder)
            if !lastWasSlow {
                seconds = 120
            }
        }
        try? await Task.sleep(nanoseconds: seconds * 1000000000)
    }
}
