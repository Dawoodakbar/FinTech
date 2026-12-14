import Foundation
import Observation

/// Decides when the app is locked and unlocks it with Face ID / Touch ID, a Vaultly PIN or the phone passcode.
///
/// Rules:
/// - Opening the app with a saved session → locked (someone else may have the phone).
/// - Signing in with email + password → not locked (you just proved who you are).
/// - In the background for 5 minutes or more → locked when you come back.
/// - Locking only happens if there is something to unlock with (Face ID, Touch ID, a phone passcode
///   or a Vaultly PIN) and the user hasn't turned the lock off.
/// - With a Vaultly PIN set, the PIN replaces the phone passcode as the fallback.
/// - 5 failed unlocks in a row (face, passcode or PIN) → AppState signs the user out.
///   The count survives restarting the app.
/// - Signing out removes the PIN.
@MainActor
@Observable
final class AppLock {
    /// 5 minutes. In Debug builds, the launch argument `-appLockTimeout 10` makes it 10 seconds for manual testing.
    nonisolated static var defaultTimeout: TimeInterval {
        #if DEBUG
        let override = UserDefaults.standard.double(forKey: "appLockTimeout")
        if override > 0 { return override }
        #endif
        return 5 * 60
    }
    static let maxFailedAttempts = 5
    static let enabledKey = "appLockEnabled"
    static let failedAttemptsKey = "appLockFailedAttempts"

    private(set) var isLocked = false
    private(set) var isUnlocking = false
    private(set) var errorMessage: String?
    /// Saved straight away, so closing the app doesn't give 5 fresh tries.
    private(set) var failedAttempts: Int {
        didSet { defaults.set(failedAttempts, forKey: Self.failedAttemptsKey) }
    }
    /// True when the signed-in user has set a Vaultly PIN.
    private(set) var hasPIN = false

    /// The user's choice (Dashboard → Security). On by default. Turning it off unlocks straight away.
    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled { isLocked = false }
        }
    }

    private var backgroundedAt: Date?
    private let biometrics: any BiometricService
    private let defaults: UserDefaults
    private let pins: PINVault
    /// Whose PIN it is (the signed-in email).
    private var owner: String?
    private let now: () -> Date
    let timeout: TimeInterval

    init(biometrics: any BiometricService, defaults: UserDefaults = .standard, pins: PINVault = PINVault(),
         timeout: TimeInterval = AppLock.defaultTimeout, now: @escaping () -> Date = Date.init) {
        self.biometrics = biometrics
        self.timeout = timeout
        self.defaults = defaults
        self.pins = pins
        self.now = now
        self.failedAttempts = defaults.integer(forKey: Self.failedAttemptsKey)
        self.isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    /// Face ID, Touch ID, passcode or none — asked fresh each time, because the user can change it in Settings.
    var kind: BiometryKind { biometrics.availability() }

    /// True when the lock can actually protect the app on this phone.
    var canLock: Bool { isEnabled && (kind != .none || hasPIN) }

    // MARK: Events from AppState and the app life cycle

    /// Who is signed in now.
    func setOwner(_ email: String) {
        owner = email.lowercased()
        hasPIN = pins.hasPIN(owner: email.lowercased())
    }

    /// The app opened with a saved session.
    func lockAtLaunch() { lock() }

    /// The user just typed their email + password.
    func didSignInWithPassword() {
        isLocked = false
        backgroundedAt = nil
        failedAttempts = 0
        errorMessage = nil
    }

    /// Signing out: forget the lock state and remove the PIN.
    func reset() {
        didSignInWithPassword()
        pins.delete()
        hasPIN = false
        owner = nil
    }

    func didEnterBackground() {
        if backgroundedAt == nil { backgroundedAt = now() }
    }

    func willEnterForeground() {
        defer { backgroundedAt = nil }
        guard let since = backgroundedAt else { return }
        if now().timeIntervalSince(since) >= timeout { lock() }
    }

    func lock() {
        guard canLock else { return }
        isLocked = true
        errorMessage = nil
    }

    // MARK: Unlocking

    /// Face ID / Touch ID, or the phone passcode when there's no Vaultly PIN.
    func unlock() async {
        guard isLocked, !isUnlocking, !mustSignOut else { return }
        // With a PIN and no usable Face ID, there is nothing to prompt: the PIN pad is on screen.
        if hasPIN && !kind.isBiometric { return }
        isUnlocking = true
        defer { isUnlocking = false }
        do {
            try await biometrics.authenticate(reason: "Unlock Vaultly to see your accounts.",
                                              allowPasscode: !hasPIN)
            succeed()
        } catch UnlockError.cancelled {
            errorMessage = nil                      // closing the prompt isn't a failed attempt
        } catch UnlockError.notAvailable {
            errorMessage = hasPIN
                ? "Face ID isn't available right now. Enter your PIN."
                : "Face ID and passcode are turned off on this phone. Sign out and sign in with your password."
        } catch {
            fail("Couldn't confirm it's you.")
        }
    }

    /// The PIN pad on the lock screen.
    func unlock(pin: String) {
        guard isLocked, verify(pin: pin) else { return }
        isLocked = false
    }

    // MARK: PIN

    /// Creates the PIN, or replaces it. Replacing needs the current PIN first (see `verify`).
    @discardableResult
    func setPIN(_ pin: String) -> Bool {
        guard let owner, pins.save(pin, owner: owner) else { return false }
        hasPIN = true
        errorMessage = nil
        return true
    }

    /// Checks a PIN and counts a wrong one. Also used before changing or removing the PIN.
    func verify(pin: String) -> Bool {
        guard let owner, hasPIN, !mustSignOut else { return false }
        if pins.matches(pin, owner: owner) {
            succeed()
            return true
        }
        fail("Wrong PIN.")
        return false
    }

    func removePIN() {
        pins.delete()
        hasPIN = false
    }

    var mustSignOut: Bool { failedAttempts >= Self.maxFailedAttempts }

    private func succeed() {
        isLocked = false
        failedAttempts = 0
        errorMessage = nil
    }

    private func fail(_ reason: String) {
        failedAttempts += 1
        let left = Self.maxFailedAttempts - failedAttempts
        errorMessage = left > 0
            ? "\(reason) \(left) \(left == 1 ? "try" : "tries") left."
            : "Too many failed attempts."
    }
}
