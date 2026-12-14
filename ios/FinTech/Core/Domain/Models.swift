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
    /// 10-digit number other customers use to pay into this account.
    var number: String = ""

    /// "•••• 0001" — safe to show on screens and receipts.
    var maskedNumber: String { AccountNumber.masked(number) }
}

enum AccountNumber {
    static let length = 10

    /// Keeps digits only, so "1000-0000 01" and "1000000001" are the same.
    static func normalize(_ text: String) -> String { text.filter(\.isNumber) }

    static func isValid(_ text: String) -> Bool { normalize(text).count == length }

    static func masked(_ number: String) -> String {
        number.count >= 4 ? "•••• " + number.suffix(4) : number
    }
}

/// Someone the user has saved so they can send them money.
struct Payee: Identifiable, Hashable, Sendable {
    let id: UUID
    /// The user's own label, e.g. "Ayesha (sister)".
    let nickname: String
    let accountNumber: String
    /// Partly hidden name of the real account holder, e.g. "A***** K***".
    let holderName: String

    var maskedNumber: String { AccountNumber.masked(accountNumber) }
}

/// How much the user may send to OTHER people. Moving money between your own accounts has no limit.
struct TransferLimits: Equatable, Sendable {
    let perTransfer: Money
    let daily: Money
    let usedToday: Money

    var remainingToday: Money {
        Money(minorUnits: max(0, daily.minorUnits - usedToday.minorUnits), currency: daily.currency)
    }

    /// The most the user can send right now in one go.
    var maxNow: Money { min(perTransfer, remainingToday) }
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
    case invalidAccountNumber
    case cannotAddOwnAccount
    case payeeAlreadyAdded
    case payeeNotFound
    case overPerTransferLimit
    case overDailyLimit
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
        case .invalidAccountNumber: "Account numbers have exactly 10 digits."
        case .cannotAddOwnAccount: "That's your own account. Use \"Between my accounts\" instead."
        case .payeeAlreadyAdded: "You've already saved this account as a payee."
        case .payeeNotFound: "This payee no longer exists."
        case .overPerTransferLimit: "This is more than you can send in one transfer."
        case .overDailyLimit: "This is more than your remaining daily limit."
        case .server(let message): message
        }
    }
}
