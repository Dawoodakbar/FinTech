import Foundation
import Observation

/// App-wide state: who is signed in, and whether the app is locked. Views read it; only view models change it.
@MainActor
@Observable
final class AppState {
    enum Phase: Equatable { case launching, signedOut, signedIn(UserSession) }

    private(set) var phase: Phase = .launching
    let container: AppContainer
    /// Face ID app lock (Phase 4.1).
    let lock: AppLock

    var session: UserSession? {
        if case .signedIn(let session) = phase { return session }
        return nil
    }

    /// True when the user is signed in but must unlock with Face ID first.
    var isLocked: Bool { session != nil && lock.isLocked }

    init(container: AppContainer, lock: AppLock? = nil) {
        self.container = container
        self.lock = lock ?? AppLock(biometrics: container.biometrics)
    }

    /// At launch: reuse the saved session (the SDK keeps it in the Keychain) so the
    /// user doesn't have to log in every time.
    func restoreSession() async {
        guard phase == .launching else { return }
        if let session = await container.auth.restoreSession() {
            phase = .signedIn(session)
            lock.setOwner(session.email)
            lock.lockAtLaunch()               // reopening the app: prove it's you
            await signOutIfTooManyFailures()
        } else {
            phase = .signedOut
        }
    }

    func didSignIn(_ session: UserSession) {
        lock.didSignInWithPassword()
        lock.setOwner(session.email)
        phase = .signedIn(session)
    }

    func signOut() async {
        await container.auth.signOut()
        lock.reset()
        phase = .signedOut
    }

    /// Face ID prompt from the lock screen. Too many failures → signed out.
    func unlock() async {
        await lock.unlock()
        await signOutIfTooManyFailures()
    }

    /// PIN pad on the lock screen.
    func unlock(pin: String) async {
        lock.unlock(pin: pin)
        await signOutIfTooManyFailures()
    }

    /// Face ID / PIN again before money leaves or a payee is added. Too many failures → signed out.
    func confirm(_ reason: String) async -> Bool {
        let confirmed = await lock.confirm(reason: reason)
        await signOutIfTooManyFailures()
        return confirmed
    }

    func signOutIfTooManyFailures() async {
        if lock.mustSignOut { await signOut() }
    }
}

#if DEBUG
extension AppState {
    /// For SwiftUI previews: an app state that is already signed in (or signed out), with instant mock data.
    static func preview(signedIn: Bool = true, locked: Bool = false) -> AppState {
        let container = AppContainer.preview(signedIn: signedIn)
        let lock = AppLock(biometrics: container.biometrics, defaults: UserDefaults(suiteName: "preview") ?? .standard,
                           pins: PINVault(store: InMemorySecretStore(), rounds: 10))
        if signedIn { lock.setOwner(PreviewData.session.email) }
        let state = AppState(container: container, lock: lock)
        state.phase = signedIn ? .signedIn(PreviewData.session) : .signedOut
        if locked { lock.lock() }
        return state
    }
}
#endif
