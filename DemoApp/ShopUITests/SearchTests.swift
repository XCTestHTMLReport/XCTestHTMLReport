import XCTest

final class SearchTests: ShopTestCase {
    func testSearchFindsProduct() {
        openShop()
        step("Search for honey") { type("honey", into: "Search the shop") }
        step("Check that only the honey is listed") {
            XCTAssertTrue(app.buttons["Add Honey"].waitForExistence(timeout: patience))
            XCTAssertTrue(app.buttons["Add Bread"].waitForNonExistence(timeout: patience))
        }
        takePicture("Search result for honey")
    }

    func testSearchIgnoresAccents() {
        openShop()
        step("Search for jalapeno, without the accent") {
            type("jalapeno", into: "Search the shop")
        }
        XCTExpectFailure("Known problem: the search does not ignore accents yet")
        XCTAssertTrue(
            app.buttons["Add Jalapeño peppers"].waitForExistence(timeout: 2),
            "Searching for “jalapeno” should find “Jalapeño peppers”"
        )
    }

    func testScanBarcode() throws {
        throw XCTSkip("Scanning a barcode needs a camera, and the simulator has none")
    }
}
