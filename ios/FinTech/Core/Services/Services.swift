import Foundation

/// The app only talks to these protocols — never to Supabase or the mock directly.
/// AppContainer decides which implementation is used (MockBackend or SupabaseBackend).

enum SignUpResult: Equatable, Sendable {
    /// Email confirmation is off: the user is signed in straight away.
    case signedIn(UserSession)
    /// Email confirmation is on: the user must click the link in their inbox, then sign in.
    case confirmationRequired(email: String)
}

protocol AuthService: Sendable {
    /// Called at launch: returns the saved session (refreshing its token if needed), or nil.
    func restoreSession() async -> UserSession?
    func signIn(email: String, password: String) async throws -> UserSession
    func signUp(fullName: String, email: String, password: String) async throws -> SignUpResult
    func sendPasswordReset(email: String) async throws
    func signOut() async
}

protocol BankingService: Sendable {
    func accounts() async throws -> [Account]
    func transactions(accountID: UUID) async throws -> [Transaction]
    /// `idempotencyKey` must be generated once per user action and reused on retries,
    /// so a network retry can never send money twice.
    func transfer(from: UUID, to: UUID, amount: Money, description: String,
                  idempotencyKey: String) async throws -> UUID
}
