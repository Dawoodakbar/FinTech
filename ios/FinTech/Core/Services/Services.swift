import Foundation

/// The app only talks to these protocols — never to Supabase or the mock directly.
/// Swapping MockBackend for SupabaseBackend is a one-line change in AppContainer.

protocol AuthService: Sendable {
    func signIn(email: String, password: String) async throws -> UserSession
    func signUp(fullName: String, email: String, password: String) async throws -> UserSession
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
