import Foundation

@MainActor
final class RegisterViewModel: ObservableObject {
    @Published var inputAmount: String = "0"
    @Published var items: [CartItem] = []
    @Published var isCheckoutPresented: Bool = false

    var totalAmount: Int {
        items.reduce(0) { $0 + $1.amount }
    }
}
