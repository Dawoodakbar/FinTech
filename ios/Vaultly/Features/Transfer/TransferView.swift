import SwiftUI

@MainActor
@Observable
final class TransferViewModel {
    let accounts: [Account]
    var fromID: UUID?
    var toID: UUID?
    var amountText = ""
    var note = ""
    private(set) var isSending = false
    private(set) var errorMessage: String?
    private(set) var didSucceed = false
    /// Shown after a successful transfer.
    var receipt: TransferReceipt?

    private let banking: any BankingService
    /// Created once per transfer attempt and reused on retry → no double charges.
    private var idempotencyKey = UUID().uuidString

    init(accounts: [Account], banking: any BankingService) {
        self.accounts = accounts
        self.banking = banking
        fromID = accounts.first?.id
        toID = accounts.dropFirst().first?.id
    }

    var source: Account? { accounts.first { $0.id == fromID } }

    var parsedAmount: Money? {
        guard let source else { return nil }
        return Money.parse(amountText, currency: source.balance.currency)
    }

    var canSend: Bool {
        guard let amount = parsedAmount, amount.isPositive else { return false }
        return fromID != nil && toID != nil && fromID != toID && !isSending
    }

    func send() async {
        guard let fromID, let toID else { return }
        guard let amount = parsedAmount, amount.isPositive else {
            errorMessage = BankingError.invalidAmount.localizedDescription
            return
        }
        isSending = true
        errorMessage = nil
        defer { isSending = false }
        do {
            let reference = try await banking.transfer(from: fromID, to: toID, amount: amount,
                                                       description: note, idempotencyKey: idempotencyKey)
            let destination = accounts.first { $0.id == toID }
            receipt = TransferReceipt(id: reference, amount: amount,
                                      fromName: source.map { "\($0.name) \($0.maskedNumber)" } ?? "",
                                      toName: destination?.name ?? "",
                                      toDetail: destination.map { "Your account · \($0.maskedNumber)" },
                                      note: note, date: Date())
            didSucceed = true
            idempotencyKey = UUID().uuidString   // next transfer is a new action
        } catch {
            errorMessage = error.localizedDescription   // keep the same key so "Try again" is safe
        }
    }
}

struct TransferView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: TransferViewModel
    @State private var confirming = false

    init(accounts: [Account], banking: any BankingService) {
        _model = State(initialValue: TransferViewModel(accounts: accounts, banking: banking))
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("From", selection: $model.fromID) {
                    ForEach(model.accounts) { Text("\($0.name) (\($0.balance.formatted()))").tag(Optional($0.id)) }
                }
                Picker("To", selection: $model.toID) {
                    ForEach(model.accounts) { Text($0.name).tag(Optional($0.id)) }
                }
                TextField("Amount", text: $model.amountText)
                    .keyboardType(.decimalPad)
                TextField("Note (optional)", text: $model.note)

                if let error = model.errorMessage {
                    Text(error).foregroundStyle(.red)
                }

                Button(model.isSending ? "Sending…" : "Review transfer") { confirming = true }
                    .disabled(!model.canSend)
            }
            .navigationTitle("Between my accounts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Close") { dismiss() } }
            .confirmationDialog("Send \(model.parsedAmount?.formatted() ?? "")?",
                                isPresented: $confirming, titleVisibility: .visible) {
                Button("Send") { Task { await model.send() } }
            }
            .navigationDestination(item: $model.receipt) { receipt in
                TransferReceiptView(receipt: receipt) { dismiss() }
            }
        }
    }
}

#Preview("Between my accounts") {
    TransferView(accounts: PreviewData.accounts, banking: PreviewData.banking)
}

#Preview("Between my accounts – offline") {
    // Pressing Send shows the "Can't reach the server" error.
    TransferView(accounts: PreviewData.accounts, banking: PreviewBankingStub(.offline))
}
