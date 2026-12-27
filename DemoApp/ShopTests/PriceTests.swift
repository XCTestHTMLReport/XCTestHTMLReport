@testable import Shop
import Testing

/// The report lists these by function name, so the names say what is tested.
struct PriceTests {
    @Test func emptyBasketCostsNothing() {
        #expect(Basket().total == 0)
    }

    @Test(arguments: [
        (coffees: 1, delivery: 500),
        (coffees: 2, delivery: 500),
        (coffees: 3, delivery: 0),
    ])
    func deliveryIsFreeFrom30Dollars(coffees: Int, delivery: Int) throws {
        let basket = Basket()
        let coffee = try #require(Product.all.first { $0.name == "Coffee" })
        for _ in 0 ..< coffees {
            basket.add(coffee)
        }
        #expect(basket.delivery == delivery)
    }

    @Test func unknownCodeGivesNoDiscount() {
        let basket = Basket()
        Product.all.forEach(basket.add)
        #expect(!basket.use(code: "SAVE99"))
        #expect(basket.goodsAfterDiscount == basket.goods)
    }

    @Test func pricesShowTwoDigitsForCents() {
        #expect(1850.asPrice == "$18.50")
        #expect(905.asPrice == "$9.05")
    }
}
