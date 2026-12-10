import Foundation
import Testing
@testable import FinTech

struct MoneyTests {
    @Test(arguments: [
        ("25", Int64(2500)),
        ("25.5", Int64(2550)),
        ("25.50", Int64(2550)),
        ("1,250.75", Int64(125_075)),
        ("0.01", Int64(1)),
    ])
    func parsesValidAmounts(input: String, expectedMinor: Int64) {
        #expect(Money.parse(input, currency: "PKR")?.minorUnits == expectedMinor)
    }

    @Test(arguments: ["", "abc", "-5", "1.234", "1.2.3", "12a"])
    func rejectsInvalidAmounts(input: String) {
        #expect(Money.parse(input, currency: "PKR") == nil)
    }

    @Test func addsAndNegates() {
        let a = Money(minorUnits: 1000, currency: "PKR")
        let b = Money(minorUnits: 250, currency: "PKR")
        #expect((a + b).minorUnits == 1250)
        #expect((-a).minorUnits == -1000)
        #expect(b < a)
    }

    @Test func formatsWithCurrency() {
        let text = Money(minorUnits: 125_050, currency: "USD").formatted(locale: Locale(identifier: "en_US"))
        #expect(text == "$1,250.50")
    }
}
