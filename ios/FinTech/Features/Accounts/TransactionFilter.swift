import Foundation

/// What the user picked in the search bar and filter menu on the account screen.
/// Pure logic (no UI), so it's easy to reason about and test.
struct TransactionFilter: Equatable {
    enum Direction: String, CaseIterable, Identifiable {
        case all = "All", moneyIn = "Money in", moneyOut = "Money out"
        var id: String { rawValue }
    }

    enum Period: String, CaseIterable, Identifiable {
        case all = "Any time", last7 = "Last 7 days", last30 = "Last 30 days", last90 = "Last 90 days"
        var id: String { rawValue }

        var days: Int? {
            switch self {
            case .all: nil
            case .last7: 7
            case .last30: 30
            case .last90: 90
            }
        }
    }

    var searchText = ""
    var direction: Direction = .all
    var period: Period = .all

    /// True when search or any filter is narrowing the list.
    var isActive: Bool { !trimmedSearch.isEmpty || direction != .all || period != .all }
    var hasNonSearchFilters: Bool { direction != .all || period != .all }

    private var trimmedSearch: String { searchText.trimmingCharacters(in: .whitespaces) }

    func matches(_ tx: Transaction, now: Date = Date()) -> Bool {
        switch direction {
        case .all: break
        case .moneyIn: if !tx.amount.isPositive { return false }
        case .moneyOut: if tx.amount.isPositive { return false }
        }
        if let days = period.days,
           let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: now),
           tx.date < cutoff {
            return false
        }
        let query = trimmedSearch
        guard !query.isEmpty else { return true }
        // Match the description, or the amount typed with or without separators ("8450", "8,450").
        if tx.description.localizedCaseInsensitiveContains(query) { return true }
        let digits = query.filter(\.isNumber)
        guard !digits.isEmpty else { return false }
        let amountDigits = String(abs(tx.amount.minorUnits / 100))
        return amountDigits.contains(digits)
    }
}

/// Transactions grouped under a day header ("Today", "Yesterday", "Mon, 2 Dec").
struct TransactionDay: Identifiable {
    let date: Date
    let transactions: [Transaction]
    var id: Date { date }

    static func group(_ transactions: [Transaction]) -> [TransactionDay] {
        let calendar = Calendar.current
        let byDay = Dictionary(grouping: transactions) { calendar.startOfDay(for: $0.date) }
        return byDay
            .map { TransactionDay(date: $0.key, transactions: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.date > $1.date }
    }

    var title: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
    }
}
