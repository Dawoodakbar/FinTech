import Foundation
import Observation

/// App-wide state: who is signed in. Views read it; only view models change it.
@MainActor
@Observable
final class AppState {
    private(set) var session: UserSession?
    let container: AppContainer

    init(container: AppContainer) {
        self.container = container
    }

    func didSignIn(_ session: UserSession) {
        KeychainStore.save(session.accessToken, for: .accessToken)
        self.session = session
    }

    func signOut() async {
        await container.auth.signOut()
        KeychainStore.delete(.accessToken)
        session = nil
    }
}
