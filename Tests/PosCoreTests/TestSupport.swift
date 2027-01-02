@testable import PosIPadOSS

// テストの固定値用。不正な値はテストの書き間違いなので、その場で止める。
func rate(_ basisPoints: Int) -> TaxRate { try! TaxRate(basisPoints: basisPoints) }
func day(_ value: String) -> BusinessDate { try! BusinessDate(value) }
