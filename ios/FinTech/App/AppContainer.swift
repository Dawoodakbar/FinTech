import Foundation

/// Dependency container: the single place that decides which backend the app uses.
struct AppContainer: Sendable {
    let auth: any AuthService
    let banking: any BankingService

    /// Phase 0: mock backend. Phase 1: replace with `SupabaseBackend`.
    static let live: AppContainer = {
        let backend = MockBackend()
        return AppContainer(auth: backend, banking: backend)
    }()

    /// Instant responses — for SwiftUI previews and unit tests.
    static func preview() -> AppContainer {
        let backend = MockBackend(latency: .zero)
        return AppContainer(auth: backend, banking: backend)
    }
}
