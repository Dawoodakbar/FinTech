import SwiftUI

/// Full screen shown instead of the dashboard while the app is locked.
/// The Face ID prompt opens by itself; the button is there if the user closed it.
struct LockView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let lock = appState.lock
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("Vaultly is locked").font(.title2.bold())
                Text("Unlock to see your accounts.")
                    .foregroundStyle(.secondary)
            }
            if let error = lock.errorMessage {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            Spacer()
            Button {
                Task { await appState.unlock() }
            } label: {
                Label("Unlock with \(lock.kind.name)", systemImage: lock.kind.symbol)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(lock.isUnlocking)

            Button("Sign out", role: .destructive) {
                Task { await appState.signOut() }
            }
            .padding(.bottom)
        }
        .padding(.horizontal, 24)
        // Ask straight away when the lock screen appears, and again when the app comes back from the background.
        // Not on every "active": the Face ID prompt itself makes the app inactive for a moment, and
        // re-asking then would reopen the prompt forever after the user taps "Not now".
        .task { await appState.unlock() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { returningFromBackground = true }
            if phase == .active && returningFromBackground {
                returningFromBackground = false
                Task { await appState.unlock() }
            }
        }
    }

    @State private var returningFromBackground = false
}

/// "Security" section on the dashboard: turn the app lock on or off.
struct AppLockSettingsSection: View {
    @Bindable var lock: AppLock

    var body: some View {
        let kind = lock.kind
        Section {
            if kind == .none {
                Label("Set up Face ID or a passcode in the iPhone Settings app to lock Vaultly.",
                      systemImage: "exclamationmark.shield")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Toggle(isOn: $lock.isEnabled) {
                    Label("Lock with \(kind.name)", systemImage: kind.symbol)
                }
                if lock.isEnabled {
                    Button("Lock now", systemImage: "lock") { lock.lock() }
                }
            }
        } header: {
            Text("Security")
        } footer: {
            if kind != .none {
                Text("Vaultly asks for \(kind.name) when you open it and after 5 minutes in the background.")
            }
        }
    }
}

#Preview("Locked") {
    LockView().environment(AppState.preview(locked: true))
}

#Preview("Locked – dark") {
    LockView().environment(AppState.preview(locked: true)).preferredColorScheme(.dark)
}
