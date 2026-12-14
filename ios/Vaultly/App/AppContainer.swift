import Foundation

/// Dependency container: the single place that decides which backend the app uses.
struct AppContainer: Sendable {
    enum Mode: String, Sendable { case mock, supabase }

    let mode: Mode
    let auth: any AuthService
    let banking: any BankingService
    /// Face ID / Touch ID. Tests and previews pass a fake.
    var biometrics: any BiometricService = LocalBiometricService()

    /// Supabase when SupabaseConfig is filled in, otherwise the mock.
    /// Force the mock with the launch argument `-useMockBackend`
    /// (Xcode: Product → Scheme → Edit Scheme → Run → Arguments).
    static let live: AppContainer = {
        let forceMock = ProcessInfo.processInfo.arguments.contains("-useMockBackend")
        if SupabaseConfig.isConfigured, !forceMock, let url = URL(string: SupabaseConfig.url) {
            let backend = SupabaseBackend(url: url, anonKey: SupabaseConfig.anonKey)
            return AppContainer(mode: .supabase, auth: backend, banking: backend)
        }
        let backend = MockBackend()
        return AppContainer(mode: .mock, auth: backend, banking: backend)
    }()

    /// Instant responses — for SwiftUI previews and unit tests.
    static func preview(signedIn: Bool = false) -> AppContainer {
        let backend = MockBackend(latency: .zero, signedInAsDemo: signedIn)
        return AppContainer(mode: .mock, auth: backend, banking: backend, biometrics: PreviewBiometrics())
    }
}
