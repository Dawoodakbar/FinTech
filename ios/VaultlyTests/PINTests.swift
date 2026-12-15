import Foundation
import LocalAuthentication
import Testing
@testable import Vaultly

/// Phase 4.2: how the PIN is stored.
struct PINVaultTests {
    private let store = InMemorySecretStore()
    private var vault: PINVault { PINVault(store: store, rounds: 10) }

    @Test func rightPINMatchesAndWrongOneDoesNot() {
        #expect(vault.save("482913", owner: "a@vaultly.test"))
        #expect(vault.matches("482913", owner: "a@vaultly.test"))
        #expect(!vault.matches("482914", owner: "a@vaultly.test"))
    }

    @Test func thePINItselfIsNeverStored() throws {
        _ = vault.save("482913", owner: "a@vaultly.test")
        let saved = String(decoding: try #require(store.data), as: UTF8.self)
        #expect(!saved.contains("482913"))
        #expect(!saved.contains(Data("482913".utf8).base64EncodedString()))
    }

    @Test func theSamePINIsStoredDifferentlyEachTime() {
        _ = vault.save("482913", owner: "a@vaultly.test")
        let first = store.data
        _ = vault.save("482913", owner: "a@vaultly.test")
        #expect(store.data != first)            // a new random salt
    }

    @Test(arguments: ["", "12345", "1234567", "12345a", "١٢٣٤٥٦"])
    func onlySixDigitsAreAccepted(pin: String) {
        #expect(!vault.save(pin, owner: "a@vaultly.test"))
        #expect(store.data == nil)
    }

    @Test func anotherCustomerDoesNotInheritThePIN() {
        _ = vault.save("482913", owner: "a@vaultly.test")
        #expect(!vault.hasPIN(owner: "b@vaultly.test"))
        #expect(!vault.matches("482913", owner: "b@vaultly.test"))
    }

    @Test func deletingRemovesIt() {
        _ = vault.save("482913", owner: "a@vaultly.test")
        vault.delete()
        #expect(!vault.hasPIN(owner: "a@vaultly.test"))
    }

    /// The real Keychain, under its own name so it never touches the app's PIN.
    @Test func keychainSavesReadsAndDeletes() {
        let keychain = KeychainSecretStore(account: "test.pin.\(UUID().uuidString)")
        defer { keychain.delete() }
        #expect(keychain.read() == nil)
        #expect(keychain.write(Data("hello".utf8)))
        #expect(keychain.read() == Data("hello".utf8))
        keychain.delete()
        #expect(keychain.read() == nil)
    }
}

/// Phase 4.2: the PIN and the app lock together.
@MainActor
struct PINLockTests {
    private let defaults = UserDefaults(suiteName: "PINLockTests-\(UUID().uuidString)")!
    private let store = InMemorySecretStore()

    private func makeLock(_ biometrics: FakeBiometrics = FakeBiometrics()) -> AppLock {
        let lock = AppLock(biometrics: biometrics, defaults: defaults, pins: PINVault(store: store, rounds: 10))
        lock.setOwner(MockBackend.demoEmail)
        return lock
    }

    /// A lock with a PIN set, currently locked.
    private func lockedWithPIN(_ biometrics: FakeBiometrics = FakeBiometrics()) -> AppLock {
        let lock = makeLock(biometrics)
        lock.setPIN("482913")
        lock.lock()
        return lock
    }

    private func app(_ biometrics: FakeBiometrics = FakeBiometrics()) -> AppState {
        let backend = MockBackend(latency: .zero, signedInAsDemo: true)
        let container = AppContainer(mode: .mock, auth: backend, banking: backend, biometrics: biometrics)
        return AppState(container: container, lock: makeLock(biometrics))
    }

    @Test func theRightPINUnlocks() {
        let lock = lockedWithPIN()
        lock.unlock(pin: "482913")
        #expect(!lock.isLocked)
    }

    @Test func aWrongPINStaysLockedAndCounts() {
        let lock = lockedWithPIN()
        lock.unlock(pin: "000111")
        #expect(lock.isLocked)
        #expect(lock.failedAttempts == 1)
        #expect(lock.errorMessage == "Wrong PIN. 4 tries left.")
    }

    @Test func withAPINThePhonePasscodeIsNotOffered() async {
        let biometrics = FakeBiometrics()
        await lockedWithPIN(biometrics).unlock()
        #expect(biometrics.offeredPasscode == false)
    }

    @Test func withoutAPINThePhonePasscodeIsOffered() async {
        let biometrics = FakeBiometrics()
        let lock = makeLock(biometrics)
        lock.lock()
        await lock.unlock()
        #expect(biometrics.offeredPasscode == true)
    }

    @Test func passcodeOnlyPhoneWithAPINShowsNoSystemPrompt() async {
        let biometrics = FakeBiometrics(kind: .passcode)
        let lock = lockedWithPIN(biometrics)
        await lock.unlock()
        #expect(biometrics.prompts == 0)
        #expect(lock.isLocked)
    }

    @Test func aPINCanLockAPhoneThatHasNoPasscode() {
        let lock = lockedWithPIN(FakeBiometrics(kind: .none))
        #expect(lock.isLocked)
    }

    @Test func faceAndPINFailuresShareOneCount() async {
        let lock = lockedWithPIN(FakeBiometrics(answers: [.failed]))
        await lock.unlock()
        lock.unlock(pin: "000111")
        #expect(lock.failedAttempts == 2)
    }

    @Test func restartingTheAppDoesNotGiveFreshTries() {
        let lock = lockedWithPIN()
        for _ in 1...3 { lock.unlock(pin: "000111") }
        let restarted = makeLock()
        #expect(restarted.failedAttempts == 3)
    }

    @Test func fiveWrongPINsSignOutAndRemoveThePIN() async {
        let app = app()
        app.lock.setPIN("482913")
        await app.restoreSession()
        for _ in 1...5 { await app.unlock(pin: "000111") }
        #expect(app.phase == .signedOut)
        #expect(store.data == nil)
        #expect(app.lock.failedAttempts == 0)
    }

    @Test func afterFiveFailuresEvenTheRightPINIsRefused() {
        let lock = lockedWithPIN()
        for _ in 1...5 { lock.unlock(pin: "000111") }
        lock.unlock(pin: "482913")
        #expect(lock.isLocked)
    }

    @Test func signingOutRemovesThePIN() async {
        let app = app()
        app.lock.setPIN("482913")
        await app.signOut()
        #expect(store.data == nil)
        #expect(!app.lock.hasPIN)
    }

    // MARK: Creating, changing, removing

    @Test func createAsksTwiceThenSaves() {
        let lock = makeLock()
        let setup = PINSetupModel(goal: .create, lock: lock)
        setup.enter("482913")
        #expect(setup.step == .confirm)
        #expect(!lock.hasPIN)
        setup.enter("482913")
        #expect(setup.step == .done)
        #expect(lock.hasPIN)
    }

    @Test func mismatchedPINsStartAgain() {
        let lock = makeLock()
        let setup = PINSetupModel(goal: .create, lock: lock)
        setup.enter("482913")
        setup.enter("482914")
        #expect(setup.step == .new)
        #expect(setup.errorMessage != nil)
        #expect(!lock.hasPIN)
    }

    @Test(arguments: [("000000", true), ("123456", true), ("654321", true), ("482913", false), ("112233", false)])
    func obviousPINsAreRefused(pin: String, tooEasy: Bool) {
        #expect(PINSetupModel.isTooEasy(pin) == tooEasy)
    }

    @Test func changingNeedsTheCurrentPIN() {
        let lock = makeLock()
        lock.setPIN("482913")
        let setup = PINSetupModel(goal: .change, lock: lock)
        setup.enter("000111")
        #expect(setup.step == .current)
        setup.enter("482913")
        setup.enter("739205")
        setup.enter("739205")
        #expect(setup.step == .done)
        #expect(lock.verify(pin: "739205"))
    }

    @Test func removingNeedsTheCurrentPIN() {
        let lock = makeLock()
        lock.setPIN("482913")
        let setup = PINSetupModel(goal: .remove, lock: lock)
        setup.enter("000111")
        #expect(lock.hasPIN)
        setup.enter("482913")
        #expect(!lock.hasPIN)
    }
}

/// Phase 4.1 gap: which of Apple's errors count as a failed try.
struct BiometricErrorTests {
    @Test(arguments: [LAError.Code.userCancel, .systemCancel, .appCancel, .userFallback,
                      LAError.Code(rawValue: -1000)!])
    func closingOrInterruptingThePromptIsNotAFailure(code: LAError.Code) {
        #expect(LocalBiometricService.unlockError(for: code) == .cancelled)
    }

    @Test func onlyAMismatchIsAFailure() {
        #expect(LocalBiometricService.unlockError(for: .authenticationFailed) == .failed)
        #expect(LocalBiometricService.unlockError(for: .biometryLockout) == .notAvailable)
    }
}
