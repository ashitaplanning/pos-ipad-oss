// 開発・テスト専用。Release ビルドには含まれない。
#if DEBUG
import Foundation

/// UI を実DBなしで動かすためのデータ。
enum DevelopmentFixtures {
    /// 【開発・テスト専用の架空の税率】実際の消費税率ではない。
    /// 取り違えに気づけるよう、実在しない 20% と 5% にしている。
    /// 実運用の初期値や `tax_rates` の投入データに使わないこと。
    static let fictionalTaxRates: [TaxRateRecord] = [
        TaxRateRecord(id: 1, category: .standard, rate: try! TaxRate(basisPoints: 2_000),
                      validFrom: try! BusinessDate("2000-01-01"), validTo: nil),
        TaxRateRecord(id: 2, category: .reduced, rate: try! TaxRate(basisPoints: 500),
                      validFrom: try! BusinessDate("2000-01-01"), validTo: nil)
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
    private var settings: TaxCalculationSettings?

    /// 初期値は未決定なので、使う側が必ず指定する。nil は未設定の状態。
    init(settings: TaxCalculationSettings?) {
        self.settings = settings
    }

    func fetchTaxSettings() async throws -> TaxCalculationSettings? { settings }

    func saveTaxSettings(_ settings: TaxCalculationSettings) async throws {
        self.settings = settings
    }
}

/// UI 開発用の簡易計算。本番の `TaxCalculating` の代わりや正解データには使わない。
/// 返品は絶対値を端数処理して符号を戻す（仮の動作。正式な方法は未決定）。
struct MockTaxCalculator: TaxCalculating {
    var taxRates: any TaxRateRepository = MockTaxRateRepository()

    func calculate(
        items: [CartItem],
        businessDate: BusinessDate,
        settings: TaxCalculationSettings
    ) async throws -> TaxCalculationResult {
        guard !items.isEmpty else { throw PosError.emptyCart }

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

        let summaries = try Dictionary(grouping: taxedItems, by: \.appliedTaxRate)
            .sorted { $0.key > $1.key }
            .map { rate, group in
                let entered = try Yen.sum(group.map(\.item.amount))
                let tax = try taxAmount(entered: entered, rate: rate, settings: settings)
                return TaxSummary(
                    taxRate: rate,
                    taxableAmount: settings.priceEntryMode == .taxIncluded ? entered - tax : entered,
                    taxAmount: tax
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
        let ids = transactions.map(\.sale.id)
        guard !ids.contains(transaction.sale.id) else {
            throw PosError.duplicateSale(id: transaction.sale.id)
        }
        if let originalId = transaction.sale.originalSaleId, !ids.contains(originalId) {
            throw PosError.saleNotFound(id: originalId)
        }
        transactions.append(transaction)
    }

    func fetchSale(id: UUID) async throws -> SaleTransaction? {
        transactions.first { $0.sale.id == id }
    }

    func fetchRefunds(originalSaleId: UUID) async throws -> [SaleTransaction] {
        transactions
            .filter { $0.sale.originalSaleId == originalSaleId }
            .sorted { $0.sale.createdAt < $1.sale.createdAt }
    }
}
#endif
