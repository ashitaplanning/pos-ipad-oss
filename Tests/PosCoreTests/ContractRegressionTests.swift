import XCTest
@testable import PosIPadOSS

/// PR #2 のクロスレビューで見つかった不正な例と、境界値の回帰テスト。
/// 税率はすべて架空の値（標準20%、食品5%）で、実際の消費税率ではない。
final class ContractRegressionTests: XCTestCase {
    private let calculator = MockTaxCalculator()
    private let noon = ISO8601DateFormatter().date(from: "2027-01-03T03:00:00Z")!
    private let today = day("2027-01-03")
    private let excluded = TaxCalculationSettings(priceEntryMode: .taxExcluded, rounding: .down)
    private let included = TaxCalculationSettings(priceEntryMode: .taxIncluded, rounding: .down)

    private var allSettings: [TaxCalculationSettings] {
        PriceEntryMode.allCases.flatMap { mode in
            TaxRounding.allCases.map { TaxCalculationSettings(priceEntryMode: mode, rounding: $0) }
        }
    }

    private func item(_ unitPrice: Int, quantity: Int = 1, _ category: TaxCategory = .standard) throws -> CartItem {
        try CartItem(departmentId: 7, departmentName: "テスト", unitPrice: unitPrice, quantity: quantity, taxCategory: category)
    }

    private func makeSale(_ items: [CartItem], _ settings: TaxCalculationSettings) async throws -> SaleTransaction {
        let result = try await calculator.calculate(items: items, businessDate: today, settings: settings)
        return try SaleTransaction(calculation: result, paymentMethod: .cash, createdAt: noon)
    }

    private func makeRefund(
        _ quantities: [(SaleItemRecord, Int)], in context: RefundContext
    ) async throws -> SaleTransaction {
        let items = try quantities.map { try CartItem(refunding: $0.0, departmentName: "テスト", quantity: $0.1) }
        let result = try await calculator.calculateRefund(items: items, context: context, businessDate: today)
        return try SaleTransaction(
            calculation: result, kind: .refund, originalSaleId: context.original.sale.id,
            paymentMethod: .cash, createdAt: noon
        )
    }

    /// 計算を通さずに直接組み立てた、1明細・1税率の取引。
    private func direct(
        _ kind: SaleKind = .sale, unitPrice: Int = 100, quantity: Int = 1, taxable: Int, tax: Int,
        total: Int? = nil, rate taxRate: TaxRate = rate(2_000), settings: TaxCalculationSettings? = nil,
        department: Int = 7, category: TaxCategory = .standard,
        originalSaleId: UUID? = nil, originalItemId: UUID? = nil, createdAt: Date? = nil
    ) -> SaleTransaction {
        let id = UUID()
        return SaleTransaction(
            sale: SaleRecord(
                id: id, kind: kind, businessDate: today, originalSaleId: originalSaleId,
                totalAmount: total ?? taxable + tax, paymentMethod: .cash, taxSettings: settings ?? excluded,
                createdAt: SaleTimestamp(createdAt ?? noon)
            ),
            items: [SaleItemRecord(
                id: UUID(), saleId: id, departmentId: department, taxCategory: category, appliedTaxRate: taxRate,
                unitPrice: unitPrice, quantity: quantity, originalSaleItemId: originalItemId
            )],
            taxSummaries: [SaleTaxSummaryRecord(
                id: UUID(), saleId: id, taxRate: taxRate, taxableAmount: taxable, taxAmount: tax
            )]
        )
    }

    private func error(_ body: () async throws -> Void) async -> PosError? {
        do {
            try await body()
            return nil
        } catch {
            return error as? PosError
        }
    }

    private func isInconsistent(_ transaction: SaleTransaction) -> Bool {
        do {
            try transaction.validate()
        } catch PosError.inconsistentSale {
            return true
        } catch {}
        return false
    }

    // MARK: 要修正1 税率の継承

    func testSaleCannotBypassTaxRateLookup() {
        func make(quantity: Int, rate: TaxRate?, original: UUID?) throws {
            _ = try CartItem(departmentId: 7, departmentName: "テスト", unitPrice: 100, quantity: quantity,
                             taxCategory: .standard, inheritedTaxRate: rate, originalSaleItemId: original)
        }
        XCTAssertThrowsError(try make(quantity: 1, rate: rate(500), original: nil)) {
            XCTAssertEqual($0 as? PosError, .inheritedTaxRateNotAllowed)
        }
        XCTAssertThrowsError(try make(quantity: 1, rate: nil, original: UUID())) {
            XCTAssertEqual($0 as? PosError, .inheritedTaxRateNotAllowed)
        }
        XCTAssertThrowsError(try make(quantity: -1, rate: nil, original: UUID())) {
            XCTAssertEqual($0 as? PosError, .inheritedTaxRateMissing)
        }
        XCTAssertNoThrow(try make(quantity: -1, rate: rate(500), original: UUID()))
    }

    // MARK: 要修正2 金額の符号

    func testValidateRejectsWrongSigns() {
        XCTAssertTrue(isInconsistent(direct(taxable: 100, tax: -200)))
        XCTAssertTrue(isInconsistent(direct(taxable: -20, tax: 120, settings: included)))
        XCTAssertTrue(isInconsistent(direct(.refund, quantity: -1, taxable: -100, tax: 200)))
        XCTAssertTrue(isInconsistent(direct(.refund, quantity: -1, taxable: 20, tax: -120, settings: included)))
        XCTAssertFalse(isInconsistent(direct(taxable: 100, tax: 20)))
        XCTAssertFalse(isInconsistent(direct(.refund, quantity: -1, taxable: -100, tax: -20)))
    }

    func testZeroAmountsAreAllowed() async throws {
        for settings in allSettings {
            let sale = try await makeSale([try item(0)], settings)
            XCTAssertEqual(sale.sale.totalAmount, 0)
            let refund = try await makeRefund([(sale.items[0], 1)], in: RefundContext(original: sale, refunds: []))
            XCTAssertEqual(refund.sale.totalAmount, 0)
        }
        // 税込1円の切上げでは、対象額が0円になる。
        let roundedUp = try await makeSale([try item(1)], TaxCalculationSettings(priceEntryMode: .taxIncluded, rounding: .up))
        XCTAssertEqual(roundedUp.taxSummaries.map(\.taxableAmount), [0])
        XCTAssertEqual(roundedUp.taxSummaries.map(\.taxAmount), [1])
    }

    // MARK: 要修正3 元売上との照合

    func testSaveRejectsRefundThatDiffersFromOriginal() async throws {
        let repository = MockSaleRepository()
        let original = try await makeSale([try item(100)], excluded)
        let other = try await makeSale([try item(100)], excluded)
        try await repository.save(original)
        try await repository.save(other)
        let saleId = original.sale.id
        let itemId = original.items[0].id

        let cases: [(SaleTransaction, RefundMismatch)] = [
            (direct(.refund, quantity: -1, taxable: -100, tax: -20, originalSaleId: saleId, originalItemId: UUID()), .item),
            (direct(.refund, quantity: -1, taxable: -100, tax: -20, originalSaleId: saleId, originalItemId: other.items[0].id), .item),
            (direct(.refund, quantity: -1, taxable: -100, tax: -5, rate: rate(500), originalSaleId: saleId, originalItemId: itemId), .taxRate),
            (direct(.refund, quantity: -1, taxable: -84, tax: -16, settings: included, originalSaleId: saleId, originalItemId: itemId), .taxSettings),
            (direct(.refund, unitPrice: 90, quantity: -1, taxable: -90, tax: -18, originalSaleId: saleId, originalItemId: itemId), .unitPrice),
            (direct(.refund, quantity: -1, taxable: -100, tax: -20, department: 8, originalSaleId: saleId, originalItemId: itemId), .department),
            (direct(.refund, quantity: -1, taxable: -100, tax: -20, category: .reduced, originalSaleId: saleId, originalItemId: itemId), .taxCategory)
        ]
        for (refund, mismatch) in cases {
            let thrown = await error { try await repository.save(refund) }
            XCTAssertEqual(thrown, .refundMismatch(mismatch))
        }

        // 全部返品なのに税額が打ち消し合わない
        let wrongTax = direct(.refund, quantity: -1, taxable: -100, tax: -19, originalSaleId: saleId, originalItemId: itemId)
        let amountError = await error { try await repository.save(wrongTax) }
        XCTAssertEqual(amountError, .refundAmountMismatch(taxRate: rate(2_000)))

        // 返品の返品
        let refund = direct(.refund, quantity: -1, taxable: -100, tax: -20, originalSaleId: saleId, originalItemId: itemId)
        try await repository.save(refund)
        let refundOfRefund = direct(.refund, quantity: -1, taxable: -100, tax: -20,
                                    originalSaleId: refund.sale.id, originalItemId: refund.items[0].id)
        let kindError = await error { try await repository.save(refundOfRefund) }
        XCTAssertEqual(kindError, .refundMismatch(.originalIsNotSale))

        // どの失敗も何も残していない
        let context = try await repository.fetchRefundContext(originalSaleId: saleId)
        XCTAssertEqual(context.refunds, [refund])
    }

    func testRefundQuantityCannotExceedOriginal() async throws {
        let repository = MockSaleRepository()
        let original = try await makeSale([try item(19, quantity: 2, .reduced)], excluded)
        try await repository.save(original)
        let source = original.items[0]
        let empty = RefundContext(original: original, refunds: [])

        // 同じ取引の中での超過
        let sameRequest = await error { _ = try await self.makeRefund([(source, 2), (source, 1)], in: empty) }
        XCTAssertEqual(sameRequest, .refundQuantityExceeded(saleItemId: source.id, remaining: 2))

        // 1個ずつ3回。3回目は古い context で計算しても保存で止まる。
        let stale = try await makeRefund([(source, 1)], in: empty)
        for _ in 0..<2 {
            let context = try await repository.fetchRefundContext(originalSaleId: original.sale.id)
            try await repository.save(try await makeRefund([(source, 1)], in: context))
        }
        let third = await error { try await repository.save(stale) }
        XCTAssertEqual(third, .refundQuantityExceeded(saleItemId: source.id, remaining: 0))
    }

    func testConcurrentFullRefundsSaveOnlyOne() async throws {
        let repository = MockSaleRepository()
        let original = try await makeSale([try item(100)], excluded)
        try await repository.save(original)
        let context = try await repository.fetchRefundContext(originalSaleId: original.sale.id)
        var refunds: [SaleTransaction] = []
        for _ in 0..<5 { refunds.append(try await makeRefund([(original.items[0], 1)], in: context)) }

        let successes = await withTaskGroup(of: Bool.self) { group in
            for refund in refunds {
                group.addTask { (try? await repository.save(refund)) != nil }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        XCTAssertEqual(successes, 1)
    }

    // MARK: 要修正4 営業日と確定時刻

    func testValidateRejectsCreatedAtOnAnotherBusinessDate() async throws {
        let midnight = ISO8601DateFormatter().date(from: "2027-01-03T15:00:00Z")!
        let expected = PosError.businessDateChanged(calculated: today, current: day("2027-01-04"))
        let transaction = direct(taxable: 100, tax: 20, createdAt: midnight)
        XCTAssertThrowsError(try transaction.validate()) { XCTAssertEqual($0 as? PosError, expected) }
        let thrown = await error { try await MockSaleRepository().save(transaction) }
        XCTAssertEqual(thrown, expected)

        // 23:59:59.9996 は切り捨てられ、翌日にならない。保存形式を往復しても変わらない。
        let beforeMidnight = SaleTimestamp(midnight.addingTimeInterval(-0.0004))
        XCTAssertEqual(beforeMidnight.businessDate, today)
        XCTAssertEqual(SaleTimestamp(epochMilliseconds: beforeMidnight.epochMilliseconds).businessDate, today)
        XCTAssertEqual(SaleTimestamp(midnight).businessDate, day("2027-01-04"))
    }

    // MARK: 要修正5 古い計算と二重タップ

    func testOldCalculationDoesNotMatchChangedCart() async throws {
        var food = try item(100, .reduced)
        let result = try await calculator.calculate(items: [food], businessDate: today, settings: excluded)
        XCTAssertTrue(result.matches(items: [food], businessDate: today, settings: excluded))
        XCTAssertFalse(result.matches(items: [food], businessDate: today, settings: included))
        XCTAssertFalse(result.matches(items: [food], businessDate: day("2027-01-04"), settings: excluded))
        food.taxCategory = .standard
        XCTAssertFalse(result.matches(items: [food], businessDate: today, settings: excluded))
    }

    func testSavingSameTransactionTwiceStoresItOnce() async throws {
        let repository = MockSaleRepository()
        let result = try await calculator.calculate(items: [try item(100)], businessDate: today, settings: excluded)
        let id = UUID()
        let transaction = try SaleTransaction(id: id, calculation: result, paymentMethod: .cash, createdAt: noon)
        try await repository.save(transaction)
        try await repository.save(transaction)
        let sales = try await repository.fetchSales(on: today)
        XCTAssertEqual(sales, [transaction.sale])

        let different = try SaleTransaction(id: id, calculation: result, paymentMethod: .card, createdAt: noon)
        let thrown = await error { try await repository.save(different) }
        XCTAssertEqual(thrown, .duplicateSale(id: id))
    }

    // MARK: ID の重複

    func testDuplicateRecordIdsAreRejected() async throws {
        let sale = try await makeSale([try item(100), try item(100, .reduced)], excluded)
        let sameId = sale.taxSummaries.map {
            SaleTaxSummaryRecord(id: sale.taxSummaries[0].id, saleId: $0.saleId, taxRate: $0.taxRate,
                                 taxableAmount: $0.taxableAmount, taxAmount: $0.taxAmount)
        }
        XCTAssertTrue(isInconsistent(SaleTransaction(sale: sale.sale, items: sale.items, taxSummaries: sameId)))

        // 同じカートの明細を別の売上に使い回した
        let repository = MockSaleRepository()
        let cartItem = try item(100)
        try await repository.save(try await makeSale([cartItem], excluded))
        let reused = try await makeSale([cartItem], excluded)
        let thrown = await error { try await repository.save(reused) }
        XCTAssertEqual(thrown, .duplicateRecord(id: cartItem.id))
    }

    // MARK: 端数処理

    func testRoundingInAllModesAndFullRefundCancelsOut() async throws {
        // 20% の 3円×1 と 5% の 5円×2。対象額と税額は 20%、5% の順。
        let expected: [(PriceEntryMode, TaxRounding, [Int], [Int])] = [
            (.taxExcluded, .down, [3, 10], [0, 0]),
            (.taxExcluded, .halfUp, [3, 10], [1, 1]),
            (.taxExcluded, .up, [3, 10], [1, 1]),
            (.taxIncluded, .down, [3, 10], [0, 0]),
            (.taxIncluded, .halfUp, [2, 10], [1, 0]),
            (.taxIncluded, .up, [2, 9], [1, 1])
        ]
        for (mode, rounding, taxable, tax) in expected {
            let settings = TaxCalculationSettings(priceEntryMode: mode, rounding: rounding)
            let sale = try await makeSale([try item(3), try item(5, quantity: 2, .reduced)], settings)
            XCTAssertEqual(sale.taxSummaries.map(\.taxableAmount), taxable, "\(settings)")
            XCTAssertEqual(sale.taxSummaries.map(\.taxAmount), tax, "\(settings)")

            let context = RefundContext(original: sale, refunds: [])
            let refund = try await makeRefund(sale.items.map { ($0, $0.quantity) }, in: context)
            XCTAssertEqual(refund.taxSummaries.map(\.taxableAmount), taxable.map { -$0 }, "\(settings)")
            XCTAssertEqual(refund.taxSummaries.map(\.taxAmount), tax.map { -$0 }, "\(settings)")
            XCTAssertNoThrow(try refund.validateRefund(in: context))
        }
    }

    /// 分割返品への対応は未決定。採用した場合に、今の契約で端数を調整できることだけを確かめる。
    func testSplitRefundsCanCancelOutWithinTheContract() async throws {
        for settings in allSettings {
            let repository = MockSaleRepository()
            let original = try await makeSale([try item(19, quantity: 7, .reduced), try item(3, quantity: 7)], settings)
            try await repository.save(original)
            for _ in 0..<7 {
                let context = try await repository.fetchRefundContext(originalSaleId: original.sale.id)
                try await repository.save(try await makeRefund(original.items.map { ($0, 1) }, in: context))
            }
            let context = try await repository.fetchRefundContext(originalSaleId: original.sale.id)
            XCTAssertEqual(
                original.sale.totalAmount + context.refunds.map(\.sale.totalAmount).reduce(0, +), 0, "\(settings)"
            )
        }
    }

    // MARK: 桁あふれ

    func testOverflowIsAnErrorNotACrash() async throws {
        XCTAssertThrowsError(try Yen.sum([.max, 1])) { XCTAssertEqual($0 as? PosError, .amountOverflow) }
        XCTAssertThrowsError(try direct(unitPrice: .max, taxable: .max, tax: 1, total: .max).validate()) {
            XCTAssertEqual($0 as? PosError, .amountOverflow)
        }
        let items = [try item(.max), try item(1)]
        let thrown = await error { _ = try await self.makeSale(items, self.excluded) }
        XCTAssertEqual(thrown, .amountOverflow)
    }

    // MARK: 一覧・営業日・税率の期間

    func testSalesOfADayAreNewestFirst() async throws {
        let repository = MockSaleRepository()
        func save(after seconds: Double) async throws -> UUID {
            let cart = try await calculator.calculate(items: [try item(100)], businessDate: today, settings: excluded)
            let sale = try SaleTransaction(calculation: cart, paymentMethod: .cash, createdAt: noon.addingTimeInterval(seconds))
            try await repository.save(sale)
            return sale.sale.id
        }
        let first = try await save(after: 0)
        let sameTime = [try await save(after: 5), try await save(after: 5)].sorted { $0.uuidString < $1.uuidString }
        let sales = try await repository.fetchSales(on: today)
        XCTAssertEqual(sales.map(\.id), sameTime + [first])
        let yesterday = try await repository.fetchSales(on: day("2027-01-02"))
        XCTAssertEqual(yesterday, [])
    }

    func testBusinessDateIgnoresDeviceTimeZone() {
        let saved = NSTimeZone.default
        defer { NSTimeZone.default = saved }
        // サモアでは 2011-12-30 が存在しないが、日本では実在する。
        NSTimeZone.default = TimeZone(identifier: "Pacific/Apia")!
        XCTAssertEqual(try BusinessDate("2011-12-30").rawValue, "2011-12-30")
    }

    func testTaxRatePeriodCannotBeReversed() throws {
        XCTAssertThrowsError(try TaxRateRecord(
            id: 1, category: .standard, rate: rate(300), validFrom: day("2030-04-02"), validTo: day("2030-04-01")
        )) {
            XCTAssertEqual($0 as? PosError, .invalidTaxRatePeriod(from: day("2030-04-02"), to: day("2030-04-01")))
        }
        let json = #"{"id":1,"category":"STD","rate":300,"validFrom":"2030-04-02","validTo":"2030-04-01"}"#
        XCTAssertThrowsError(try JSONDecoder().decode(TaxRateRecord.self, from: Data(json.utf8)))
        let valid = try TaxRateRecord(id: 1, category: .standard, rate: rate(300), validFrom: day("2030-04-01"), validTo: nil)
        XCTAssertEqual(try JSONDecoder().decode(TaxRateRecord.self, from: JSONEncoder().encode(valid)), valid)
    }

    func testOldCalculatorAlsoRejectsOverlappingRates() throws {
        let rates = try [500, 2_000].map {
            try TaxRateRecord(id: $0, category: .standard, rate: rate($0), validFrom: day("2030-01-01"), validTo: nil)
        }
        XCTAssertThrowsError(try TaxCalculator().resolveTaxRate(category: .standard, businessDate: day("2030-01-01"), rates: rates)) {
            XCTAssertEqual($0 as? PosError, .taxRatePeriodOverlap(category: .standard, businessDate: day("2030-01-01")))
        }
    }
}
