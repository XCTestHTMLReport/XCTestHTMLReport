import SwiftUI

struct BasketView: View {
    @EnvironmentObject private var basket: Basket
    @State private var code = ""
    @State private var codeMessage = ""
    @State private var address = ""
    @FocusState private var isTypingCode: Bool
    @State private var isOrdering = false
    @State private var isOrdered = false

    var body: some View {
        if isOrdered {
            VStack(spacing: 12) {
                Text("🎉").font(.system(size: 80)).accessibilityHidden(true)
                Text("Thank you!").font(.largeTitle.bold())
                Text("Your order is on its way.").foregroundStyle(.secondary)
            }
        } else {
            form.navigationTitle("Basket")
        }
    }

    private var form: some View {
        Form {
            Section("Products") {
                ForEach(Array(basket.products.enumerated()), id: \.offset) { _, product in
                    HStack {
                        Text("\(product.picture) \(product.name)")
                        Spacer()
                        Text(product.price.asPrice).foregroundStyle(.secondary)
                        Button("Remove") { basket.remove(product) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(product.name)")
                    }
                }
            }
            Section("Discount code") {
                HStack {
                    TextField("Code", text: $code)
                        .focused($isTypingCode)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                    Button("Use code") {
                        // Puts the keyboard away, which covers the total.
                        isTypingCode = false
                        codeMessage = basket.use(code: code)
                            ? "10% off with \(code)" : "We do not know this code"
                    }
                    .buttonStyle(.borderless)
                }
                if !codeMessage.isEmpty {
                    Text(codeMessage).foregroundStyle(.secondary)
                }
            }
            Section {
                row("Delivery", basket.delivery.asPrice)
                row("Total", basket.total.asPrice).font(.title2.bold())
            }
            Section("Address") {
                TextField("Street and number", text: $address)
                    .autocorrectionDisabled()
                Button(isOrdering ? "Sending your order…" : "Place order") {
                    isOrdering = true
                    Task {
                        await ShopServer.placeOrder()
                        basket.empty()
                        isOrdered = true
                    }
                }
                .disabled(address.isEmpty || basket.products.isEmpty || isOrdering)
            }
        }
    }

    private func row(_ title: String, _ price: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(price).accessibilityIdentifier(title)
        }
    }
}
