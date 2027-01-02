import Foundation

// 同期・非同期とエラーの決まり:
// - DB を読む可能性があるものは、すべて `async throws`。
// - 投げるエラーは `PosError` だけ。
// - 時刻と営業日の取得だけは同期で、失敗しない。

protocol DepartmentRepository: Sendable {
    /// 全部門を `sortOrder`、`id` の昇順で返す。0件は空配列。
    func fetchDepartments() async throws -> [Department]
}

protocol TaxRateRepository: Sendable {
    /// 税区分と営業日に合う税率を返す。
    /// - Throws: 該当なしは `taxRateNotFound`、2件以上は `taxRatePeriodOverlap`。
    func taxRate(for category: TaxCategory, on businessDate: BusinessDate) async throws -> TaxRate
}

protocol TaxSettingsRepository: Sendable {
    /// 未設定なら nil。呼び出し側は推測で補わず、`taxSettingsNotConfigured` として会計を止める。
    func fetchTaxSettings() async throws -> TaxCalculationSettings?
    func saveTaxSettings(_ settings: TaxCalculationSettings) async throws
}

protocol TaxCalculating: Sendable {
    /// 明細から適用税率、税率別の対象額と税額、総額を求める。
    /// - `inheritedTaxRate` がある明細はその税率を使い、税率を検索しない。
    /// - 端数処理は明細ごとではなく、税率ごとの合計に1回だけ行う。
    /// - Throws: 明細なしは `emptyCart`。税率を決められない明細が1つでもあれば、全体をエラーにする。
    func calculate(
        items: [CartItem],
        businessDate: BusinessDate,
        settings: TaxCalculationSettings
    ) async throws -> TaxCalculationResult
}

protocol SaleRepository: Sendable {
    /// 売上・明細・税率別集計を1つのトランザクションで保存する。失敗時は何も残さない。
    /// 書き込む前に `transaction.validate()` を呼ぶこと。
    /// - Throws: 同じIDは `duplicateSale`、返品の元売上がなければ `saleNotFound`。
    func save(_ transaction: SaleTransaction) async throws

    /// 売上を明細・税率別集計ごと、保存時の順序で返す。返品の元売上の取得にも使う。なければ nil。
    func fetchSale(id: UUID) async throws -> SaleTransaction?

    /// 元売上に対する保存済みの返品を `createdAt` の昇順で返す。二重返品の確認に使う。
    func fetchRefunds(originalSaleId: UUID) async throws -> [SaleTransaction]
}

protocol BusinessDateProviding: Sendable {
    func now() -> Date
}

extension BusinessDateProviding {
    /// 日本時間の営業日。0時で切り替わる（固定）。
    /// 会計の確定では `now()` を1回だけ呼び、同じ時刻を `createdAt` にも使う。
    func businessDate(at date: Date) -> BusinessDate {
        BusinessDate(japanDateOf: date)
    }

    func currentBusinessDate() -> BusinessDate {
        businessDate(at: now())
    }
}

/// 実運用では引数なしで使う。テストでは `now` を差し替える。
struct JapanBusinessDateProvider: BusinessDateProviding {
    private let clock: @Sendable () -> Date

    init(now: @escaping @Sendable () -> Date = { Date() }) {
        clock = now
    }

    func now() -> Date { clock() }
}
