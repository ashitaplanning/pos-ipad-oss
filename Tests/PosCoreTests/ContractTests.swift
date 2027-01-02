import XCTest
@testable import PosIPadOSS

/// 契約のテスト。税率はすべて架空の値で、実際の消費税率ではない。
final class ContractTests: XCTestCase {
    private let excluded = TaxCalculationSettings(priceEntryMode: .taxExcluded, rounding: .down)
    private let included = TaxCalculationSettings(priceEntryMode: .taxIncluded, rounding: .down)
    /// 日本時間 2027-01-03 12:00
    private let noon = ISO8601DateFormatter().date(from: "2027-01-03T03:00:00Z")!
    private let today = day("2027-01-03")

    private func item(
        _ unitPrice: Int, quantity: Int = 1, _ category: TaxCategory = .standard
    ) throws -> CartItem {
        try CartItem(departmentId: 7, departmentName: "テスト", unitPrice: unitPrice, quantity: quantity, taxCategory: category)
    }

    private func makeSale(_ items: [CartItem], settings: TaxCalculationSettings) async throws -> SaleTransaction {
        let result = try await MockTaxCalculator().calculate(items: items, businessDate: today, settings: settings)
        return try SaleTransaction(calculation: result, paymentMethod: .cash, createdAt: noon)
    }

    private func assertThrows(
        _ expected: PosError, file: StaticString = #filePath, line: UInt = #line,
        _ body: () async throws -> Void
    ) async {
        do {
            try await body()
            XCTFail("エラーにならなかった", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? PosError, expected, file: file, line: line)
        }
    }

    // MARK: 営業日

    func testBusinessDateSwitchesAtMidnightInJapan() {
        let formatter = ISO8601DateFormatter()
        func businessDate(_ utc: String) -> BusinessDate {
            let date = formatter.date(from: utc)!
            return JapanBusinessDateProvider(now: { date }).currentBusinessDate()
        }
        XCTAssertEqual(businessDate("2027-03-31T14:59:59Z"), day("2027-03-31")) // 日本時間 23:59:59
        XCTAssertEqual(businessDate("2027-03-31T15:00:00Z"), day("2027-04-01")) // 日本時間 0:00:00
        XCTAssertEqual(businessDate("2026-12-31T15:00:00Z"), day("2027-01-01")) // 年またぎ
    }

    func testBusinessDateAcceptsOnlyRealDates() throws {
        XCTAssertEqual(try BusinessDate("2028-02-29").rawValue, "2028-02-29")
        for value in ["", "2027-4-1", "2027-02-29", "2027-13-01", "2027/04/01", "2027-04-01 ", "+027-04-01", "２０２７-04-01"] {
            XCTAssertThrowsError(try BusinessDate(value), value) {
                XCTAssertEqual($0 as? PosError, .invalidBusinessDate(value))
            }
        }
        XCTAssertLessThan(day("2027-03-31"), day("2027-04-01"))
    }

    // MARK: 税率

    func testTaxRateIsExactAndRejectsZero() throws {
        XCTAssertEqual(rate(1_000).displayText, "10%")
        XCTAssertEqual(rate(780).displayText, "7.8%")
        XCTAssertEqual(rate(78).displayText, "0.78%")
        XCTAssertEqual(rate(105).displayText, "1.05%")
        for value in [0, -1, 10_001] {
            XCTAssertThrowsError(try TaxRate(basisPoints: value)) {
                XCTAssertEqual($0 as? PosError, .invalidTaxRate(basisPoints: value))
            }
        }
    }

    func testDecodingAlsoRejectsInvalidValues() throws {
        XCTAssertEqual(try JSONDecoder().decode([TaxRate].self, from: Data("[1000]".utf8)), [rate(1_000)])
        XCTAssertThrowsError(try JSONDecoder().decode([TaxRate].self, from: Data("[0]".utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode([BusinessDate].self, from: Data("[\"2027-02-30\"]".utf8)))
    }

    func testMissingAndOverlappingTaxRatesAreDistinctErrors() async throws {
        let repository = MockTaxRateRepository(rates: try [
            TaxRateRecord(id: 1, category: .standard, rate: rate(300), validFrom: day("2030-01-01"), validTo: day("2030-01-31")),
            TaxRateRecord(id: 2, category: .standard, rate: rate(400), validFrom: day("2030-01-31"), validTo: nil)
        ])
        // 両端を含む
        let first = try await repository.taxRate(for: .standard, on: day("2030-01-01"))
        XCTAssertEqual(first, rate(300))
        let second = try await repository.taxRate(for: .standard, on: day("2030-02-01"))
        XCTAssertEqual(second, rate(400))

        await assertThrows(.taxRateNotFound(category: .standard, businessDate: day("2029-12-31"))) {
            _ = try await repository.taxRate(for: .standard, on: day("2029-12-31"))
        }
        await assertThrows(.taxRateNotFound(category: .reduced, businessDate: day("2030-01-01"))) {
            _ = try await repository.taxRate(for: .reduced, on: day("2030-01-01"))
        }
        await assertThrows(.taxRatePeriodOverlap(category: .standard, businessDate: day("2030-01-31"))) {
            _ = try await repository.taxRate(for: .standard, on: day("2030-01-31"))
        }
    }

    func testCalculationStopsWhenAnyTaxRateIsMissing() async throws {
        let standardOnly = DevelopmentFixtures.fictionalTaxRates.filter { $0.category == .standard }
        let calculator = MockTaxCalculator(taxRates: MockTaxRateRepository(rates: standardOnly))
        let items = [try item(100), try item(100, .reduced)]
        await assertThrows(.taxRateNotFound(category: .reduced, businessDate: today)) {
            _ = try await calculator.calculate(items: items, businessDate: self.today, settings: self.excluded)
        }
    }

    // MARK: カートの明細

    func testCartItemConvertsToSaleItem() throws {
        let department = Department(id: 3, name: "酒類", defaultTaxCategory: .standard, sortOrder: 1)
        let cartItem = try CartItem(department: department, unitPrice: 250, quantity: 4)
        XCTAssertEqual(cartItem.amount, 1_000)

        let saleId = UUID()
        XCTAssertEqual(
            cartItem.makeSaleItem(saleId: saleId, appliedTaxRate: rate(2_000)),
            SaleItemRecord(
                id: cartItem.id, saleId: saleId, departmentId: 3, taxCategory: .standard,
                appliedTaxRate: rate(2_000), unitPrice: 250, quantity: 4, originalSaleItemId: nil
            )
        )
    }

    func testCartItemRejectsInvalidValues() {
        XCTAssertThrowsError(try item(-1)) { XCTAssertEqual($0 as? PosError, .invalidUnitPrice(-1)) }
        XCTAssertThrowsError(try item(100, quantity: 0)) { XCTAssertEqual($0 as? PosError, .invalidQuantity(0)) }
        XCTAssertThrowsError(try item(.max, quantity: 2)) { XCTAssertEqual($0 as? PosError, .amountOverflow) }
    }

    // MARK: 計算結果と売上

    func testSummariesAreRoundedOncePerRateInBothModes() async throws {
        // 架空の5%。明細ごとに切り捨てると税額は0円になる。
        let items = [try item(19, .reduced), try item(19, .reduced), try item(100)]

        let exclusive = try await makeSale(items, settings: excluded)
        XCTAssertEqual(exclusive.taxSummaries.map(\.taxRate), [rate(2_000), rate(500)])
        XCTAssertEqual(exclusive.taxSummaries.map(\.taxableAmount), [100, 38])
        XCTAssertEqual(exclusive.taxSummaries.map(\.taxAmount), [20, 1])
        XCTAssertEqual(exclusive.sale.totalAmount, 159)

        let inclusive = try await makeSale(items, settings: included)
        XCTAssertEqual(inclusive.taxSummaries.map(\.taxableAmount), [84, 37])
        XCTAssertEqual(inclusive.taxSummaries.map(\.taxAmount), [16, 1])
        XCTAssertEqual(inclusive.sale.totalAmount, 138)
    }

    func testSaleCannotBeConfirmedAfterMidnightWithOldCalculation() async throws {
        let result = try await MockTaxCalculator().calculate(items: [try item(100)], businessDate: today, settings: excluded)
        let nextDay = ISO8601DateFormatter().date(from: "2027-01-03T15:00:00Z")!
        XCTAssertThrowsError(try SaleTransaction(calculation: result, paymentMethod: .cash, createdAt: nextDay)) {
            XCTAssertEqual($0 as? PosError, .businessDateChanged(calculated: self.today, current: day("2027-01-04")))
        }
    }

    func testValidateRejectsInconsistentTotals() async throws {
        let valid = try await makeSale([try item(100)], settings: excluded)
        let summary = valid.taxSummaries[0]
        let broken = SaleTransaction(sale: valid.sale, items: valid.items, taxSummaries: [
            SaleTaxSummaryRecord(id: summary.id, saleId: summary.saleId, taxRate: summary.taxRate,
                                 taxableAmount: summary.taxableAmount + 1, taxAmount: summary.taxAmount - 1)
        ])
        XCTAssertThrowsError(try broken.validate())
        XCTAssertThrowsError(try SaleTransaction(sale: valid.sale, items: valid.items, taxSummaries: []).validate())
        XCTAssertThrowsError(try SaleTransaction(sale: valid.sale, items: [], taxSummaries: []).validate()) {
            XCTAssertEqual($0 as? PosError, .emptyCart)
        }
    }

    func testSaveFailureLeavesNothing() async throws {
        let failure = PosError.storageFailure(reason: "テスト")
        let repository = MockSaleRepository(saveError: failure)
        let transaction = try await makeSale([try item(100)], settings: excluded)

        await assertThrows(failure) { try await repository.save(transaction) }
        let afterFailure = try await repository.fetchSale(id: transaction.sale.id)
        XCTAssertNil(afterFailure)

        await repository.setSaveError(nil)
        try await repository.save(transaction)
        let saved = try await repository.fetchSale(id: transaction.sale.id)
        XCTAssertEqual(saved, transaction)
    }

    func testRefundInheritsOriginalRateEvenWhenRateIsNoLongerRegistered() async throws {
        let repository = MockSaleRepository()
        let original = try await makeSale([try item(110, quantity: 3)], settings: included)
        try await repository.save(original)

        let refundItem = try CartItem(refunding: original.items[0], departmentName: "テスト", quantity: 1)
        XCTAssertEqual(refundItem.amount, -110)
        let context = try await repository.fetchRefundContext(originalSaleId: original.sale.id)
        XCTAssertThrowsError(try CartItem(refunding: original.items[0], departmentName: "テスト", quantity: 4)) {
            XCTAssertEqual($0 as? PosError, .invalidQuantity(4))
        }

        let noRates = MockTaxCalculator(taxRates: MockTaxRateRepository(rates: []))
        let result = try await noRates.calculateRefund(items: [refundItem], context: context, businessDate: today)
        XCTAssertEqual(result.items[0].appliedTaxRate, original.items[0].appliedTaxRate)

        let refund = try SaleTransaction(
            calculation: result, kind: .refund, originalSaleId: original.sale.id, paymentMethod: .cash, createdAt: noon
        )
        XCTAssertEqual(refund.sale.totalAmount, -110)
        XCTAssertEqual(refund.items[0].originalSaleItemId, original.items[0].id)
        try await repository.save(refund)
        let saved = try await repository.fetchRefundContext(originalSaleId: original.sale.id)
        XCTAssertEqual(saved, RefundContext(original: original, refunds: [refund]))

        await assertThrows(.saleNotFound(id: original.sale.id)) { try await MockSaleRepository().save(refund) }
    }

    func testTaxSettingsStartUnconfigured() async throws {
        let repository = MockTaxSettingsRepository(settings: nil)
        let initial = try await repository.fetchTaxSettings()
        XCTAssertNil(initial)
        for scope in TaxCategorySwitchScope.allCases {
            let settings = StoreTaxSettings(calculation: included, switchScope: scope)
            try await repository.saveTaxSettings(settings)
            let saved = try await repository.fetchTaxSettings()
            XCTAssertEqual(saved, settings)
        }
    }
}
