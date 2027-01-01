import Foundation

struct CsvExporter {
    func exportSalesCSV(sales: [SaleRecord]) -> String {
        var lines = ["id,business_date,original_sale_id,total_amount,payment_method"]
        for sale in sales {
            let orig = sale.originalSaleId?.uuidString ?? ""
            lines.append("\(sale.id.uuidString),\(sale.businessDate),\(orig),\(sale.totalAmount),\(sale.paymentMethod)")
        }
        return lines.joined(separator: "\n")
    }
}
