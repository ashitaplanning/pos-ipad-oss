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
    /// 初期設定が済んでいなければ nil。呼び出し側は推測で補わず、`taxSettingsNotConfigured` として会計を止める。
    func fetchTaxSettings() async throws -> StoreTaxSettings?
    /// 3項目をまとめて保存する。変更は次の会計から効き、保存済みの売上には影響しない。
    func saveTaxSettings(_ settings: StoreTaxSettings) async throws
}

/// 税額の正しさはこの層が保証する。`SaleTransaction.validate()` と保存処理は税額を再計算しない。
protocol TaxCalculating: Sendable {
    /// 販売の適用税率、税率別の対象額と税額、総額を求める。
    /// - 販売の税率は必ず検索する。
    /// - 端数処理は明細ごとではなく、税率ごとの合計に1回だけ行う。
    /// - Throws: 明細なしは `emptyCart`。税率を決められない明細が1つでもあれば、全体をエラーにする。
    ///   返品元のある明細は `refundMismatch(.originalSale)`（`calculateRefund` を使う）。
    func calculate(
        items: [CartItem],
        businessDate: BusinessDate,
        settings: TaxCalculationSettings
    ) async throws -> TaxCalculationResult

    /// 元売上のある返品を計算する。税率と設定は元売上のものを使い、税率も現在の設定も読まない。
    /// 結果の金額はすべて0以下。全部返品したとき、返品の累計は元の対象額・税額とちょうど打ち消し合う。
    /// - Parameter context: 元売上と保存済みの返品。分割返品の端数を調整するときは、ここから残額を求める。
    /// - Throws: 明細が元売上と合わなければ `refundMismatch`、数量の超過は `refundQuantityExceeded`。
    func calculateRefund(
        items: [CartItem],
        context: RefundContext,
        businessDate: BusinessDate
    ) async throws -> TaxCalculationResult
}

protocol SaleRepository: Sendable {
    /// 売上・明細・税率別集計を保存する。次の検査と書き込みは、すべて同じ1つのDBトランザクションで行う。
    /// 失敗時は何も残さない。
    /// 1. `transaction.validate()`
    /// 2. 同じIDの売上があるとき、内容も同じなら何もせず成功（再試行と二重タップ）、違えば `duplicateSale`。
    /// 3. 明細か税率別集計のIDが別の売上で使われていれば `duplicateRecord`。
    /// 4. `originalSaleId` があれば、元売上と保存済みの返品をトランザクションの中で読み直し、
    ///    `transaction.validateRefund(in:)` を呼ぶ。元売上がなければ `saleNotFound`。
    ///
    /// 現在時刻は読まない。日付が変わる前に確定した会計は、変わったあとの保存でも受け付ける。
    func save(_ transaction: SaleTransaction) async throws

    /// 売上を明細・税率別集計ごと返す。なければ nil。
    /// 明細は保存時の順序（連番の列が要る）、税率別集計は税率の高い順。
    func fetchSale(id: UUID) async throws -> SaleTransaction?

    /// その営業日の販売と返品を、`createdAt` の新しい順（同時刻は `id.uuidString` の昇順）で返す。
    /// 返品する元売上を探すときに使う。明細は `fetchSale` で取得する。
    func fetchSales(on businessDate: BusinessDate) async throws -> [SaleRecord]

    /// 元売上と、それに対する保存済みの返品を、同じ時点の内容で返す。
    /// 返品は `createdAt` の古い順（同時刻は `id.uuidString` の昇順）。元売上がなければ `saleNotFound`。
    func fetchRefundContext(originalSaleId: UUID) async throws -> RefundContext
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
