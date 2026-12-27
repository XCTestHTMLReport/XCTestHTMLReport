import SwiftUI

struct ProductList: View {
    @EnvironmentObject private var basket: Basket
    @State private var searchText = ""

    var body: some View {
        NavigationStack {
            List(Product.matching(searchText)) { product in
                HStack(spacing: 14) {
                    Text(product.picture).font(.largeTitle).accessibilityHidden(true)
                    VStack(alignment: .leading) {
                        Text(product.name).font(.headline)
                        Text(product.price.asPrice).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Add") { basket.add(product) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityLabel("Add \(product.name)")
                }
            }
            .overlay {
                if Product.matching(searchText).isEmpty {
                    Text("Nothing found").font(.title3).foregroundStyle(.secondary)
                }
            }
            .safeAreaInset(edge: .top) {
                TextField("Search the shop", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(.horizontal)
            }
            .navigationTitle("Corner Shop")
            .toolbar {
                NavigationLink("Basket (\(basket.products.count))") { BasketView() }
                    .accessibilityIdentifier("Basket")
            }
        }
    }
}
