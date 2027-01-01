import Foundation

enum TaxCategory: String, Codable, CaseIterable {
    case standard = "STD"
    case reduced = "FOOD"
}

struct TaxRateRecord: Identifiable, Codable {
    let id: Int
    let category: TaxCategory
    let ratePercent: Double
    let validFrom: String
    let validTo: String?
}

struct Department: Identifiable, Codable {
    let id: Int
    let name: String
    let defaultTaxCategory: TaxCategory
    let sortOrder: Int
}

struct SaleRecord: Identifiable, Codable {
    let id: UUID
    let businessDate: String
    let originalSaleId: UUID?
    let totalAmount: Int
    let paymentMethod: String
    let createdAt: Date
}

struct SaleItemRecord: Identifiable, Codable {
    let id: UUID
    let saleId: UUID
    let departmentId: Int
    let taxCategory: TaxCategory
    let appliedTaxRate: Double
    let unitPrice: Int
    let quantity: Int
}

struct SaleTaxSummaryRecord: Identifiable, Codable {
    let id: UUID
    let saleId: UUID
    let taxRate: Double
    let taxableAmount: Int
    let taxAmount: Int
}
