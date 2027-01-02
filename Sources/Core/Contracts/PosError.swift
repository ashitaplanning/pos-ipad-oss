import Foundation

/// アプリ共通のエラー。契約のプロトコルが投げるエラーはすべてこの型にそろえる。
/// SQLite などのエラーは、実装側で `storageFailure` に包む。
enum PosError: Error, Equatable, Sendable {
    // 税率・税設定（会計を止める）
    case taxRateNotFound(category: TaxCategory, businessDate: BusinessDate)
    case taxRatePeriodOverlap(category: TaxCategory, businessDate: BusinessDate)
    case invalidTaxRate(basisPoints: Int)
    case taxSettingsNotConfigured

    // 入力
    case invalidBusinessDate(String)
    case invalidUnitPrice(Int)
    case invalidQuantity(Int)
    case amountOverflow
    case emptyCart

    // 売上
    /// 税計算のあとに日本時間の0時をまたいだ。計算し直してから確定する。
    case businessDateChanged(calculated: BusinessDate, current: BusinessDate)
    case inconsistentSale(reason: String)
    case duplicateSale(id: UUID)
    case saleNotFound(id: UUID)

    // 保存
    case storageFailure(reason: String)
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
        case .businessDateChanged:
            return "営業日が変わりました。金額を計算し直してください。"
        case .inconsistentSale:
            return "売上の内容に矛盾があるため、保存できません。"
        case .duplicateSale:
            return "この売上はすでに保存されています。"
        case .saleNotFound:
            return "売上が見つかりません。"
        case .storageFailure:
            return "データの読み書きに失敗しました。"
        }
    }
}
