import XCTest

final class CheckoutTests: ShopTestCase {
    func testOrderNeedsAddress() {
        openShop()
        add("Honey")
        openBasket()
        let order = app.buttons["Place order"]
        step("Check that ordering is not possible yet") { XCTAssertFalse(order.isEnabled) }
        step("Enter an address") { type("1 Example Street", into: "Street and number") }
        step("Check that ordering is possible now") { XCTAssertTrue(order.isEnabled) }
    }

    /// Fails the first time and passes when it is run again, on purpose: see
    /// `ShopServer.slowEveryOtherOrder`.
    func testPlaceOrder() {
        app.launchEnvironment["DEMO_SLOW_EVERY_OTHER_ORDER"] = "1"
        openShop()
        add("Tomatoes")
        openBasket()
        step("Enter an address") { type("1 Example Street\n", into: "Street and number") }
        step("Place the order") { tap(app.buttons["Place order"]) }
        step("Wait for the thank-you page") {
            XCTAssertTrue(
                app.staticTexts["Thank you!"].waitForExistence(timeout: 6),
                "The shop did not confirm the order within 6 seconds"
            )
        }
        takePicture("Thank-you page")
    }
}
