import XCTest

final class BasketTests: ShopTestCase {
    func testAddTwoProducts() {
        openShop()
        add("Apples")
        add("Coffee")
        openBasket()
        checkTotal("$21.00", "$4.00 + $12.00 + $5.00 delivery")
        takePicture("Basket with two products")
    }

    func testRemoveProduct() {
        openShop()
        add("Bread")
        add("Honey")
        openBasket()
        step("Remove Bread") { tap(app.buttons["Remove Bread"]) }
        checkTotal("$13.00", "Only the honey and the delivery are left to pay")
    }

    /// Fails on purpose, and for a real reason: see `Basket.use(code:)`.
    func testDiscountCodeCountsOnlyOnce() {
        openShop()
        add("Coffee")
        add("Olive oil")
        openBasket()
        step("Use the code SAVE10") {
            type("SAVE10", into: "Code")
            tap(app.buttons["Use code"])
        }
        checkTotal("$27.00", "SAVE10 takes 10% off $30.00")
        step("Use the code SAVE10 again") { tap(app.buttons["Use code"]) }
        takePicture("Basket after using SAVE10 twice")
        checkTotal("$27.00", "SAVE10 was used twice and took 10% off twice")
    }
}
