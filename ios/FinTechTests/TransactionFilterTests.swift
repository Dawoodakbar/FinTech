import Foundation
import Testing
@testable import FinTech

/// Phase 2: search, filters and grouping on the account history screen.
struct TransactionFilterTests {
    /// A fixed "now" so the tests give the same result on any day.
    private let now = Date(timeIntervalSince1970: 1_796_000_000)

    private func tx(_ rupees: Int64, _ text: String, daysAgo: Double = 0) -> Transaction {
        Transaction(id: UUID(), accountID: UUID(), amount: Money(minorUnits: rupees * 100, currency: "PKR"),
                    kind: rupees > 0 ? .deposit : .withdrawal, description: text,
                    date: now.addingTimeInterval(-daysAgo * 86_400))
    }

    @Test func emptyFilterShowsEverythingAndIsNotActive() {
        let filter = TransactionFilter()
        #expect(!filter.isActive)
        #expect(filter.matches(tx(-100, "Coffee"), now: now))
        #expect(filter.matches(tx(5_000, "Salary"), now: now))
    }

    @Test func moneyInAndMoneyOut() {
        var filter = TransactionFilter()
        filter.direction = .moneyIn
        #expect(filter.matches(tx(5_000, "Salary"), now: now))
        #expect(!filter.matches(tx(-100, "Coffee"), now: now))

        filter.direction = .moneyOut
        #expect(!filter.matches(tx(5_000, "Salary"), now: now))
        #expect(filter.matches(tx(-100, "Coffee"), now: now))
        #expect(filter.isActive && filter.hasNonSearchFilters)
    }

    @Test(arguments: [
        (TransactionFilter.Period.last7, 6.0, true), (.last7, 8.0, false),
        (.last30, 29.0, true), (.last30, 31.0, false),
        (.last90, 89.0, true), (.last90, 91.0, false),
        (.all, 400.0, true),
    ])
    func periodKeepsOnlyRecentTransactions(period: TransactionFilter.Period, daysAgo: Double, shown: Bool) {
        var filter = TransactionFilter()
        filter.period = period
        #expect(filter.matches(tx(-100, "Coffee", daysAgo: daysAgo), now: now) == shown)
    }

    @Test func searchMatchesDescriptionIgnoringCase() {
        var filter = TransactionFilter()
        filter.searchText = "  imtiaz "
        #expect(filter.isActive)
        #expect(!filter.hasNonSearchFilters)
        #expect(filter.matches(tx(-8_450, "Groceries – Imtiaz"), now: now))
        #expect(!filter.matches(tx(-6_000, "Fuel – PSO"), now: now))
    }

    @Test(arguments: ["8450", "8,450", "845"])
    func searchMatchesAmountWithOrWithoutCommas(query: String) {
        var filter = TransactionFilter()
        filter.searchText = query
        #expect(filter.matches(tx(-8_450, "Groceries"), now: now))
        #expect(!filter.matches(tx(-6_000, "Fuel"), now: now))
    }

    @Test func allFiltersMustMatchTogether() {
        var filter = TransactionFilter()
        filter.searchText = "salary"
        filter.direction = .moneyIn
        filter.period = .last30
        #expect(filter.matches(tx(250_000, "Salary – Acme", daysAgo: 2), now: now))
        #expect(!filter.matches(tx(250_000, "Salary – Acme", daysAgo: 40), now: now))   // too old
        #expect(!filter.matches(tx(-250_000, "Salary refund", daysAgo: 2), now: now))   // money out
    }

    @Test func groupsByDayNewestFirst() {
        let today = Date()
        let items = [
            Transaction(id: UUID(), accountID: UUID(), amount: rupees(-1), kind: .fee, description: "a",
                        date: today.addingTimeInterval(-86_400)),
            Transaction(id: UUID(), accountID: UUID(), amount: rupees(-2), kind: .fee, description: "b", date: today),
            Transaction(id: UUID(), accountID: UUID(), amount: rupees(-3), kind: .fee, description: "c",
                        date: today.addingTimeInterval(-1)),
        ]
        let days = TransactionDay.group(items)
        #expect(days.count == 2 || days.count == 3)      // 3 only if the test runs in the first second after midnight
        #expect(days.first?.title == "Today")
        #expect(days.map(\.date) == days.map(\.date).sorted(by: >))
        for day in days {
            #expect(day.transactions.map(\.date) == day.transactions.map(\.date).sorted(by: >))
        }
    }
}
