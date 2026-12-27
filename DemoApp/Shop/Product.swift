import Foundation

struct Product: Identifiable, Equatable {
    let name: String
    let picture: String
    /// In cents, so that sums are exact.
    let price: Int

    var id: String { name }

    static let all = [
        Product(name: "Apples", picture: "🍎", price: 400),
        Product(name: "Bread", picture: "🍞", price: 350),
        Product(name: "Coffee", picture: "☕️", price: 1200),
        Product(name: "Honey", picture: "🍯", price: 800),
        Product(name: "Jalapeño peppers", picture: "🌶️", price: 250),
        Product(name: "Olive oil", picture: "🫒", price: 1800),
        Product(name: "Tomatoes", picture: "🍅", price: 300),
    ]

    /// Known gap, on purpose: "jalapeno" does not find "Jalapeño peppers".
    /// `SearchTests.testSearchIgnoresAccents` expects this failure.
    static func matching(_ text: String) -> [Product] {
        text.isEmpty ? all : all.filter { $0.name.lowercased().contains(text.lowercased()) }
    }
}

extension Int {
    /// Cents as a price: 1850 is "$18.50".
    var asPrice: String {
        String(format: "$%d.%02d", self / 100, self % 100)
    }
}
