import XCTest
@testable import PosIPadOSS

final class TaxCalculatorTests: XCTestCase {
    private let calculator = TaxCalculator()

    /// テスト専用の fixture。アプリの初期データや実運用の税率として使わないこと。
    /// 税率と期間の法的根拠・施行状況は docs/spec.md「3.1 税率の根拠と状態」を参照。
    /// 2029-04-01 以降の 8% は、現行法のまま特例期間が終わる場合の仮定。
    private let fixtureTaxRates: [TaxRateRecord] = try! [
        TaxRateRecord(id: 1, category: .standard, rate: rate(1000), validFrom: day("2019-10-01"), validTo: nil),
        TaxRateRecord(id: 2, category: .reduced, rate: rate(800), validFrom: day("2019-10-01"), validTo: day("2027-03-31")),
        TaxRateRecord(id: 3, category: .reduced, rate: rate(100), validFrom: day("2027-04-01"), validTo: day("2029-03-31")),
        TaxRateRecord(id: 4, category: .reduced, rate: rate(800), validFrom: day("2029-04-01"), validTo: nil)
    ]

    func testReducedTaxRateTransitions() {
        XCTAssertEqual(try calculator.resolveTaxRate(category: .reduced, businessDate: day("2027-03-31"), rates: fixtureTaxRates), rate(800))
        XCTAssertEqual(try calculator.resolveTaxRate(category: .reduced, businessDate: day("2027-04-01"), rates: fixtureTaxRates), rate(100))
        XCTAssertEqual(try calculator.resolveTaxRate(category: .reduced, businessDate: day("2029-03-31"), rates: fixtureTaxRates), rate(100))
        XCTAssertEqual(try calculator.resolveTaxRate(category: .reduced, businessDate: day("2029-04-01"), rates: fixtureTaxRates), rate(800))
    }

    func testStandardTaxRate() {
        XCTAssertEqual(try calculator.resolveTaxRate(category: .standard, businessDate: day("2027-04-01"), rates: fixtureTaxRates), rate(1000))
    }

    func testInvoiceRoundingPerTaxRateGroup() {
        XCTAssertEqual(calculator.calculateTaxSummary(taxableAmount: 108, taxRatePercent: 8.0), 8)
        XCTAssertEqual(calculator.calculateTaxSummary(taxableAmount: 150, taxRatePercent: 1.0), 1)
    }
}
