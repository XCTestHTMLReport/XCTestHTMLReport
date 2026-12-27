import XCTest

/// Steps the tests share. Each one is an activity with a readable name, because
/// those names are what the report lists.
class ShopTestCase: XCTestCase {
    let app = XCUIApplication()

    /// Generous, because a busy CI machine is slow and only one test is meant
    /// to be flaky.
    let patience: TimeInterval = 30

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func openShop() {
        step("Open the shop") {
            app.launch()
            waitFor(app.staticTexts["Corner Shop"], "The shop did not open")
        }
    }

    func add(_ product: String) {
        step("Add \(product) to the basket") { tap(app.buttons["Add \(product)"]) }
    }

    func openBasket() {
        step("Open the basket") {
            tap(app.buttons["Basket"])
            waitFor(app.staticTexts["Total"], "The basket did not open")
        }
    }

    func type(_ text: String, into field: String) {
        let element = app.textFields[field]
        tap(element)
        element.typeText(text)
    }

    /// Waits for the price, so that a slow screen is not mistaken for a wrong
    /// one, and then says which price was there instead. Reports the line of the
    /// test that asked, not a line in here.
    func checkTotal(
        _ expected: String, _ message: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        step("Check that the total is \(expected)") {
            let total = app.staticTexts.matching(identifier: "Total")
                .matching(NSPredicate(format: "label BEGINSWITH '$'")).firstMatch
            if total.label != expected {
                let isExpected = NSPredicate(format: "label == %@", expected)
                let wait = XCTNSPredicateExpectation(predicate: isExpected, object: total)
                _ = XCTWaiter.wait(for: [wait], timeout: 2)
            }
            XCTAssertEqual(total.label, expected, message, file: file, line: line)
        }
    }

    func takePicture(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    func step(_ name: String, _ body: () -> Void) {
        XCTContext.runActivity(named: name) { _ in body() }
    }

    func tap(_ element: XCUIElement) {
        waitFor(element, "\(element) is not there")
        element.tap()
    }

    /// Looks before it waits: `waitForExistence` takes a second even for an
    /// element that is there, and all of that ends up in the recording.
    func waitFor(_ element: XCUIElement, _ message: String) {
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: patience), message)
    }
}
