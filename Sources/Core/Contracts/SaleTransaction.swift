import Foundation

/// 適用税率が決まった明細。
struct TaxedCartItem: Equatable, Sendable {
    let item: CartItem
    let appliedTaxRate: TaxRate
}

struct TaxSummary: Equatable, Sendable {
    let taxRate: TaxRate
    /// 税抜の対象額。税込入力では「税込合計 − 税額」。
    let taxableAmount: Int
    let taxAmount: Int
}

struct TaxCalculationResult: Equatable, Sendable {
    let businessDate: BusinessDate
    let settings: TaxCalculationSettings
    /// 入力した明細と同じ順序。
    let items: [TaxedCartItem]
    /// 税率ごとに1件。税率の高い順。
    let summaries: [TaxSummary]
    /// 税込の総額。税率別の「対象額 + 税額」の合計と一致する。
    let totalAmount: Int
}

/// 一括で保存・取得する売上1件分。
struct SaleTransaction: Equatable, Sendable {
    let sale: SaleRecord
    let items: [SaleItemRecord]
    let taxSummaries: [SaleTaxSummaryRecord]
}

extension SaleTransaction {
    /// 税計算の結果から保存用の売上を作る。
    /// - Parameter createdAt: 会計を確定した時刻。計算時と営業日が違えば `businessDateChanged`。
    init(
        id: UUID = UUID(),
        calculation: TaxCalculationResult,
        kind: SaleKind = .sale,
        originalSaleId: UUID? = nil,
        paymentMethod: PaymentMethod,
        createdAt: Date
    ) throws {
        let current = BusinessDate(japanDateOf: createdAt)
        guard current == calculation.businessDate else {
            throw PosError.businessDateChanged(calculated: calculation.businessDate, current: current)
        }
        self.init(
            sale: SaleRecord(
                id: id,
                kind: kind,
                businessDate: calculation.businessDate,
                originalSaleId: originalSaleId,
                totalAmount: calculation.totalAmount,
                paymentMethod: paymentMethod,
                taxSettings: calculation.settings,
                createdAt: createdAt
            ),
            items: calculation.items.map { $0.item.makeSaleItem(saleId: id, appliedTaxRate: $0.appliedTaxRate) },
            taxSummaries: calculation.summaries.map {
                SaleTaxSummaryRecord(
                    id: UUID(),
                    saleId: id,
                    taxRate: $0.taxRate,
                    taxableAmount: $0.taxableAmount,
                    taxAmount: $0.taxAmount
                )
            }
        )
        try validate()
    }

    /// 売上・明細・税率別集計のつじつまを確かめる。税額の端数処理が正しいかまでは見ない。
    func validate() throws {
        func require(_ condition: Bool, _ reason: String) throws {
            guard condition else { throw PosError.inconsistentSale(reason: reason) }
        }

        guard !items.isEmpty else { throw PosError.emptyCart }
        try require(items.allSatisfy { $0.saleId == sale.id }, "明細の売上IDが違う")
        try require(taxSummaries.allSatisfy { $0.saleId == sale.id }, "税率別集計の売上IDが違う")
        try require(Set(items.map(\.id)).count == items.count, "明細のIDが重複している")

        switch sale.kind {
        case .sale:
            try require(items.allSatisfy { $0.quantity > 0 }, "販売の数量が正でない")
            try require(
                sale.originalSaleId == nil && items.allSatisfy { $0.originalSaleItemId == nil },
                "販売に返品元が付いている"
            )
        case .refund:
            try require(items.allSatisfy { $0.quantity < 0 }, "返品の数量が負でない")
            // 元売上のない返品を認めるかは未決定（docs/spec.md 3.4）。ここでは対応の有無だけをそろえる。
            try require(
                items.allSatisfy { ($0.originalSaleItemId != nil) == (sale.originalSaleId != nil) },
                "返品元の売上と明細の対応がそろっていない"
            )
        }

        let itemsByRate = Dictionary(grouping: items, by: \.appliedTaxRate)
        try require(
            taxSummaries.count == itemsByRate.count
                && Set(taxSummaries.map(\.taxRate)) == Set(itemsByRate.keys),
            "税率別集計が明細の税率と1対1でない"
        )
        for summary in taxSummaries {
            let entered = try Yen.sum(itemsByRate[summary.taxRate, default: []].map {
                try Yen.lineAmount(unitPrice: $0.unitPrice, quantity: $0.quantity)
            })
            let expected = switch sale.taxSettings.priceEntryMode {
            case .taxExcluded: summary.taxableAmount
            case .taxIncluded: try Yen.sum([summary.taxableAmount, summary.taxAmount])
            }
            try require(entered == expected, "明細の合計と税率別集計が合わない")
        }
        let total = try Yen.sum(taxSummaries.flatMap { [$0.taxableAmount, $0.taxAmount] })
        try require(total == sale.totalAmount, "総額と税率別集計が合わない")
    }
}
