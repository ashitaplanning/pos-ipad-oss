import Foundation

// 金額はすべて円の整数（Int）。小数や Double は使わない。

// MARK: - 税

enum TaxCategory: String, Codable, CaseIterable, Sendable {
    case standard = "STD"
    case reduced = "FOOD"
}

/// 税率。1ベーシスポイント = 0.01% の整数で持つ（10% = 1000、1% = 100、0.78% = 78）。
/// 0% は表せない。税率が見つからないときに 0% で会計を続けられないようにするため。
struct TaxRate: Hashable, Comparable, Codable, Sendable {
    static let basisPointsPerWhole = 10_000

    let basisPoints: Int

    init(basisPoints: Int) throws {
        guard (1...Self.basisPointsPerWhole).contains(basisPoints) else {
            throw PosError.invalidTaxRate(basisPoints: basisPoints)
        }
        self.basisPoints = basisPoints
    }

    init(from decoder: Decoder) throws {
        try self.init(basisPoints: decoder.singleValueContainer().decode(Int.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(basisPoints)
    }

    static func < (lhs: TaxRate, rhs: TaxRate) -> Bool {
        lhs.basisPoints < rhs.basisPoints
    }

    /// 画面表示用。例: "10%"、"7.8%"、"0.78%"
    var displayText: String {
        let whole = basisPoints / 100
        let fraction = basisPoints % 100
        if fraction == 0 { return "\(whole)%" }
        if fraction % 10 == 0 { return "\(whole).\(fraction / 10)%" }
        return "\(whole)." + (fraction < 10 ? "0\(fraction)" : "\(fraction)") + "%"
    }
}

/// 営業日（日本時間の暦日）。"yyyy-MM-dd" の実在する日付だけを表す。
struct BusinessDate: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    /// "yyyy-MM-dd"。DB にもこの文字列で保存する。
    let rawValue: String

    /// 端末の暦やタイムゾーンの設定に左右されないよう、文字列の検査にも使う。
    private static let japanCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }()

    init(_ rawValue: String) throws {
        let parts = rawValue.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.utf8.count) == [4, 2, 2],
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              DateComponents(year: year, month: month, day: day).isValidDate(in: Self.japanCalendar)
        else {
            throw PosError.invalidBusinessDate(rawValue)
        }
        self.rawValue = rawValue
    }

    /// その時刻の日本時間の暦日。日本時間の0時で切り替わる。
    init(japanDateOf date: Date) {
        let parts = Self.japanCalendar.dateComponents([.year, .month, .day], from: date)
        rawValue = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    init(from decoder: Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    var description: String { rawValue }

    static func < (lhs: BusinessDate, rhs: BusinessDate) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// 売上の確定時刻。1970-01-01T00:00:00Z からのミリ秒の整数で持ち、DB にも整数で保存する。
/// ミリ秒未満は切り捨てる。四捨五入すると 23:59:59.9996 が翌日になるため。
struct SaleTimestamp: Hashable, Comparable, Codable, Sendable {
    let epochMilliseconds: Int

    init(epochMilliseconds: Int) {
        self.epochMilliseconds = epochMilliseconds
    }

    init(_ date: Date) {
        epochMilliseconds = Int((date.timeIntervalSince1970 * 1_000).rounded(.down))
    }

    var date: Date { Date(timeIntervalSince1970: Double(epochMilliseconds) / 1_000) }
    var businessDate: BusinessDate { BusinessDate(japanDateOf: date) }

    static func < (lhs: SaleTimestamp, rhs: SaleTimestamp) -> Bool {
        lhs.epochMilliseconds < rhs.epochMilliseconds
    }
}

/// `validFrom` と `validTo` は両端を含む。`validTo` が nil なら終了日なし。開始と終了の逆転はエラー。
struct TaxRateRecord: Identifiable, Codable, Equatable, Sendable {
    let id: Int
    let category: TaxCategory
    let rate: TaxRate
    let validFrom: BusinessDate
    let validTo: BusinessDate?

    init(id: Int, category: TaxCategory, rate: TaxRate, validFrom: BusinessDate, validTo: BusinessDate?) throws {
        if let validTo, validTo < validFrom {
            throw PosError.invalidTaxRatePeriod(from: validFrom, to: validTo)
        }
        self.id = id
        self.category = category
        self.rate = rate
        self.validFrom = validFrom
        self.validTo = validTo
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: values.decode(Int.self, forKey: .id),
            category: values.decode(TaxCategory.self, forKey: .category),
            rate: values.decode(TaxRate.self, forKey: .rate),
            validFrom: values.decode(BusinessDate.self, forKey: .validFrom),
            validTo: values.decodeIfPresent(BusinessDate.self, forKey: .validTo)
        )
    }

    func isValid(on businessDate: BusinessDate) -> Bool {
        validFrom <= businessDate && validTo.map { businessDate <= $0 } ?? true
    }
}

extension Sequence where Element == TaxRateRecord {
    /// 税区分と営業日に合う税率をちょうど1件に決める。0件も2件以上もエラー。
    func resolveTaxRate(for category: TaxCategory, on businessDate: BusinessDate) throws -> TaxRate {
        let matched = filter { $0.category == category && $0.isValid(on: businessDate) }
        guard let first = matched.first else {
            throw PosError.taxRateNotFound(category: category, businessDate: businessDate)
        }
        guard matched.count == 1 else {
            throw PosError.taxRatePeriodOverlap(category: category, businessDate: businessDate)
        }
        return first.rate
    }
}

/// 入力金額の扱い。
enum PriceEntryMode: String, Codable, CaseIterable, Sendable {
    case taxIncluded = "TAX_INCLUDED"
    case taxExcluded = "TAX_EXCLUDED"
}

/// 税額の1円未満の処理。返品は販売時とちょうど打ち消し合うように計算する（docs/spec.md 3.2）。
enum TaxRounding: String, Codable, CaseIterable, Sendable {
    case down = "DOWN"
    case halfUp = "HALF_UP"
    case up = "UP"
}

/// 会計1件の税計算に使う設定。売上と一緒に保存し、その返品にも使う。
struct TaxCalculationSettings: Codable, Equatable, Sendable {
    let priceEntryMode: PriceEntryMode
    let rounding: TaxRounding
}

/// 食品と標準の税率切替の単位。
enum TaxCategorySwitchScope: String, Codable, CaseIterable, Sendable {
    case item = "ITEM"
    case wholeSale = "WHOLE_SALE"
}

/// 店舗全体の税の設定。初回起動時に3つとも選んでもらう。既定値は持たない（2027-01-03 川松さん決定）。
struct StoreTaxSettings: Codable, Equatable, Sendable {
    let calculation: TaxCalculationSettings
    let switchScope: TaxCategorySwitchScope
}

// MARK: - 部門・カート

struct Department: Identifiable, Codable, Equatable, Sendable {
    let id: Int
    let name: String
    let defaultTaxCategory: TaxCategory
    let sortOrder: Int
}

/// カートの明細。不正な数量、金額の桁あふれ、税率の継承の誤りは作成時にエラーになる。
struct CartItem: Identifiable, Equatable, Sendable {
    let id: UUID
    let departmentId: Int
    let departmentName: String
    /// 入力された単価（0以上）。税込か税抜かは `TaxCalculationSettings.priceEntryMode` で決まる。
    let unitPrice: Int
    /// 販売は正、返品は負。0は不可。
    let quantity: Int
    var taxCategory: TaxCategory
    /// 返品時に元売上から引き継ぐ税率。販売（正の数量）には指定できず、販売の税率は必ず検索する。
    let inheritedTaxRate: TaxRate?
    /// 返品元の明細。指定するときは `inheritedTaxRate` も必須。
    let originalSaleItemId: UUID?

    /// 単価 × 数量。返品では負になる。
    let amount: Int

    init(
        id: UUID = UUID(),
        departmentId: Int,
        departmentName: String,
        unitPrice: Int,
        quantity: Int = 1,
        taxCategory: TaxCategory,
        inheritedTaxRate: TaxRate? = nil,
        originalSaleItemId: UUID? = nil
    ) throws {
        self.amount = try Yen.lineAmount(unitPrice: unitPrice, quantity: quantity)
        guard quantity < 0 || (inheritedTaxRate == nil && originalSaleItemId == nil) else {
            throw PosError.inheritedTaxRateNotAllowed
        }
        guard originalSaleItemId == nil || inheritedTaxRate != nil else {
            throw PosError.inheritedTaxRateMissing
        }
        self.id = id
        self.departmentId = departmentId
        self.departmentName = departmentName
        self.unitPrice = unitPrice
        self.quantity = quantity
        self.taxCategory = taxCategory
        self.inheritedTaxRate = inheritedTaxRate
        self.originalSaleItemId = originalSaleItemId
    }

    /// 部門キーから作る。税区分は部門の既定値。
    init(department: Department, unitPrice: Int, quantity: Int = 1) throws {
        try self.init(
            departmentId: department.id,
            departmentName: department.name,
            unitPrice: unitPrice,
            quantity: quantity,
            taxCategory: department.defaultTaxCategory
        )
    }

    /// 元売上の明細から返品の明細を作る。単価・税区分・税率は元の値を引き継ぐ。
    /// - Parameter quantity: 返品する数（正の数）。元の数量を超えられない。
    init(refunding original: SaleItemRecord, departmentName: String, quantity: Int) throws {
        guard quantity > 0, quantity <= original.quantity else {
            throw PosError.invalidQuantity(quantity)
        }
        try self.init(
            departmentId: original.departmentId,
            departmentName: departmentName,
            unitPrice: original.unitPrice,
            quantity: -quantity,
            taxCategory: original.taxCategory,
            inheritedTaxRate: original.appliedTaxRate,
            originalSaleItemId: original.id
        )
    }

    /// DB の明細に変換する。ID はカートの明細のものを使う。
    func makeSaleItem(saleId: UUID, appliedTaxRate: TaxRate) -> SaleItemRecord {
        SaleItemRecord(
            id: id,
            saleId: saleId,
            departmentId: departmentId,
            taxCategory: taxCategory,
            appliedTaxRate: appliedTaxRate,
            unitPrice: unitPrice,
            quantity: quantity,
            originalSaleItemId: originalSaleItemId
        )
    }
}

// MARK: - 売上

enum SaleKind: String, Codable, CaseIterable, Sendable {
    case sale = "SALE"
    case refund = "REFUND"
}

enum PaymentMethod: String, Codable, CaseIterable, Sendable {
    case cash
    case card
    case qr
}

struct SaleRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let kind: SaleKind
    let businessDate: BusinessDate
    /// 返品の元売上。
    let originalSaleId: UUID?
    /// 税込の総額。販売は0以上、返品は0以下。
    let totalAmount: Int
    let paymentMethod: PaymentMethod
    /// この会計で使った税計算の設定。返品も同じ設定で計算する。
    let taxSettings: TaxCalculationSettings
    /// 会計を確定した時刻。日本の暦日が `businessDate` と一致する。
    let createdAt: SaleTimestamp
}

struct SaleItemRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let saleId: UUID
    let departmentId: Int
    let taxCategory: TaxCategory
    let appliedTaxRate: TaxRate
    /// 入力された単価。税込か税抜かは売上の `taxSettings.priceEntryMode` で決まる。
    let unitPrice: Int
    /// 販売は正、返品は負。
    let quantity: Int
    /// 返品元の明細。
    let originalSaleItemId: UUID?
}

struct SaleTaxSummaryRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let saleId: UUID
    let taxRate: TaxRate
    /// 税抜の対象額（税込入力でも税抜に直した額）。販売は0以上、返品は0以下。
    let taxableAmount: Int
    /// 販売は0以上、返品は0以下。
    let taxAmount: Int
}

// MARK: - 円の計算

/// 桁あふれをクラッシュではなくエラーにする円の計算。
enum Yen {
    static func lineAmount(unitPrice: Int, quantity: Int) throws -> Int {
        guard unitPrice >= 0 else { throw PosError.invalidUnitPrice(unitPrice) }
        guard quantity != 0 else { throw PosError.invalidQuantity(quantity) }
        let (amount, overflow) = unitPrice.multipliedReportingOverflow(by: quantity)
        guard !overflow else { throw PosError.amountOverflow }
        return amount
    }

    static func sum(_ amounts: some Sequence<Int>) throws -> Int {
        try amounts.reduce(0) { total, amount in
            let (next, overflow) = total.addingReportingOverflow(amount)
            guard !overflow else { throw PosError.amountOverflow }
            return next
        }
    }
}
