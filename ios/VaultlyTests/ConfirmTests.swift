import Foundation
import Testing
@testable import Vaultly

/// Phase 4.3: Face ID / PIN again before paying someone or adding a payee.
@MainActor
struct ConfirmTests {
    private let defaults = UserDefaults(suiteName: "ConfirmTests-\(UUID().uuidString)")!

    private func makeLock(_ biometrics: FakeBiometrics, pin: String? = nil) -> AppLock {
        let lock = AppLock(biometrics: biometrics, defaults: defaults,
                           pins: PINVault(store: InMemorySecretStore(), rounds: 10))
        lock.setOwner(MockBackend.demoEmail)
        if let pin { lock.setPIN(pin) }
        return lock
    }

    /// Starts a confirmation and waits until the PIN pad is showing.
    private func askForPIN(_ lock: AppLock) async -> Task<Bool, Never> {
        let answer = Task { await lock.confirm(reason: "test") }
        while !lock.isAskingForPIN { await Task.yield() }
        return answer
    }

    // MARK: No yes, no money

    @Test func withoutConfirmationNothingIsPaid() async throws {
        let banking = try await TestBanking.signedIn()
        let ayesha = try #require(try await banking.payees().first)
        let model = PayPayeeViewModel(payee: ayesha, banking: banking)
        await model.load()
        let before = try #require(model.source).balance

        model.amountText = "1000"
        await model.send { _ in false }

        #expect(model.receipt == nil)
        #expect(!model.isSending)
        let after = try #require(try await banking.accounts().first { $0.id == model.fromID }).balance
        #expect(after == before)
    }

    @Test func withoutConfirmationNoPayeeIsAdded() async throws {
        let banking = try await TestBanking.signedIn()
        let count = try await banking.payees().count
        let model = AddPayeeViewModel(banking: banking)
        model.nickname = "Bilal"
        model.accountNumber = "2003004005"
        await model.verify()

        #expect(await model.save { _ in false } == nil)
        #expect(try await banking.payees().count == count)
    }

    // MARK: How you confirm

    @Test func faceIDConfirms() async {
        let biometrics = FakeBiometrics()
        #expect(await makeLock(biometrics).confirm(reason: "test"))
        #expect(biometrics.prompts == 1)
    }

    @Test func turningTheAppLockOffDoesNotSkipConfirmation() async {
        let biometrics = FakeBiometrics()
        let lock = makeLock(biometrics)
        lock.isEnabled = false
        #expect(await lock.confirm(reason: "test"))
        #expect(biometrics.prompts == 1)
    }

    @Test func closingTheFaceIDPromptWithoutAPINMeansNo() async {
        let lock = makeLock(FakeBiometrics(answers: [.cancelled]))
        #expect(await lock.confirm(reason: "test") == false)
        #expect(lock.failedAttempts == 0)
    }

    @Test func closingTheFaceIDPromptWithAPINAsksForThePIN() async {
        let lock = makeLock(FakeBiometrics(answers: [.cancelled]), pin: "482913")
        let answer = await askForPIN(lock)
        lock.confirm(pin: "482913")
        #expect(await answer.value)
        #expect(!lock.isAskingForPIN)
    }

    @Test func aWrongPINKeepsThePadOpen() async {
        let lock = makeLock(FakeBiometrics(kind: .none), pin: "482913")
        let answer = await askForPIN(lock)
        lock.confirm(pin: "000111")
        #expect(lock.isAskingForPIN)
        #expect(lock.failedAttempts == 1)
        lock.cancelConfirm()
        #expect(await answer.value == false)
    }

    @Test func aPhoneWithNothingToCheckCannotPay() async {
        let lock = makeLock(FakeBiometrics(kind: .none))
        #expect(await lock.confirm(reason: "test") == false)
        #expect(lock.errorMessage?.contains("Set up a Vaultly PIN") == true)
    }

    @Test func lockingTheAppDropsAWaitingConfirmation() async {
        let lock = makeLock(FakeBiometrics(kind: .none), pin: "482913")
        let answer = await askForPIN(lock)
        lock.lock()
        #expect(await answer.value == false)
    }

    @Test func aLockedAppConfirmsNothing() async {
        let biometrics = FakeBiometrics()
        let lock = makeLock(biometrics)
        lock.lock()
        #expect(await lock.confirm(reason: "test") == false)
        #expect(biometrics.prompts == 0)
    }

    @Test func fiveWrongPINsWhileConfirmingSignOut() async {
        let biometrics = FakeBiometrics(kind: .none)
        let backend = MockBackend(latency: .zero, signedInAsDemo: true)
        let container = AppContainer(mode: .mock, auth: backend, banking: backend, biometrics: biometrics)
        let app = AppState(container: container, lock: makeLock(biometrics, pin: "482913"))

        let answer = Task { await app.confirm("test") }
        while !app.lock.isAskingForPIN { await Task.yield() }
        for _ in 1...5 { app.lock.confirm(pin: "000111") }

        #expect(await answer.value == false)
        #expect(app.phase == .signedOut)
    }
}
