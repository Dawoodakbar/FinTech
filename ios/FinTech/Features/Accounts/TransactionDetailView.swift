import SwiftUI

/// Receipt-style view of one transaction.
struct TransactionDetailView: View {
    let transaction: Transaction
    let accountName: String
    @State private var copied = false

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: transaction.kind.symbol)
                        .font(.system(size: 40))
                        .foregroundStyle(transaction.amount.isPositive ? .green : .accentColor)
                    Text(transaction.amount.formatted())
                        .font(.largeTitle.bold())
                        .monospacedDigit()
                        .foregroundStyle(transaction.amount.isPositive ? .green : .primary)
                    Text(transaction.description)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }

            Section("Details") {
                LabeledContent("Type", value: transaction.kind.displayName)
                LabeledContent("Direction", value: transaction.amount.isPositive ? "Money in" : "Money out")
                LabeledContent("Account", value: accountName)
                LabeledContent("Date", value: transaction.date.formatted(date: .long, time: .shortened))
            }

            Section {
                LabeledContent("Reference") {
                    Text(transaction.id.uuidString.prefix(8).uppercased())
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                }
                Button(copied ? "Copied" : "Copy full reference") {
                    UIPasteboard.general.string = transaction.id.uuidString
                    copied = true
                }
                .disabled(copied)
            } footer: {
                Text("Quote this reference if you contact support about this transaction.")
            }
        }
        .navigationTitle("Transaction")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Money in") {
    NavigationStack {
        TransactionDetailView(transaction: PreviewData.moneyIn, accountName: "Main Account")
    }
}

#Preview("Money out") {
    NavigationStack {
        TransactionDetailView(transaction: PreviewData.moneyOut, accountName: "Main Account")
    }
}
