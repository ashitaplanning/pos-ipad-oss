import XCTest
@testable import PosIPadOSS

final class TaxCalculatorTests: XCTestCase {
    private let calculator = TaxCalculator()

    /// テスト専用の fixture。アプリの初期データや実運用の税率として使わないこと。
    /// 税率と期間の法的根拠・施行状況は docs/spec.md「3.1 税率の根拠と状態」を参照。
    /// 2029-04-01 以降の 8% は、現行法のまま特例期間が終わる場合の仮定。
    private let fixtureTaxRates: [TaxRateRecord] = [
        TaxRateRecord(id: 1, category: .standard, ratePercent: 10.0, validFrom: "2019-10-01", validTo: nil),
        TaxRateRecord(id: 2, category: .reduced, ratePercent: 8.0, validFrom: "2019-10-01", validTo: "2027-03-31"),
        TaxRateRecord(id: 3, category: .reduced, ratePercent: 1.0, validFrom: "2027-04-01", validTo: "2029-03-31"),
        TaxRateRecord(id: 4, category: .reduced, ratePercent: 8.0, validFrom: "2029-04-01", validTo: nil)
    ]

    func testReducedTaxRateTransitions() {
        XCTAssertEqual(calculator.resolveTaxRate(category: .reduced, businessDate: "2027-03-31", rates: fixtureTaxRates), 8.0)
        XCTAssertEqual(calculator.resolveTaxRate(category: .reduced, businessDate: "2027-04-01", rates: fixtureTaxRates), 1.0)
        XCTAssertEqual(calculator.resolveTaxRate(category: .reduced, businessDate: "2029-03-31", rates: fixtureTaxRates), 1.0)
        XCTAssertEqual(calculator.resolveTaxRate(category: .reduced, businessDate: "2029-04-01", rates: fixtureTaxRates), 8.0)
    }

    func testStandardTaxRate() {
        XCTAssertEqual(calculator.resolveTaxRate(category: .standard, businessDate: "2027-04-01", rates: fixtureTaxRates), 10.0)
    }

    func testInvoiceRoundingPerTaxRateGroup() {
        XCTAssertEqual(calculator.calculateTaxSummary(taxableAmount: 108, taxRatePercent: 8.0), 8)
        XCTAssertEqual(calculator.calculateTaxSummary(taxableAmount: 150, taxRatePercent: 1.0), 1)
    }
}
