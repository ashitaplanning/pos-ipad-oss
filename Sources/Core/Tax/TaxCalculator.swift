import Foundation

struct TaxCalculator {
    func resolveTaxRate(
        category: TaxCategory,
        businessDate: BusinessDate,
        rates: [TaxRateRecord]
    ) -> TaxRate? {
        let matched = rates.first { rate in
            rate.category == category &&
            rate.validFrom <= businessDate &&
            (rate.validTo == nil || businessDate <= rate.validTo!)
        }
        return matched?.rate
    }

    func calculateTaxSummary(taxableAmount: Int, taxRatePercent: Double) -> Int {
        Int(floor(Double(taxableAmount) * taxRatePercent / 100.0))
    }
}
