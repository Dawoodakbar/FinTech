import SwiftUI

@MainActor
@Observable
final class AccountDetailViewModel {
    let account: Account
    private(set) var transactions: [Transaction] = []
    private(set) var errorMessage: String?
    private let banking: any BankingService

    init(account: Account, banking: any BankingService) {
        self.account = account
        self.banking = banking
    }

    func load() async {
        do {
            transactions = try await banking.transactions(accountID: account.id)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct AccountDetailView: View {
    @State private var model: AccountDetailViewModel

    init(account: Account, banking: any BankingService) {
        _model = State(initialValue: AccountDetailViewModel(account: account, banking: banking))
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Balance", value: model.account.balance.formatted())
                LabeledContent("Type", value: model.account.type.displayName)
            }
            if let error = model.errorMessage {
                Section { Text(error).foregroundStyle(.red) }
            }
            Section("Transactions") {
                if model.transactions.isEmpty {
                    Text("No transactions yet").foregroundStyle(.secondary)
                }
                ForEach(model.transactions) { tx in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(tx.description)
                            Text(tx.date, style: .date).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(tx.amount.formatted())
                            .monospacedDigit()
                            .foregroundStyle(tx.amount.isPositive ? .green : .primary)
                    }
                }
            }
        }
        .navigationTitle(model.account.name)
        .task { await model.load() }
        .refreshable { await model.load() }
    }
}
