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

    /// 今のカート・営業日・設定に対する計算結果か。
    /// false の結果は画面に出さず、確定にも使わない（あとから届いた古い計算の破棄）。
    func matches(items: [CartItem], businessDate: BusinessDate, settings: TaxCalculationSettings) -> Bool {
        self.items.map(\.item) == items && self.businessDate == businessDate && self.settings == settings
    }
}

/// 一括で保存・取得する売上1件分。
struct SaleTransaction: Equatable, Sendable {
    let sale: SaleRecord
    let items: [SaleItemRecord]
    let taxSummaries: [SaleTaxSummaryRecord]
}

extension SaleTransaction {
    /// 税計算の結果から保存用の売上を作る。
    /// - Parameter createdAt: 会計を確定した時刻。日本の暦日が計算時の営業日と違えば `businessDateChanged`。
    init(
        id: UUID = UUID(),
        calculation: TaxCalculationResult,
        kind: SaleKind = .sale,
        originalSaleId: UUID? = nil,
        paymentMethod: PaymentMethod,
        createdAt: Date
    ) throws {
        self.init(
            sale: SaleRecord(
                id: id,
                kind: kind,
                businessDate: calculation.businessDate,
                originalSaleId: originalSaleId,
                totalAmount: calculation.totalAmount,
                paymentMethod: paymentMethod,
                taxSettings: calculation.settings,
                createdAt: SaleTimestamp(createdAt)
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

    /// 売上1件の中のつじつまを確かめる。元売上との照合は `validateRefund(in:)` で行う。
    /// 税額の端数処理が正しいかは見ない（`TaxCalculating` が保証する）。
    func validate() throws {
        func require(_ condition: Bool, _ reason: String) throws {
            guard condition else { throw PosError.inconsistentSale(reason: reason) }
        }

        guard !items.isEmpty else { throw PosError.emptyCart }
        guard sale.createdAt.businessDate == sale.businessDate else {
            throw PosError.businessDateChanged(calculated: sale.businessDate, current: sale.createdAt.businessDate)
        }
        try require(items.allSatisfy { $0.saleId == sale.id }, "明細の売上IDが違う")
        try require(taxSummaries.allSatisfy { $0.saleId == sale.id }, "税率別集計の売上IDが違う")
        try require(Set(items.map(\.id)).count == items.count, "明細のIDが重複している")
        try require(Set(taxSummaries.map(\.id)).count == taxSummaries.count, "税率別集計のIDが重複している")

        let amounts = taxSummaries.flatMap { [$0.taxableAmount, $0.taxAmount] }
        switch sale.kind {
        case .sale:
            try require(items.allSatisfy { $0.quantity > 0 }, "販売の数量が正でない")
            try require(amounts.allSatisfy { $0 >= 0 }, "販売の対象額か税額が負になっている")
            try require(
                sale.originalSaleId == nil && items.allSatisfy { $0.originalSaleItemId == nil },
                "販売に返品元が付いている"
            )
        case .refund:
            try require(items.allSatisfy { $0.quantity < 0 }, "返品の数量が負でない")
            try require(amounts.allSatisfy { $0 <= 0 }, "返品の対象額か税額が正になっている")
            // 元売上のない返品を認めるかは未決定（docs/spec.md 3.4）。ここでは対応の有無だけをそろえる。
            try require(
                items.allSatisfy { ($0.originalSaleItemId != nil) == (sale.originalSaleId != nil) },
                "返品元の売上と明細の対応がそろっていない"
            )
        }

        let itemsByRate = Dictionary(grouping: items, by: \.appliedTaxRate)
        try require(
            taxSummaries.map(\.taxRate) == itemsByRate.keys.sorted(by: >),
            "税率別集計が明細の税率と1対1でないか、税率の高い順でない"
        )
        for summary in taxSummaries {
            let entered = try itemsByRate[summary.taxRate, default: []].totalEnteredAmount()
            let expected = switch sale.taxSettings.priceEntryMode {
            case .taxExcluded: summary.taxableAmount
            case .taxIncluded: try Yen.sum([summary.taxableAmount, summary.taxAmount])
            }
            try require(entered == expected, "明細の合計と税率別集計が合わない")
        }
        // 各金額の符号がそろっているので、総額の符号もここで決まる。
        try require(try Yen.sum(amounts) == sale.totalAmount, "総額と税率別集計が合わない")
    }

    /// 元売上のある返品を、元売上と保存済みの返品に照らして確かめる。
    /// 保存処理は、保存と同じDBトランザクションの中で読んだ `context` を渡す。
    func validateRefund(in context: RefundContext) throws {
        guard sale.kind == .refund, sale.originalSaleId == context.original.sale.id else {
            throw PosError.refundMismatch(.originalSale)
        }
        guard sale.taxSettings == context.original.sale.taxSettings else {
            throw PosError.refundMismatch(.taxSettings)
        }
        try context.validate(refundItems: items)

        let after = RefundContext(original: context.original, refunds: context.refunds + [self])
        for taxRate in Set(items.map(\.appliedTaxRate)) {
            let left = try after.remaining(at: taxRate)
            guard left.taxableAmount >= 0, left.taxAmount >= 0,
                  !left.isFullyRefunded || (left.taxableAmount == 0 && left.taxAmount == 0)
            else {
                throw PosError.refundAmountMismatch(taxRate: taxRate)
            }
        }
    }
}

/// 返品の計算と照合に使う、元売上と保存済みの返品。
struct RefundContext: Equatable, Sendable {
    let original: SaleTransaction
    let refunds: [SaleTransaction]

    /// 税率ごとの、まだ返品されていない分。
    struct Remaining: Equatable, Sendable {
        /// 単価 × 数量の合計。税込か税抜かは元売上の設定による。
        let enteredAmount: Int
        let taxableAmount: Int
        let taxAmount: Int
        let isFullyRefunded: Bool
    }

    /// 元の明細の、まだ返品できる数量。
    func remainingQuantity(of saleItem: SaleItemRecord) throws -> Int {
        let refunded = refunds.flatMap(\.items).filter { $0.originalSaleItemId == saleItem.id }
        return try Yen.sum([saleItem.quantity] + refunded.map(\.quantity))
    }

    func remaining(at taxRate: TaxRate) throws -> Remaining {
        let transactions = [original] + refunds
        let summaries = transactions.flatMap(\.taxSummaries).filter { $0.taxRate == taxRate }
        return Remaining(
            enteredAmount: try transactions.flatMap(\.items).filter { $0.appliedTaxRate == taxRate }.totalEnteredAmount(),
            taxableAmount: try Yen.sum(summaries.map(\.taxableAmount)),
            taxAmount: try Yen.sum(summaries.map(\.taxAmount)),
            isFullyRefunded: try original.items.filter { $0.appliedTaxRate == taxRate }
                .allSatisfy { try remainingQuantity(of: $0) == 0 }
        )
    }

    /// 返品の明細が元売上の明細と一致し、既存の返品と今回の分を合わせた数量が元の数量を超えないこと。
    func validate(refundItems: [SaleItemRecord]) throws {
        guard original.sale.kind == .sale else { throw PosError.refundMismatch(.originalIsNotSale) }
        let originals = Dictionary(uniqueKeysWithValues: original.items.map { ($0.id, $0) })

        for item in refundItems {
            guard let source = item.originalSaleItemId.flatMap({ originals[$0] }), item.quantity < 0 else {
                throw PosError.refundMismatch(.item)
            }
            guard item.departmentId == source.departmentId else { throw PosError.refundMismatch(.department) }
            guard item.unitPrice == source.unitPrice else { throw PosError.refundMismatch(.unitPrice) }
            guard item.taxCategory == source.taxCategory else { throw PosError.refundMismatch(.taxCategory) }
            guard item.appliedTaxRate == source.appliedTaxRate else { throw PosError.refundMismatch(.taxRate) }
        }
        for (sourceId, group) in Dictionary(grouping: refundItems, by: \.originalSaleItemId) {
            guard let source = sourceId.flatMap({ originals[$0] }) else { continue }
            let remaining = try remainingQuantity(of: source)
            guard try Yen.sum([remaining] + group.map(\.quantity)) >= 0 else {
                throw PosError.refundQuantityExceeded(saleItemId: source.id, remaining: remaining)
            }
        }
    }
}

extension Sequence where Element == SaleItemRecord {
    /// 単価 × 数量の合計。
    func totalEnteredAmount() throws -> Int {
        try Yen.sum(map { try Yen.lineAmount(unitPrice: $0.unitPrice, quantity: $0.quantity) })
    }
}
