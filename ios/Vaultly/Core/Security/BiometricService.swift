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
    /// Shows the Face ID / Touch ID prompt, with the phone passcode as fallback.
    /// Returns normally when it's the owner; throws `UnlockError` otherwise.
    func authenticate(reason: String) async throws
}

struct LocalBiometricService: BiometricService {
    func availability() -> BiometryKind {
        let context = LAContext()
        var error: NSError?
        // `.deviceOwnerAuthentication` = Face ID / Touch ID, OR the phone passcode.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return .none }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default: return .passcode
        }
    }

    func authenticate(reason: String) async throws {
        let context = LAContext()
        context.localizedCancelTitle = "Not now"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            throw UnlockError.notAvailable
        }
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            if !ok { throw UnlockError.failed }
        } catch let laError as LAError {
            switch laError.code {
            case .authenticationFailed:
                // The only real "wrong face / wrong passcode". Counts toward the 5-try limit.
                throw UnlockError.failed
            case .passcodeNotSet, .biometryNotEnrolled, .biometryNotAvailable:
                throw UnlockError.notAvailable
            default:
                // Cancelled by the user or the system, or a hiccup such as "UI activation timed out"
                // (seen when the prompt opens while the screen is still changing). The app stays
                // locked and the Unlock button works, but it isn't counted as a failed try.
                throw UnlockError.cancelled
            }
        }
    }
}

#if DEBUG
/// For SwiftUI previews: pretends to be Face ID and always succeeds (or always fails).
struct PreviewBiometrics: BiometricService {
    var kind: BiometryKind = .faceID
    var succeeds = true

    func availability() -> BiometryKind { kind }
    func authenticate(reason: String) async throws {
        if !succeeds { throw UnlockError.failed }
    }
}
#endif
