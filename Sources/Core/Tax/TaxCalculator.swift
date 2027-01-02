import Foundation

struct TaxCalculator {
    func resolveTaxRate(
        category: TaxCategory,
        businessDate: BusinessDate,
        rates: [TaxRateRecord]
    ) throws -> TaxRate {
        try rates.resolveTaxRate(for: category, on: businessDate)
    }

    /// 旧API。Double と floor を使い、税込入力・端数処理の設定・返品に対応していない。
    /// 新しいコードからは使わず、`TaxCalculating` の実装で置き換える。
    func calculateTaxSummary(taxableAmount: Int, taxRatePercent: Double) -> Int {
        Int(floor(Double(taxableAmount) * taxRatePercent / 100.0))
    }
}
