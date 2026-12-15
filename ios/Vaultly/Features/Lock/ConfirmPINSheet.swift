import SwiftUI

/// Asks "is it really you?" and returns the answer. The app passes `AppState.confirm`; tests pass a fake.
typealias ConfirmAction = @MainActor (_ reason: String) async -> Bool

/// The PIN pad that appears when a payment or new payee must be confirmed with the Vaultly PIN.
private struct ConfirmPINSheet: ViewModifier {
    @Environment(AppState.self) private var appState

    func body(content: Content) -> some View {
        let lock = appState.lock
        content.sheet(isPresented: Binding(get: { lock.isAskingForPIN },
                                           set: { if !$0 { lock.cancelConfirm() } })) {
            NavigationStack {
                VStack(spacing: 20) {
                    Text("Enter your PIN to confirm").font(.title3.bold())
                    Text(lock.errorMessage ?? " ")
                        .font(.callout)
                        .foregroundStyle(.red)
                    PINPad { lock.confirm(pin: $0) }
                    Spacer()
                }
                .padding()
                .navigationTitle("Confirm")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { lock.cancelConfirm() } }
                }
            }
        }
    }
}

extension View {
    /// Add to any screen that calls `AppState.confirm`.
    func confirmPINSheet() -> some View { modifier(ConfirmPINSheet()) }
}
