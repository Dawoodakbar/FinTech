import Foundation

struct UserSession: Equatable, Sendable {
    let userID: UUID
    let email: String
    let fullName: String
    let accessToken: String
}

enum AccountType: String, Codable, Sendable {
    case checking, savings

    var displayName: String {
        switch self {
        case .checking: "Checking"
        case .savings: "Savings"
        }
    }
}

struct Account: Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let type: AccountType
    let balance: Money
}

struct Transaction: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case transfer, deposit, withdrawal, fee, reversal }

    let id: UUID
    let accountID: UUID
    /// Positive = money in, negative = money out (from this account's point of view).
    let amount: Money
    let kind: Kind
    let description: String
    let date: Date
}

/// Errors every BankingService / AuthService implementation (mock or Supabase) must use,
/// so the UI handles them the same way regardless of backend.
enum BankingError: Error, Equatable, LocalizedError {
    case invalidCredentials
    case emailNotConfirmed
    case emailAlreadyRegistered
    case weakPassword
    case notAuthenticated
    case invalidAmount
    case sameAccount
    case insufficientFunds
    case accountNotFound
    case network
    case server(String)

    var errorDescription: String? {
        switch self {
        case .invalidCredentials: "Email or password is incorrect."
        case .emailNotConfirmed: "Please confirm your email first — check your inbox for the link."
        case .emailAlreadyRegistered: "An account with this email already exists."
        case .weakPassword: "Password must be at least 8 characters."
        case .notAuthenticated: "Please sign in again."
        case .invalidAmount: "Enter a valid amount greater than zero."
        case .sameAccount: "Choose two different accounts."
        case .insufficientFunds: "Not enough balance for this transfer."
        case .accountNotFound: "Account not found."
        case .network: "Can't reach the server. Check your connection."
        case .server(let message): message
        }
    }
}
