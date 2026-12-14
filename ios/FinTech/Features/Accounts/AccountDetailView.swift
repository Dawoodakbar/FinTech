import SwiftUI

@MainActor
@Observable
final class AccountDetailViewModel {
    static let pageSize = 20

    let account: Account
    var filter = TransactionFilter()

    private(set) var transactions: [Transaction] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var hasMore = true
    private(set) var errorMessage: String?
    /// Error while fetching an older page — shown as a small retry row, the list stays visible.
    private(set) var loadMoreError: String?

    private let banking: any BankingService

    init(account: Account, banking: any BankingService) {
        self.account = account
        self.banking = banking
    }

    var visibleTransactions: [Transaction] { transactions.filter { filter.matches($0) } }
    var days: [TransactionDay] { TransactionDay.group(visibleTransactions) }

    /// Totals of what's currently shown (respects search + filters).
    var totalIn: Money {
        Money(minorUnits: visibleTransactions.filter(\.amount.isPositive).reduce(0) { $0 + $1.amount.minorUnits },
              currency: account.balance.currency)
    }
    var totalOut: Money {
        Money(minorUnits: visibleTransactions.filter { !$0.amount.isPositive }.reduce(0) { $0 + $1.amount.minorUnits },
              currency: account.balance.currency)
    }

    /// First page (also used by pull-to-refresh and "Try again").
    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await banking.transactions(accountID: account.id, before: nil, limit: Self.pageSize)
            transactions = page
            hasMore = page.count == Self.pageSize
            errorMessage = nil
            loadMoreError = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Next (older) page — called when the last row scrolls into view.
    func loadMore() async {
        guard hasMore, !isLoadingMore, !isLoading, let oldest = transactions.last else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await banking.transactions(accountID: account.id, before: oldest.date, limit: Self.pageSize)
            let known = Set(transactions.map(\.id))
            transactions += page.filter { !known.contains($0.id) }
            hasMore = page.count == Self.pageSize
            loadMoreError = nil
        } catch {
            loadMoreError = error.localizedDescription
        }
    }

    func clearFilters() {
        filter = TransactionFilter()
    }
}

struct AccountDetailView: View {
    @State private var model: AccountDetailViewModel
    @State private var copiedNumber = false

    init(account: Account, banking: any BankingService) {
        _model = State(initialValue: AccountDetailViewModel(account: account, banking: banking))
    }

    var body: some View {
        List {
            summarySection
            content
        }
        .navigationTitle(model.account.name)
        .searchable(text: $model.filter.searchText, prompt: "Search description or amount")
        .toolbar { filterMenu }
        .task { if model.transactions.isEmpty { await model.load() } }
        .refreshable { await model.load() }
        .navigationDestination(for: Transaction.self) { tx in
            TransactionDetailView(transaction: tx, accountName: model.account.name)
        }
    }

    // MARK: Sections

    private var summarySection: some View {
        Section {
            LabeledContent("Balance") {
                Text(model.account.balance.formatted()).font(.title3.bold()).monospacedDigit()
            }
            LabeledContent("Type", value: model.account.type.displayName)
            if !model.account.number.isEmpty {
                LabeledContent("Account number") {
                    HStack(spacing: 8) {
                        Text(model.account.number).font(.body.monospaced()).textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = model.account.number
                            copiedNumber = true
                        } label: {
                            Image(systemName: copiedNumber ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(copiedNumber ? "Copied" : "Copy account number")
                    }
                }
            }
            if model.filter.isActive && !model.visibleTransactions.isEmpty {
                LabeledContent("Money in (shown)") {
                    Text(model.totalIn.formatted()).foregroundStyle(.green).monospacedDigit()
                }
                LabeledContent("Money out (shown)") {
                    Text(model.totalOut.formatted()).monospacedDigit()
                }
            }
        } footer: {
            if model.filter.hasNonSearchFilters {
                HStack {
                    Text("Filtered: \(model.filter.direction.rawValue) · \(model.filter.period.rawValue)")
                    Spacer()
                    Button("Clear") { model.clearFilters() }.font(.footnote)
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading && model.transactions.isEmpty {
            Section {
                HStack { Spacer(); ProgressView("Loading transactions…"); Spacer() }
                    .padding(.vertical, 24)
            }
        } else if let error = model.errorMessage, model.transactions.isEmpty {
            Section {
                ContentUnavailableView {
                    Label("Couldn't load transactions", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try again") { Task { await model.load() } }.buttonStyle(.borderedProminent)
                }
            }
        } else if model.transactions.isEmpty {
            Section {
                ContentUnavailableView("No transactions yet",
                                       systemImage: "tray",
                                       description: Text("Money in and out of this account will appear here."))
            }
        } else if model.visibleTransactions.isEmpty {
            Section {
                if model.filter.hasNonSearchFilters {
                    ContentUnavailableView {
                        Label("No matching transactions", systemImage: "line.3.horizontal.decrease.circle")
                    } description: {
                        Text("Nothing matches your filters in the history loaded so far.")
                    } actions: {
                        Button("Clear filters") { model.clearFilters() }
                    }
                } else {
                    ContentUnavailableView.search(text: model.filter.searchText)
                }
                if model.hasMore { loadMoreRow }
            }
        } else {
            ForEach(model.days) { day in
                Section(day.title) {
                    ForEach(day.transactions) { tx in
                        NavigationLink(value: tx) { TransactionRow(transaction: tx) }
                    }
                }
            }
            Section { footerRow }
        }
    }

    @ViewBuilder
    private var footerRow: some View {
        if let error = model.loadMoreError {
            VStack(alignment: .leading, spacing: 6) {
                Text(error).font(.footnote).foregroundStyle(.red)
                Button("Try again") { Task { await model.loadMore() } }
            }
        } else if model.hasMore {
            loadMoreRow
        } else {
            Text("That's all your history")
                .font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }

    /// Appearing on screen triggers the next page (infinite scroll).
    private var loadMoreRow: some View {
        HStack {
            Spacer()
            if model.isLoadingMore {
                ProgressView()
            } else {
                Button("Load older transactions") { Task { await model.loadMore() } }.font(.footnote)
            }
            Spacer()
        }
        .task(id: model.transactions.count) { await model.loadMore() }
    }

    private var filterMenu: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("Show", selection: $model.filter.direction) {
                    ForEach(TransactionFilter.Direction.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Period", selection: $model.filter.period) {
                    ForEach(TransactionFilter.Period.allCases) { Text($0.rawValue).tag($0) }
                }
                if model.filter.isActive {
                    Divider()
                    Button("Clear all", role: .destructive) { model.clearFilters() }
                }
            } label: {
                Label("Filter", systemImage: model.filter.hasNonSearchFilters
                      ? "line.3.horizontal.decrease.circle.fill"
                      : "line.3.horizontal.decrease.circle")
            }
        }
    }
}

struct TransactionRow: View {
    let transaction: Transaction

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: transaction.kind.symbol)
                .foregroundStyle(transaction.amount.isPositive ? .green : .secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(transaction.description).lineLimit(1)
                Text(transaction.date, style: .time).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(transaction.amount.formatted())
                .monospacedDigit()
                .foregroundStyle(transaction.amount.isPositive ? .green : .primary)
        }
        .accessibilityElement(children: .combine)
    }
}

extension Transaction.Kind {
    var symbol: String {
        switch self {
        case .deposit: "arrow.down.circle"
        case .withdrawal: "arrow.up.circle"
        case .transfer: "arrow.left.arrow.right.circle"
        case .fee: "doc.text"
        case .reversal: "arrow.uturn.backward.circle"
        }
    }

    var displayName: String {
        switch self {
        case .deposit: "Deposit"
        case .withdrawal: "Payment"
        case .transfer: "Transfer"
        case .fee: "Bill / fee"
        case .reversal: "Reversal"
        }
    }
}

#Preview("Account – history") {
    NavigationStack {
        AccountDetailView(account: PreviewData.checking, banking: PreviewData.banking)
    }
}

#Preview("Account – no transactions") {
    NavigationStack {
        AccountDetailView(account: PreviewData.checking, banking: PreviewBankingStub(.empty))
    }
}

#Preview("Account – offline") {
    NavigationStack {
        AccountDetailView(account: PreviewData.checking, banking: PreviewBankingStub(.offline))
    }
}

#Preview("Account – loading") {
    NavigationStack {
        AccountDetailView(account: PreviewData.checking, banking: PreviewBankingStub(.loading))
    }
}

#Preview("Transaction rows", traits: .sizeThatFitsLayout) {
    List {
        TransactionRow(transaction: PreviewData.moneyIn)
        TransactionRow(transaction: PreviewData.moneyOut)
        TransactionRow(transaction: PreviewData.bill)
    }
    .frame(height: 260)
}
