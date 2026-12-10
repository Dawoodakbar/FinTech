import Foundation
import Observation

/// App-wide state: who is signed in. Views read it; only view models change it.
@MainActor
@Observable
final class AppState {
    enum Phase: Equatable { case launching, signedOut, signedIn(UserSession) }

    private(set) var phase: Phase = .launching
    let container: AppContainer

    var session: UserSession? {
        if case .signedIn(let session) = phase { return session }
        return nil
    }

    init(container: AppContainer) {
        self.container = container
    }

    /// At launch: reuse the saved session (the SDK keeps it in the Keychain) so the
    /// user doesn't have to log in every time.
    func restoreSession() async {
        guard phase == .launching else { return }
        if let session = await container.auth.restoreSession() {
            phase = .signedIn(session)
        } else {
            phase = .signedOut
        }
    }

    func didSignIn(_ session: UserSession) {
        phase = .signedIn(session)
    }

    func signOut() async {
        await container.auth.signOut()
        phase = .signedOut
    }
}

#if DEBUG
extension AppState {
    /// For SwiftUI previews: an app state that is already signed in (or signed out), with instant mock data.
    static func preview(signedIn: Bool = true) -> AppState {
        let state = AppState(container: .preview(signedIn: signedIn))
        state.phase = signedIn ? .signedIn(PreviewData.session) : .signedOut
        return state
    }
}
#endif
