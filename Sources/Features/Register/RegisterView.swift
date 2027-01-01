import SwiftUI

struct RegisterView: View {
    @StateObject private var viewModel = RegisterViewModel()

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                VStack {
                    Text("いまさらPOS (オフライン稼働中)")
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()

                    Spacer()
                    Text("¥\(viewModel.inputAmount)")
                        .font(.system(size: 56, weight: .bold, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding()
                    Spacer()

                    Text("テンキー / 部門キー（最大8個）配置エリア")
                        .foregroundStyle(.secondary)
                        .padding()
                }
                .frame(width: geometry.size.width * 0.6)
                .background(Color(.systemGroupedBackground))

                Divider()

                VStack {
                    Text("お会計明細")
                        .font(.headline)
                        .padding()

                    List(viewModel.items) { item in
                        HStack {
                            Text(item.departmentName)
                            Spacer()
                            Text("¥\(item.amount)")
                        }
                    }

                    Button {
                        viewModel.isCheckoutPresented = true
                    } label: {
                        Text("お会計")
                            .font(.title.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding()
                }
                .frame(width: geometry.size.width * 0.4)
            }
        }
        .sheet(isPresented: $viewModel.isCheckoutPresented) {
            CheckoutModalView(totalAmount: viewModel.totalAmount)
        }
    }
}
