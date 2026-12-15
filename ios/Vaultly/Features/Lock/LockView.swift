import SwiftUI

/// Full screen shown instead of the dashboard while the app is locked.
/// The Face ID prompt opens by itself; the button is there if the user closed it.
struct LockView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let lock = appState.lock
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            Image(systemName: "lock.shield.fill")
                .font(.system(size: lock.hasPIN ? 40 : 64))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("Vaultly is locked").font(.title2.bold())
                Text(lock.hasPIN ? "Enter your Vaultly PIN." : "Unlock to see your accounts.")
                    .foregroundStyle(.secondary)
            }
            if let error = lock.errorMessage {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            if lock.hasPIN {
                PINPad { pin in Task { await appState.unlock(pin: pin) } }
            }
            Spacer(minLength: 0)
            if !lock.hasPIN || lock.kind.isBiometric {
                Button {
                    Task { await appState.unlock() }
                } label: {
                    Label("Unlock with \(lock.kind.name)", systemImage: lock.kind.symbol)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(lock.isUnlocking)
            }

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

/// "Security" section on the dashboard: the app lock switch and the Vaultly PIN.
struct AppLockSettingsSection: View {
    @Bindable var lock: AppLock
    @State private var pinSetup: PINSetupModel?

    var body: some View {
        let kind = lock.kind
        let canUnlock = kind != .none || lock.hasPIN
        let method = kind.isBiometric ? kind.name : (lock.hasPIN ? "PIN" : "Passcode")
        Section {
            if canUnlock {
                Toggle(isOn: $lock.isEnabled) {
                    Label("Lock with \(method)", systemImage: kind.isBiometric ? kind.symbol : "lock.fill")
                }
                if lock.isEnabled {
                    Button("Lock now", systemImage: "lock") { lock.lock() }
                }
            }
            if lock.hasPIN {
                Button("Change PIN", systemImage: "circle.grid.3x3") { open(.change) }
                Button("Remove PIN", systemImage: "trash", role: .destructive) { open(.remove) }
            } else {
                Button("Set up a Vaultly PIN", systemImage: "circle.grid.3x3") { open(.create) }
            }
        } header: {
            Text("Security")
        } footer: {
            if canUnlock {
                Text("Vaultly asks for \(method) when you open it and after 5 minutes in the background.")
            } else {
                Text("Set up a PIN to lock Vaultly. This phone has no Face ID or passcode.")
            }
        }
        .sheet(item: $pinSetup) { PINSetupView(model: $0) }
    }

    private func open(_ goal: PINSetupModel.Goal) {
        pinSetup = PINSetupModel(goal: goal, lock: lock)
    }
}

#Preview("Locked") {
    LockView().environment(AppState.preview(locked: true))
}

#Preview("Locked – dark") {
    LockView().environment(AppState.preview(locked: true)).preferredColorScheme(.dark)
}
