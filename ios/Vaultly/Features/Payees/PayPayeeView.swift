import SwiftUI

@MainActor
@Observable
final class PayPayeeViewModel {
    let payee: Payee
    private(set) var accounts: [Account] = []
    private(set) var limits: TransferLimits?
    var fromID: UUID?
    var amountText = ""
    var note = ""
    private(set) var isLoading = false
    private(set) var loadError: String?
    private(set) var isSending = false
    private(set) var errorMessage: String?
    /// Set when the payment succeeds; the view shows the receipt.
    var receipt: TransferReceipt?

    private let banking: any BankingService
    /// One key per payment attempt, reused on "Try again" → never pays twice.
    private var idempotencyKey = UUID().uuidString

    init(payee: Payee, banking: any BankingService) {
        self.payee = payee
        self.banking = banking
    }

    var source: Account? { accounts.first { $0.id == fromID } }

    var parsedAmount: Money? {
        guard let source else { return nil }
        return Money.parse(amountText, currency: source.balance.currency)
    }

    /// Checked as you type, so most problems show before pressing Send.
    /// The server checks all of this again — this is only for a friendlier screen.
    var validationMessage: String? {
        guard !amountText.isEmpty else { return nil }
        guard let amount = parsedAmount, amount.isPositive else { return BankingError.invalidAmount.localizedDescription }
        if let limits {
            if amount > limits.perTransfer {
                return "Max per transfer is \(limits.perTransfer.formatted())."
            }
            if amount > limits.remainingToday {
                return "You can send \(limits.remainingToday.formatted()) more today."
            }
        }
        if let source, amount > source.balance {
            return "Not enough balance. Available: \(source.balance.formatted())."
        }
        return nil
    }

    var canSend: Bool {
        guard let amount = parsedAmount, amount.isPositive else { return false }
        return source != nil && validationMessage == nil && !isSending
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            async let accountList = banking.accounts()
            async let currentLimits = banking.transferLimits()
            accounts = try await accountList
            limits = try await currentLimits
            if fromID == nil {
                fromID = (accounts.first { $0.type == .checking } ?? accounts.first)?.id
            }
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// `confirm` asks for Face ID / PIN. Without a yes, nothing is sent.
    func send(confirm: ConfirmAction) async {
        guard let source, let amount = parsedAmount, canSend else { return }
        isSending = true
        errorMessage = nil
        defer { isSending = false }
        guard await confirm("Confirm sending \(amount.formatted()) to \(payee.nickname).") else { return }
        do {
            let reference = try await banking.pay(payeeID: payee.id, from: source.id, amount: amount,
                                                  description: note, idempotencyKey: idempotencyKey)
            receipt = TransferReceipt(id: reference, amount: amount,
                                      fromName: "\(source.name) \(source.maskedNumber)",
                                      toName: payee.nickname,
                                      toDetail: "\(payee.holderName) · \(payee.maskedNumber)",
                                      note: note, date: Date())
            idempotencyKey = UUID().uuidString
        } catch {
            errorMessage = error.localizedDescription   // same key kept: "Try again" is safe
        }
    }
}

struct PayPayeeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @State private var model: PayPayeeViewModel
    @State private var confirming = false
    private let onSent: () -> Void

    init(payee: Payee, banking: any BankingService, onSent: @escaping () -> Void) {
        _model = State(initialValue: PayPayeeViewModel(payee: payee, banking: banking))
        self.onSent = onSent
    }

    var body: some View {
        Form {
            Section("To") {
                PayeeRow(payee: model.payee)
            }

            if let error = model.loadError, model.accounts.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("Couldn't load your accounts", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Try again") { Task { await model.load() } }
                    }
                }
            } else if model.accounts.isEmpty {
                Section { HStack { Spacer(); ProgressView(); Spacer() } }
            } else {
                Section("From") {
                    Picker("Account", selection: $model.fromID) {
                        ForEach(model.accounts) { account in
                            Text("\(account.name) (\(account.balance.formatted()))").tag(Optional(account.id))
                        }
                    }
                }

                Section {
                    TextField("Amount", text: $model.amountText)
                        .keyboardType(.decimalPad)
                        .font(.title2.monospacedDigit())
                    if let message = model.validationMessage {
                        Text(message).font(.footnote).foregroundStyle(.red)
                    }
                    TextField("Note (optional)", text: $model.note)
                } header: {
                    Text("Amount")
                } footer: {
                    if let limits = model.limits {
                        Text("Up to \(limits.perTransfer.formatted()) per transfer. \(limits.remainingToday.formatted()) of your \(limits.daily.formatted()) daily limit left today.")
                    }
                }

                if let error = model.errorMessage ?? appState.lock.errorMessage {
                    Section { Text(error).foregroundStyle(.red) }
                }

                Section {
                    Button {
                        confirming = true
                    } label: {
                        HStack {
                            Spacer()
                            if model.isSending { ProgressView() } else { Text("Review payment").bold() }
                            Spacer()
                        }
                    }
                    .disabled(!model.canSend)
                }
            }
        }
        .navigationTitle("Send money")
        .navigationBarTitleDisplayMode(.inline)
        .task { if model.accounts.isEmpty { await model.load() } }
        .confirmPINSheet()
        .confirmationDialog("Send \(model.parsedAmount?.formatted() ?? "") to \(model.payee.nickname)?",
                            isPresented: $confirming, titleVisibility: .visible) {
            Button("Send now") { Task { await model.send(confirm: appState.confirm) } }
        } message: {
            Text("From \(model.source?.name ?? ""). Money sent to another person can't be cancelled.")
        }
        .sheet(item: $model.receipt, onDismiss: {
            onSent()
            dismiss()       // back to the payee list
        }) { receipt in
            NavigationStack {
                TransferReceiptView(receipt: receipt) { model.receipt = nil }
            }
        }
    }
}

#Preview("Send to payee") {
    NavigationStack {
        PayPayeeView(payee: PreviewData.payee, banking: PreviewData.banking) {}
    }
    .environment(AppState.preview())
}

#Preview("Send to payee – offline") {
    NavigationStack {
        PayPayeeView(payee: PreviewData.payee, banking: PreviewBankingStub(.offline)) {}
    }
    .environment(AppState.preview())
}

#Preview("Send to payee – loading") {
    NavigationStack {
        PayPayeeView(payee: PreviewData.payee, banking: PreviewBankingStub(.loading)) {}
    }
    .environment(AppState.preview())
}
