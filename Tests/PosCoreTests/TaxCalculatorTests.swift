import XCTest
@testable import PosIPadOSS

final class TaxCalculatorTests: XCTestCase {
    private let calculator = TaxCalculator()

    private let sampleRates: [TaxRateRecord] = [
        TaxRateRecord(id: 1, category: .standard, ratePercent: 10.0, validFrom: "2019-10-01", validTo: nil),
        TaxRateRecord(id: 2, category: .reduced, ratePercent: 8.0, validFrom: "2019-10-01", validTo: "2027-03-31"),
        TaxRateRecord(id: 3, category: .reduced, ratePercent: 1.0, validFrom: "2027-04-01", validTo: "2029-03-31"),
        TaxRateRecord(id: 4, category: .reduced, ratePercent: 8.0, validFrom: "2029-04-01", validTo: nil)
    ]

    func testReducedTaxRateTransitions() {
        XCTAssertEqual(calculator.resolveTaxRate(category: .reduced, businessDate: "2027-03-31", rates: sampleRates), 8.0)
        XCTAssertEqual(calculator.resolveTaxRate(category: .reduced, businessDate: "2027-04-01", rates: sampleRates), 1.0)
        XCTAssertEqual(calculator.resolveTaxRate(category: .reduced, businessDate: "2029-03-31", rates: sampleRates), 1.0)
        XCTAssertEqual(calculator.resolveTaxRate(category: .reduced, businessDate: "2029-04-01", rates: sampleRates), 8.0)
    }

    func testStandardTaxRate() {
        XCTAssertEqual(calculator.resolveTaxRate(category: .standard, businessDate: "2027-04-01", rates: sampleRates), 10.0)
    }

    func testInvoiceRoundingPerTaxRateGroup() {
        XCTAssertEqual(calculator.calculateTaxSummary(taxableAmount: 108, taxRatePercent: 8.0), 8)
        XCTAssertEqual(calculator.calculateTaxSummary(taxableAmount: 150, taxRatePercent: 1.0), 1)
    }
}
