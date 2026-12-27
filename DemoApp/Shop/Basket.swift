import Foundation

final class Basket: ObservableObject {
    static let freeDeliveryFrom = 3000
    static let deliveryPrice = 500

    @Published private(set) var products: [Product] = []
    @Published private(set) var discountPercentages: [Int] = []

    var goods: Int { products.reduce(0) { $0 + $1.price } }

    var goodsAfterDiscount: Int {
        discountPercentages.reduce(goods) { $0 * (100 - $1) / 100 }
    }

    var delivery: Int {
        products.isEmpty || goods >= Self.freeDeliveryFrom ? 0 : Self.deliveryPrice
    }

    var total: Int { goodsAfterDiscount + delivery }

    func add(_ product: Product) {
        products.append(product)
    }

    func remove(_ product: Product) {
        guard let index = products.firstIndex(of: product) else {
            return
        }
        products.remove(at: index)
    }

    /// The demo's one real bug, on purpose: nothing checks whether the code was
    /// used before, so using it twice takes the discount off twice.
    /// `BasketTests.testDiscountCodeCountsOnlyOnce` finds it. Do not fix it.
    @discardableResult
    func use(code: String) -> Bool {
        guard code.uppercased() == "SAVE10" else {
            return false
        }
        discountPercentages.append(10)
        return true
    }

    func empty() {
        products = []
        discountPercentages = []
    }
}
