import Foundation
import Testing
@testable import Vaultly

/// Fake Face ID: answers with whatever the test lines up, and counts how often it was asked.
final class FakeBiometrics: BiometricService, @unchecked Sendable {
    var kind: BiometryKind
    /// Answers for the next prompts, in order. When empty, the prompt succeeds.
    var answers: [UnlockError?]
    private(set) var prompts = 0
    /// Whether the last prompt offered the phone passcode as a fallback.
    private(set) var offeredPasscode: Bool?

    init(kind: BiometryKind = .faceID, answers: [UnlockError?] = []) {
        self.kind = kind
        self.answers = answers
    }

    func availability() -> BiometryKind { kind }

    func authenticate(reason: String, allowPasscode: Bool) async throws {
        prompts += 1
        offeredPasscode = allowPasscode
        if !answers.isEmpty, let error = answers.removeFirst() { throw error }
    }
}

/// A clock the test can move forward, so "5 minutes in the background" takes no real time.
final class TestClock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(minutes: Double) { now += minutes * 60 }
}

/// Phase 4.1: Face ID app lock.
@MainActor
struct AppLockTests {
    private let clock = TestClock()
    /// A fresh, empty settings store per test, so tests don't affect each other or the real app.
    private let defaults = UserDefaults(suiteName: "AppLockTests-\(UUID().uuidString)")!

    private func makeLock(_ biometrics: FakeBiometrics = FakeBiometrics()) -> AppLock {
        AppLock(biometrics: biometrics, defaults: defaults, pins: PINVault(store: InMemorySecretStore(), rounds: 10),
                timeout: 5 * 60, now: { [clock] in clock.now })
    }

    /// An AppState whose mock backend already has a saved session (like reopening the app).
    private func appWithSavedSession(_ biometrics: FakeBiometrics) -> AppState {
        let backend = MockBackend(latency: .zero, signedInAsDemo: true)
        let container = AppContainer(mode: .mock, auth: backend, banking: backend, biometrics: biometrics)
        return AppState(container: container, lock: makeLock(biometrics))
    }

    // MARK: When does it lock?

    @Test func reopeningTheAppWithASavedSessionIsLocked() async {
        let app = appWithSavedSession(FakeBiometrics())
        await app.restoreSession()
        #expect(app.session != nil)
        #expect(app.isLocked)
    }

    @Test func signingInWithPasswordIsNotLocked() async throws {
        let biometrics = FakeBiometrics()
        let backend = MockBackend(latency: .zero)
        let app = AppState(container: AppContainer(mode: .mock, auth: backend, banking: backend, biometrics: biometrics),
                           lock: makeLock(biometrics))
        await app.restoreSession()
        let session = try await backend.signIn(email: MockBackend.demoEmail, password: MockBackend.demoPassword)
        app.didSignIn(session)
        #expect(!app.isLocked)
        #expect(biometrics.prompts == 0)
    }

    @Test(arguments: [(0.5, false), (4.98, false), (5.0, true), (60.0, true)])
    func locksOnlyAfter5MinutesInTheBackground(minutesAway: Double, locked: Bool) {
        let lock = makeLock()
        lock.didEnterBackground()
        clock.advance(minutes: minutesAway)
        lock.willEnterForeground()
        #expect(lock.isLocked == locked)
    }

    @Test func comingBackWithoutLeavingDoesNotLock() {
        let lock = makeLock()
        clock.advance(minutes: 30)
        lock.willEnterForeground()          // e.g. after the Face ID prompt itself closes
        #expect(!lock.isLocked)
    }

    @Test func theTimerStartsAtTheFirstBackgroundEvent() {
        let lock = makeLock()
        lock.didEnterBackground()
        clock.advance(minutes: 3)
        lock.didEnterBackground()           // a second event must not restart the timer
        clock.advance(minutes: 3)
        lock.willEnterForeground()
        #expect(lock.isLocked)
    }

    @Test func phoneWithoutPasscodeCannotLock() {
        let lock = makeLock(FakeBiometrics(kind: .none))
        lock.lockAtLaunch()
        #expect(!lock.canLock)
        #expect(!lock.isLocked)
    }

    @Test func passcodeOnlyPhoneStillLocks() {
        let lock = makeLock(FakeBiometrics(kind: .passcode))
        lock.lockAtLaunch()
        #expect(lock.isLocked)
    }

    // MARK: The on/off switch

    @Test func lockIsOnByDefault() {
        #expect(makeLock().isEnabled)
    }

    @Test func turningTheLockOffUnlocksAndIsRemembered() {
        let lock = makeLock()
        lock.lockAtLaunch()
        lock.isEnabled = false
        #expect(!lock.isLocked)
        lock.lock()
        #expect(!lock.isLocked)

        let afterRestart = makeLock()       // same settings store = app restarted
        #expect(!afterRestart.isEnabled)
        afterRestart.lockAtLaunch()
        #expect(!afterRestart.isLocked)
    }

    // MARK: Unlocking

    @Test func faceIDUnlocks() async {
        let biometrics = FakeBiometrics()
        let lock = makeLock(biometrics)
        lock.lockAtLaunch()
        await lock.unlock()
        #expect(!lock.isLocked)
        #expect(biometrics.prompts == 1)
        #expect(lock.errorMessage == nil)
    }

    @Test func unlockingWhenNotLockedDoesNotPrompt() async {
        let biometrics = FakeBiometrics()
        await makeLock(biometrics).unlock()
        #expect(biometrics.prompts == 0)
    }

    @Test func closingThePromptIsNotAFailedAttempt() async {
        let lock = makeLock(FakeBiometrics(answers: [.cancelled]))
        lock.lockAtLaunch()
        await lock.unlock()
        #expect(lock.isLocked)
        #expect(lock.failedAttempts == 0)
        #expect(lock.errorMessage == nil)
    }

    @Test func aFailedAttemptShowsHowManyAreLeft() async {
        let lock = makeLock(FakeBiometrics(answers: [.failed]))
        lock.lockAtLaunch()
        await lock.unlock()
        #expect(lock.isLocked)
        #expect(lock.failedAttempts == 1)
        #expect(lock.errorMessage == "Couldn't confirm it's you. 4 tries left.")

        await lock.unlock()                 // next answer: success
        #expect(!lock.isLocked)
        #expect(lock.failedAttempts == 0)
    }

    @Test func faceIDTurnedOffWhileLockedKeepsTheAppLocked() async {
        let lock = makeLock(FakeBiometrics(answers: [.notAvailable]))
        lock.lockAtLaunch()
        await lock.unlock()
        #expect(lock.isLocked)
        #expect(lock.errorMessage?.contains("Sign out") == true)
    }

    @Test func fiveFailuresSignTheUserOut() async {
        let app = appWithSavedSession(FakeBiometrics(answers: Array(repeating: .failed, count: 5)))
        await app.restoreSession()

        for _ in 1...4 { await app.unlock() }
        #expect(app.session != nil)
        #expect(app.isLocked)

        await app.unlock()
        #expect(app.phase == .signedOut)
        #expect(!app.lock.isLocked)
        #expect(app.lock.failedAttempts == 0)
    }

    @Test func signingOutFromTheLockScreenClearsTheLock() async {
        let app = appWithSavedSession(FakeBiometrics())
        await app.restoreSession()
        #expect(app.isLocked)
        await app.signOut()
        #expect(app.phase == .signedOut)
        #expect(!app.lock.isLocked)
    }
}

@MainActor
struct AppLockManualLockTests {
    @Test func lockNowLocksStraightAway() {
        let lock = AppLock(biometrics: FakeBiometrics(),
                           defaults: UserDefaults(suiteName: "AppLockManual-\(UUID().uuidString)")!,
                           pins: PINVault(store: InMemorySecretStore(), rounds: 10))
        lock.lock()
        #expect(lock.isLocked)
        #expect(lock.timeout == 5 * 60)
    }
}
