import SwiftUI

/// A made-up grocery shop. Its only job is to give the demo report something
/// worth looking at: see `DemoApp/README.md`.
@main
struct ShopApp: App {
    @StateObject private var basket = Basket()

    /// Moving pictures are most of a recording's size, and the report carries
    /// the recordings inside the page.
    init() {
        UIView.setAnimationsEnabled(false)
    }

    var body: some Scene {
        WindowGroup {
            ProductList()
                .environmentObject(basket)
                .tint(.green)
        }
    }
}
