import Foundation

struct CartItem: Identifiable {
    let id = UUID()
    let departmentName: String
    let amount: Int
    let taxCategory: TaxCategory
}

@MainActor
final class RegisterViewModel: ObservableObject {
    @Published var inputAmount: String = "0"
    @Published var items: [CartItem] = []
    @Published var isCheckoutPresented: Bool = false

    var totalAmount: Int {
        items.reduce(0) { $0 + $1.amount }
    }
}
