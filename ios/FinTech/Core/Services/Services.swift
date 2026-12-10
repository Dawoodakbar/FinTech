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
    /// One page of history, newest first. Pass the date of the last item you have as `before`
    /// to get the next (older) page; `nil` gets the newest page.
    func transactions(accountID: UUID, before: Date?, limit: Int) async throws -> [Transaction]
    /// `idempotencyKey` must be generated once per user action and reused on retries,
    /// so a network retry can never send money twice.
    func transfer(from: UUID, to: UUID, amount: Money, description: String,
                  idempotencyKey: String) async throws -> UUID

    // MARK: Payees (Phase 3)

    func payees() async throws -> [Payee]
    /// Checks an account number exists and returns the holder's partly hidden name,
    /// so the user can confirm they're paying the right person before saving.
    func lookupAccount(number: String) async throws -> String
    func addPayee(nickname: String, accountNumber: String) async throws -> Payee
    func deletePayee(id: UUID) async throws
    func transferLimits() async throws -> TransferLimits
    /// Send money to a saved payee. Same idempotency rule as `transfer`; limits are enforced by the backend.
    func pay(payeeID: UUID, from: UUID, amount: Money, description: String,
             idempotencyKey: String) async throws -> UUID
}

extension BankingService {
    /// Convenience: the newest 200 transactions.
    func transactions(accountID: UUID) async throws -> [Transaction] {
        try await transactions(accountID: accountID, before: nil, limit: 200)
    }
}
