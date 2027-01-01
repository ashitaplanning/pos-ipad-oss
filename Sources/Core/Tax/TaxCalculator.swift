import Foundation

struct TaxCalculator {
    func resolveTaxRate(
        category: TaxCategory,
        businessDate: String,
        rates: [TaxRateRecord]
    ) -> Double {
        let matched = rates.first { rate in
            rate.category == category &&
            rate.validFrom <= businessDate &&
            (rate.validTo == nil || businessDate <= rate.validTo!)
        }
        return matched?.ratePercent ?? 0.0
    }

    func calculateTaxSummary(taxableAmount: Int, taxRatePercent: Double) -> Int {
        Int(floor(Double(taxableAmount) * taxRatePercent / 100.0))
    }
}
