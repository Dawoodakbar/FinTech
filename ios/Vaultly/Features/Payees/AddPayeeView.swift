import SwiftUI

@MainActor
@Observable
final class AddPayeeViewModel {
    var accountNumber = ""
    var nickname = ""
    /// Masked holder name returned by "Verify". Saving is only allowed after verifying.
    private(set) var verifiedName: String?
    private(set) var isWorking = false
    private(set) var errorMessage: String?

    private var verifiedNumber: String?
    private let banking: any BankingService

    init(banking: any BankingService) {
        self.banking = banking
    }

    var digits: String { AccountNumber.normalize(accountNumber) }
    var canVerify: Bool { AccountNumber.isValid(digits) && !isWorking && verifiedName == nil }
    var canSave: Bool {
        let name = nickname.trimmingCharacters(in: .whitespaces)
        return verifiedName != nil && (1...40).contains(name.count) && !isWorking
    }

    /// Editing the number after verifying means it must be verified again.
    func accountNumberChanged() {
        if verifiedNumber != digits {
            verifiedName = nil
            verifiedNumber = nil
        }
        errorMessage = nil
    }

    func verify() async {
        guard AccountNumber.isValid(digits) else {
            errorMessage = BankingError.invalidAccountNumber.localizedDescription
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            let checked = digits
            verifiedName = try await banking.lookupAccount(number: checked)
            verifiedNumber = checked
            errorMessage = nil
        } catch BankingError.accountNotFound {
            errorMessage = "No Vaultly account has this number. Check it with the person you're paying."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// `confirm` asks for Face ID / PIN. Without a yes, the payee isn't saved.
    func save(confirm: ConfirmAction) async -> Payee? {
        guard canSave, let number = verifiedNumber else { return nil }
        isWorking = true
        defer { isWorking = false }
        guard await confirm("Confirm adding a new payee.") else { return nil }
        do {
            return try await banking.addPayee(nickname: nickname.trimmingCharacters(in: .whitespaces),
                                              accountNumber: number)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
}

/// Two steps: enter + verify the account number (shows the holder's masked name), then name and save.
struct AddPayeeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @State private var model: AddPayeeViewModel
    @FocusState private var focused: Field?
    private let onAdded: (Payee) -> Void

    enum Field { case number, nickname }

    init(banking: any BankingService, onAdded: @escaping (Payee) -> Void) {
        _model = State(initialValue: AddPayeeViewModel(banking: banking))
        self.onAdded = onAdded
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("10-digit account number", text: $model.accountNumber)
                        .keyboardType(.numberPad)
                        .textContentType(.none)
                        .font(.body.monospaced())
                        .focused($focused, equals: .number)
                    if model.verifiedName == nil {
                        Button {
                            Task { await model.verify() }
                        } label: {
                            HStack {
                                Text("Verify account")
                                if model.isWorking { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(!model.canVerify)
                    }
                } header: {
                    Text("Account number")
                } footer: {
                    Text("Ask the person for the account number shown on their account screen.")
                }

                if let name = model.verifiedName {
                    Section("Account holder") {
                        Label(name, systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                    }
                    Section {
                        TextField("e.g. Ayesha (sister)", text: $model.nickname)
                            .textInputAutocapitalization(.words)
                            .focused($focused, equals: .nickname)
                    } header: {
                        Text("Nickname")
                    } footer: {
                        Text("Only you see this name.")
                    }
                }

                if let error = model.errorMessage ?? appState.lock.errorMessage {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Add payee")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            if let payee = await model.save(confirm: appState.confirm) {
                                onAdded(payee)
                                dismiss()
                            }
                        }
                    }
                    .disabled(!model.canSave)
                }
            }
            .onChange(of: model.accountNumber) { model.accountNumberChanged() }
            .onChange(of: model.verifiedName) { _, name in if name != nil { focused = .nickname } }
            .onAppear { focused = .number }
            .confirmPINSheet()
        }
    }
}

#Preview("Add payee") {
    // Try 2003004005 (Bilal) → Verify → nickname → Save.
    AddPayeeView(banking: PreviewData.banking) { _ in }
        .environment(AppState.preview())
}

#Preview("Add payee – offline") {
    AddPayeeView(banking: PreviewBankingStub(.offline)) { _ in }
        .environment(AppState.preview())
}
