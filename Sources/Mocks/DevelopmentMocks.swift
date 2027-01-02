// 開発・テスト専用。Release ビルドには含まれない。
#if DEBUG
import Foundation

/// UI を実DBなしで動かすためのデータ。
enum DevelopmentFixtures {
    /// 【開発・テスト専用の架空の税率】実際の消費税率ではない。
    /// 取り違えに気づけるよう、実在しない 20% と 5% にしている。
    /// 実運用の初期値や `tax_rates` の投入データに使わないこと。
    static let fictionalTaxRates: [TaxRateRecord] = try! [
        TaxRateRecord(id: 1, category: .standard, rate: TaxRate(basisPoints: 2_000),
                      validFrom: BusinessDate("2000-01-01"), validTo: nil),
        TaxRateRecord(id: 2, category: .reduced, rate: TaxRate(basisPoints: 500),
                      validFrom: BusinessDate("2000-01-01"), validTo: nil)
    ]

    static let departments: [Department] = [
        Department(id: 1, name: "食品", defaultTaxCategory: .reduced, sortOrder: 1),
        Department(id: 2, name: "飲料", defaultTaxCategory: .reduced, sortOrder: 2),
        Department(id: 3, name: "酒類", defaultTaxCategory: .standard, sortOrder: 3),
        Department(id: 4, name: "日用品", defaultTaxCategory: .standard, sortOrder: 4),
        Department(id: 5, name: "雑貨", defaultTaxCategory: .standard, sortOrder: 5),
        Department(id: 6, name: "衣料", defaultTaxCategory: .standard, sortOrder: 6),
        Department(id: 7, name: "園芸", defaultTaxCategory: .standard, sortOrder: 7),
        Department(id: 8, name: "その他", defaultTaxCategory: .standard, sortOrder: 8)
    ]
}

struct MockDepartmentRepository: DepartmentRepository {
    var departments = DevelopmentFixtures.departments
    var error: PosError?

    func fetchDepartments() async throws -> [Department] {
        if let error { throw error }
        return departments.sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
    }
}

/// `rates` を空にすれば税率の欠落、期間を重ねれば重複の画面を確かめられる。
struct MockTaxRateRepository: TaxRateRepository {
    var rates = DevelopmentFixtures.fictionalTaxRates

    func taxRate(for category: TaxCategory, on businessDate: BusinessDate) async throws -> TaxRate {
        try rates.resolveTaxRate(for: category, on: businessDate)
    }
}

actor MockTaxSettingsRepository: TaxSettingsRepository {
    private var settings: StoreTaxSettings?

    /// 既定値はないので、使う側が必ず指定する。nil は初期設定が済んでいない状態。
    init(settings: StoreTaxSettings?) {
        self.settings = settings
    }

    func fetchTaxSettings() async throws -> StoreTaxSettings? { settings }

    func saveTaxSettings(_ settings: StoreTaxSettings) async throws {
        self.settings = settings
    }
}

/// UI 開発用の簡易計算。本番の `TaxCalculating` の代わりや正解データには使わない。
/// 税率を掛けた途中の値が Int を超えると、総額が Int に収まる場合でも `amountOverflow` にする。
struct MockTaxCalculator: TaxCalculating {
    var taxRates: any TaxRateRepository = MockTaxRateRepository()

    func calculate(
        items: [CartItem],
        businessDate: BusinessDate,
        settings: TaxCalculationSettings
    ) async throws -> TaxCalculationResult {
        guard !items.isEmpty else { throw PosError.emptyCart }
        guard items.allSatisfy({ $0.originalSaleItemId == nil }) else {
            throw PosError.refundMismatch(.originalSale)
        }

        var taxedItems: [TaxedCartItem] = []
        for item in items {
            let rate: TaxRate
            if let inherited = item.inheritedTaxRate {
                rate = inherited
            } else {
                rate = try await taxRates.taxRate(for: item.taxCategory, on: businessDate)
            }
            taxedItems.append(TaxedCartItem(item: item, appliedTaxRate: rate))
        }

        return try makeResult(taxedItems, businessDate: businessDate, settings: settings) { rate, entered in
            try taxAmount(entered: entered, rate: rate, settings: settings)
        }
    }

    /// 返品の税額 = 残っている税額 − 返品後に残る分の税額。
    /// 全部返品すると残りが0になり、元の税額とちょうど打ち消し合う。
    /// 分割返品に対応するかは未決定で、その場合の端数の調整は仮の動作。
    func calculateRefund(
        items: [CartItem],
        context: RefundContext,
        businessDate: BusinessDate
    ) async throws -> TaxCalculationResult {
        guard !items.isEmpty else { throw PosError.emptyCart }
        let settings = context.original.sale.taxSettings
        let taxedItems = try items.map { item in
            guard let rate = item.inheritedTaxRate else { throw PosError.refundMismatch(.item) }
            return TaxedCartItem(item: item, appliedTaxRate: rate)
        }
        try context.validate(refundItems: taxedItems.map {
            $0.item.makeSaleItem(saleId: context.original.sale.id, appliedTaxRate: $0.appliedTaxRate)
        })

        return try makeResult(taxedItems, businessDate: businessDate, settings: settings) { rate, entered in
            let remaining = try context.remaining(at: rate)
            let taxLeft = try taxAmount(
                entered: Yen.sum([remaining.enteredAmount, entered]), rate: rate, settings: settings
            )
            return min(taxLeft, remaining.taxAmount) - remaining.taxAmount
        }
    }

    private func makeResult(
        _ taxedItems: [TaxedCartItem],
        businessDate: BusinessDate,
        settings: TaxCalculationSettings,
        tax: (TaxRate, Int) throws -> Int
    ) throws -> TaxCalculationResult {
        let summaries = try Dictionary(grouping: taxedItems, by: \.appliedTaxRate)
            .sorted { $0.key > $1.key }
            .map { rate, group in
                let entered = try Yen.sum(group.map(\.item.amount))
                let taxAmount = try tax(rate, entered)
                return TaxSummary(
                    taxRate: rate,
                    taxableAmount: settings.priceEntryMode == .taxIncluded ? entered - taxAmount : entered,
                    taxAmount: taxAmount
                )
            }

        return TaxCalculationResult(
            businessDate: businessDate,
            settings: settings,
            items: taxedItems,
            summaries: summaries,
            totalAmount: try Yen.sum(summaries.flatMap { [$0.taxableAmount, $0.taxAmount] })
        )
    }

    private func taxAmount(entered: Int, rate: TaxRate, settings: TaxCalculationSettings) throws -> Int {
        let divisor = switch settings.priceEntryMode {
        case .taxExcluded: TaxRate.basisPointsPerWhole
        case .taxIncluded: TaxRate.basisPointsPerWhole + rate.basisPoints
        }
        let (product, overflow) = entered.multipliedReportingOverflow(by: rate.basisPoints)
        guard !overflow, product != .min else { throw PosError.amountOverflow }
        let (quotient, remainder) = abs(product).quotientAndRemainder(dividingBy: divisor)
        let roundsUp = switch settings.rounding {
        case .down: false
        case .halfUp: remainder * 2 >= divisor
        case .up: remainder > 0
        }
        return (quotient + (roundsUp ? 1 : 0)) * product.signum()
    }
}

actor MockSaleRepository: SaleRepository {
    private var transactions: [SaleTransaction]
    private var saveError: PosError?

    init(transactions: [SaleTransaction] = [], saveError: PosError? = nil) {
        self.transactions = transactions
        self.saveError = saveError
    }

    /// 保存失敗の画面を確かめるときに設定する。nil で元に戻る。
    func setSaveError(_ error: PosError?) {
        saveError = error
    }

    func save(_ transaction: SaleTransaction) async throws {
        try transaction.validate()
        if let saveError { throw saveError }
        if let saved = transactions.first(where: { $0.sale.id == transaction.sale.id }) {
            guard saved == transaction else { throw PosError.duplicateSale(id: transaction.sale.id) }
            return
        }
        let usedIds = Set(transactions.flatMap { $0.items.map(\.id) + $0.taxSummaries.map(\.id) })
        if let id = (transaction.items.map(\.id) + transaction.taxSummaries.map(\.id)).first(where: usedIds.contains) {
            throw PosError.duplicateRecord(id: id)
        }
        if let originalSaleId = transaction.sale.originalSaleId {
            try transaction.validateRefund(in: refundContext(originalSaleId: originalSaleId))
        }
        transactions.append(transaction)
    }

    func fetchSale(id: UUID) async throws -> SaleTransaction? {
        transactions.first { $0.sale.id == id }
    }

    func fetchSales(on businessDate: BusinessDate) async throws -> [SaleRecord] {
        transactions.map(\.sale)
            .filter { $0.businessDate == businessDate }
            .sorted { ($1.createdAt, $0.id.uuidString) < ($0.createdAt, $1.id.uuidString) }
    }

    func fetchRefundContext(originalSaleId: UUID) async throws -> RefundContext {
        try refundContext(originalSaleId: originalSaleId)
    }

    private func refundContext(originalSaleId: UUID) throws -> RefundContext {
        guard let original = transactions.first(where: { $0.sale.id == originalSaleId }) else {
            throw PosError.saleNotFound(id: originalSaleId)
        }
        let refunds = transactions
            .filter { $0.sale.originalSaleId == originalSaleId }
            .sorted { ($0.sale.createdAt, $0.sale.id.uuidString) < ($1.sale.createdAt, $1.sale.id.uuidString) }
        return RefundContext(original: original, refunds: refunds)
    }
}
#endif
