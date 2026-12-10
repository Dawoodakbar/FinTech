import Foundation

/// An amount of money in integer minor units (cents/paisa). Never use Double for money.
struct Money: Hashable, Comparable, Sendable, Codable {
    let minorUnits: Int64
    let currency: String

    static func zero(_ currency: String) -> Money { Money(minorUnits: 0, currency: currency) }

    static func < (lhs: Money, rhs: Money) -> Bool {
        precondition(lhs.currency == rhs.currency, "Cannot compare different currencies")
        return lhs.minorUnits < rhs.minorUnits
    }

    static func + (lhs: Money, rhs: Money) -> Money {
        precondition(lhs.currency == rhs.currency, "Cannot add different currencies")
        return Money(minorUnits: lhs.minorUnits + rhs.minorUnits, currency: lhs.currency)
    }

    static prefix func - (value: Money) -> Money {
        Money(minorUnits: -value.minorUnits, currency: value.currency)
    }

    var isPositive: Bool { minorUnits > 0 }

    /// Decimal value, e.g. 12550 -> 125.50
    var decimalValue: Decimal { Decimal(minorUnits) / 100 }

    func formatted(locale: Locale = .current) -> String {
        decimalValue.formatted(.currency(code: currency).locale(locale))
    }

    /// Parses user input like "25", "25.5", "1,250.75" into Money.
    /// Returns nil for invalid, negative or more-than-2-decimal input.
    static func parse(_ text: String, currency: String) -> Money? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
        guard !cleaned.isEmpty,
              cleaned.allSatisfy({ $0.isNumber || $0 == "." }),
              cleaned.filter({ $0 == "." }).count <= 1 else { return nil }
        let parts = cleaned.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 2, parts[1].count > 2 { return nil }
        guard let decimal = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let minor = NSDecimalNumber(decimal: decimal * 100).int64Value
        return Money(minorUnits: minor, currency: currency)
    }
}
