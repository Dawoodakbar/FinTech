import Foundation
import LocalAuthentication

/// How the phone can confirm it's really the owner.
enum BiometryKind: Equatable, Sendable {
    case faceID, touchID, opticID
    /// No Face ID / Touch ID set up, but the phone has a passcode.
    case passcode
    /// Nothing is set up (no passcode at all), so the app can't be locked.
    case none

    var name: String {
        switch self {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        case .passcode: "Passcode"
        case .none: "Passcode"
        }
    }

    var isBiometric: Bool {
        switch self {
        case .faceID, .touchID, .opticID: true
        case .passcode, .none: false
        }
    }

    var symbol: String {
        switch self {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        case .passcode, .none: "lock.fill"
        }
    }
}

enum UnlockError: Error, Equatable {
    /// The user closed the Face ID prompt (or the system did, e.g. a phone call). Not a failed attempt.
    case cancelled
    /// Face ID / passcode didn't match.
    case failed
    /// Face ID and passcode are no longer set up on this phone.
    case notAvailable
}

/// The app only knows this protocol. `LocalBiometricService` talks to Apple's LocalAuthentication;
/// tests and previews use fakes, so they never show a real Face ID prompt.
protocol BiometricService: Sendable {
    /// What this phone offers right now.
    func availability() -> BiometryKind
    /// Shows the Face ID / Touch ID prompt. With `allowPasscode`, the phone passcode is the fallback;
    /// without it (the user has a Vaultly PIN) only the face or finger counts.
    /// Returns normally when it's the owner; throws `UnlockError` otherwise.
    func authenticate(reason: String, allowPasscode: Bool) async throws
}

struct LocalBiometricService: BiometricService {
    func availability() -> BiometryKind {
        let context = LAContext()
        var error: NSError?
        // Only report Face ID / Touch ID when a face or finger is really enrolled.
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            switch context.biometryType {
            case .faceID: return .faceID
            case .touchID: return .touchID
            case .opticID: return .opticID
            default: break
            }
        }
        // `.deviceOwnerAuthentication` = biometrics OR the phone passcode.
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) ? .passcode : .none
    }

    func authenticate(reason: String, allowPasscode: Bool) async throws {
        let policy: LAPolicy = allowPasscode ? .deviceOwnerAuthentication : .deviceOwnerAuthenticationWithBiometrics
        let context = LAContext()
        context.localizedCancelTitle = "Not now"
        if !allowPasscode { context.localizedFallbackTitle = "Use Vaultly PIN" }
        var error: NSError?
        guard context.canEvaluatePolicy(policy, error: &error) else {
            throw UnlockError.notAvailable
        }
        do {
            let ok = try await context.evaluatePolicy(policy, localizedReason: reason)
            if !ok { throw UnlockError.failed }
        } catch let laError as LAError {
            throw Self.unlockError(for: laError.code)
        }
    }

    /// Which of Apple's error codes count as what.
    static func unlockError(for code: LAError.Code) -> UnlockError {
        switch code {
        case .authenticationFailed:
            // The only real "wrong face / wrong passcode". Counts toward the 5-try limit.
            .failed
        case .passcodeNotSet, .biometryNotEnrolled, .biometryNotAvailable, .biometryLockout:
            .notAvailable
        default:
            // Cancelled by the user or the system, or a hiccup such as "UI activation timed out"
            // (seen when the prompt opens while the screen is still changing). The app stays
            // locked, but it isn't counted as a failed try.
            .cancelled
        }
    }
}

#if DEBUG
/// For SwiftUI previews: pretends to be Face ID and always succeeds (or always fails).
struct PreviewBiometrics: BiometricService {
    var kind: BiometryKind = .faceID
    var succeeds = true

    func availability() -> BiometryKind { kind }
    func authenticate(reason: String, allowPasscode: Bool) async throws {
        if !succeeds { throw UnlockError.failed }
    }
}
#endif
