import SwiftUI

struct CheckoutModalView: View {
    let totalAmount: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 24) {
            Text("お会計")
                .font(.largeTitle.bold())

            Text("合計: ¥\(totalAmount)")
                .font(.system(size: 48, weight: .bold, design: .monospaced))

            Button("閉じる") {
                dismiss()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(40)
    }
}
