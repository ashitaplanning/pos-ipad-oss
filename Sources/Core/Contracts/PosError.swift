import Foundation

/// アプリ共通のエラー。契約のプロトコルが投げるエラーはすべてこの型にそろえる。
/// SQLite などのエラーは、実装側で `storageFailure` に包む。
enum PosError: Error, Equatable, Sendable {
    // 税率・税設定（会計を止める）
    case taxRateNotFound(category: TaxCategory, businessDate: BusinessDate)
    case taxRatePeriodOverlap(category: TaxCategory, businessDate: BusinessDate)
    case invalidTaxRate(basisPoints: Int)
    case invalidTaxRatePeriod(from: BusinessDate, to: BusinessDate)
    case taxSettingsNotConfigured

    // 入力
    case invalidBusinessDate(String)
    case invalidUnitPrice(Int)
    case invalidQuantity(Int)
    case amountOverflow
    case emptyCart
    /// 販売の明細に、返品用の継承税率か返品元を指定した。
    case inheritedTaxRateNotAllowed
    /// 返品元の明細があるのに、継承税率がない。
    case inheritedTaxRateMissing

    // 売上
    /// 税計算のあとに日本時間の0時をまたいだ。計算し直してから確定する。
    case businessDateChanged(calculated: BusinessDate, current: BusinessDate)
    case inconsistentSale(reason: String)
    /// 同じIDで内容の違う売上が保存済み。
    case duplicateSale(id: UUID)
    /// 明細か税率別集計のIDが、別の売上ですでに使われている。
    case duplicateRecord(id: UUID)
    case saleNotFound(id: UUID)

    // 元売上のある返品
    case refundMismatch(RefundMismatch)
    /// 既存の返品と今回の分を合わせると、元の数量を超える。`remaining` は今回の分を引く前の残り。
    case refundQuantityExceeded(saleItemId: UUID, remaining: Int)
    /// 返品の累計額が元の額を超えるか、全部返品しても元の額と打ち消し合わない。
    /// ほかの返品が先に保存された可能性があるので、`RefundContext` を取り直して計算し直す。
    case refundAmountMismatch(taxRate: TaxRate)

    // 保存
    case storageFailure(reason: String)
}

/// 返品と元売上の食い違い。
enum RefundMismatch: Equatable, Sendable {
    /// 元売上を使わない計算に、返品元のある明細を渡した。または元売上の指定が違う。
    case originalSale
    /// 元の取引が販売ではない（返品の返品）。
    case originalIsNotSale
    case taxSettings
    /// 明細が元売上のものではない。
    case item
    case department
    case unitPrice
    case taxCategory
    case taxRate
}

extension PosError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case let .taxRateNotFound(category, date):
            return "\(date) の税率（\(category.rawValue)）が登録されていないため、会計できません。"
        case let .taxRatePeriodOverlap(category, date):
            return "\(date) の税率（\(category.rawValue)）が重複して登録されているため、会計できません。"
        case .invalidTaxRate:
            return "税率の値が正しくありません。"
        case let .invalidTaxRatePeriod(from, to):
            return "税率の期間が正しくありません（\(from)〜\(to)）。"
        case .taxSettingsNotConfigured:
            return "税込・税抜などの税の設定がまだ行われていません。"
        case let .invalidBusinessDate(value):
            return "営業日の形式が正しくありません（\(value)）。"
        case .invalidUnitPrice:
            return "金額が正しくありません。"
        case .invalidQuantity:
            return "数量が正しくありません。"
        case .amountOverflow:
            return "金額が大きすぎます。"
        case .emptyCart:
            return "明細がありません。"
        case .inheritedTaxRateNotAllowed, .inheritedTaxRateMissing:
            return "明細の税率の指定が正しくありません。"
        case .businessDateChanged:
            return "営業日が変わりました。金額を計算し直してください。"
        case .inconsistentSale:
            return "売上の内容に矛盾があるため、保存できません。"
        case .duplicateSale:
            return "同じ番号の売上がすでに保存されています。"
        case .duplicateRecord:
            return "売上の内容の番号が重複しているため、保存できません。"
        case .saleNotFound:
            return "売上が見つかりません。"
        case .refundMismatch:
            return "返品の内容が元の売上と一致しません。"
        case let .refundQuantityExceeded(_, remaining):
            return "返品できる数を超えています（残り\(remaining)）。"
        case .refundAmountMismatch:
            return "返品の金額が元の売上と合いません。計算し直してください。"
        case .storageFailure:
            return "データの読み書きに失敗しました。"
        }
    }
}
