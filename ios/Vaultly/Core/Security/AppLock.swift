import Foundation
import Observation

/// Decides when the app is locked and unlocks it with Face ID / Touch ID / passcode.
///
/// Rules:
/// - Opening the app with a saved session → locked (someone else may have the phone).
/// - Signing in with email + password → not locked (you just proved who you are).
/// - In the background for 5 minutes or more → locked when you come back.
/// - Locking only happens if the phone has Face ID, Touch ID or at least a passcode,
///   and the user hasn't turned the lock off.
/// - 5 failed unlocks in a row → AppState signs the user out.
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

    private(set) var isLocked = false
    private(set) var isUnlocking = false
    private(set) var errorMessage: String?
    private(set) var failedAttempts = 0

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
    private let now: () -> Date
    let timeout: TimeInterval

    init(biometrics: any BiometricService, defaults: UserDefaults = .standard,
         timeout: TimeInterval = AppLock.defaultTimeout, now: @escaping () -> Date = Date.init) {
        self.biometrics = biometrics
        self.timeout = timeout
        self.defaults = defaults
        self.now = now
        self.isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    /// Face ID, Touch ID, passcode or none — asked fresh each time, because the user can change it in Settings.
    var kind: BiometryKind { biometrics.availability() }

    /// True when the lock can actually protect the app on this phone.
    var canLock: Bool { isEnabled && kind != .none }

    // MARK: Events from AppState and the app life cycle

    /// The app opened with a saved session.
    func lockAtLaunch() { lock() }

    /// The user just typed their email + password.
    func didSignInWithPassword() {
        isLocked = false
        backgroundedAt = nil
        failedAttempts = 0
        errorMessage = nil
    }

    func reset() { didSignInWithPassword() }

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

    func unlock() async {
        guard isLocked, !isUnlocking else { return }
        isUnlocking = true
        defer { isUnlocking = false }
        do {
            try await biometrics.authenticate(reason: "Unlock Vaultly to see your accounts.")
            isLocked = false
            failedAttempts = 0
            errorMessage = nil
        } catch UnlockError.cancelled {
            errorMessage = nil                      // closing the prompt isn't a failed attempt
        } catch UnlockError.notAvailable {
            errorMessage = "Face ID and passcode are turned off on this phone. Sign out and sign in with your password."
        } catch {
            failedAttempts += 1
            let left = Self.maxFailedAttempts - failedAttempts
            errorMessage = left > 0
                ? "Couldn't confirm it's you. \(left) \(left == 1 ? "try" : "tries") left."
                : "Too many failed attempts."
        }
    }

    var mustSignOut: Bool { failedAttempts >= Self.maxFailedAttempts }
}
