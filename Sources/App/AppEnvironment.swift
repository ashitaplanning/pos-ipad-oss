import Foundation

@MainActor
final class AppEnvironment: ObservableObject {
    let databaseManager: DatabaseManager
    let taxCalculator: TaxCalculator
    let csvExporter: CsvExporter

    init() {
        self.databaseManager = DatabaseManager()
        self.taxCalculator = TaxCalculator()
        self.csvExporter = CsvExporter()
    }
}
