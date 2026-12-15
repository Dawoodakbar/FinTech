import SwiftUI

/// The steps of creating, changing or removing the PIN. No UI, so it can be tested.
@MainActor
@Observable
final class PINSetupModel: Identifiable {
    enum Goal: Equatable { case create, change, remove }
    enum Step: Equatable { case current, new, confirm, done }

    let goal: Goal
    private(set) var step: Step
    private(set) var errorMessage: String?
    private var firstEntry = ""
    private let lock: AppLock

    init(goal: Goal, lock: AppLock) {
        self.goal = goal
        self.lock = lock
        step = goal == .create ? .new : .current
    }

    var title: String {
        switch step {
        case .current: "Enter your current PIN"
        case .new: "Choose a 6-digit PIN"
        case .confirm: "Enter it again"
        case .done: ""
        }
    }

    func enter(_ pin: String) {
        errorMessage = nil
        switch step {
        case .current:
            guard lock.verify(pin: pin) else {
                errorMessage = lock.errorMessage
                return
            }
            if goal == .remove {
                lock.removePIN()
                step = .done
            } else {
                step = .new
            }
        case .new:
            guard !Self.isTooEasy(pin) else {
                errorMessage = "That PIN is too easy to guess. Choose another."
                return
            }
            firstEntry = pin
            step = .confirm
        case .confirm:
            guard pin == firstEntry else {
                errorMessage = "The PINs didn't match. Choose again."
                step = .new
                return
            }
            if lock.setPIN(pin) {
                step = .done
            } else {
                errorMessage = "Couldn't save the PIN. Try again."
                step = .new
            }
            firstEntry = ""
        case .done:
            break
        }
    }

    /// "000000", "123456", "654321" and friends.
    static func isTooEasy(_ pin: String) -> Bool {
        let numbers = pin.compactMap(\.wholeNumberValue)
        let steps = zip(numbers.dropFirst(), numbers).map { $0 - $1 }
        return Set(steps) == [0] || Set(steps) == [1] || Set(steps) == [-1]
    }
}

struct PINSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    let model: PINSetupModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text(model.title).font(.title3.bold())
                Text(model.errorMessage ?? " ")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                PINPad { pin in
                    model.enter(pin)
                    if model.step == .done { dismiss() }
                    Task { await appState.signOutIfTooManyFailures() }
                }
                .id(model.step)
                Spacer()
            }
            .padding()
            .navigationTitle("Vaultly PIN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

#Preview("Create PIN") {
    let state = AppState.preview()
    return PINSetupView(model: PINSetupModel(goal: .create, lock: state.lock)).environment(state)
}
