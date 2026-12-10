import Foundation

/// In-memory fake backend. Implements the SAME rules as the Supabase `transfer_funds`
/// function (positive amount, different accounts, enough balance, idempotency),
/// so screens and tests behave like production without a server.
///
/// Demo login:  demo@fintech.test  /  Password123!
actor MockBackend: AuthService, BankingService {
    struct User { let id: UUID; let fullName: String; let password: String }

    static let demoEmail = "demo@fintech.test"
    static let demoPassword = "Password123!"

    private var users: [String: User]
    private var accountsByUser: [UUID: [MockAccount]]
    private var ledger: [Transaction] = []
    private var processedKeys: [String: UUID] = [:]
    private var currentUser: User?
    private let latency: Duration

    struct MockAccount { let id: UUID; let name: String; let type: AccountType; let currency: String }

    init(latency: Duration = .milliseconds(400)) {
        self.latency = latency
        let demo = User(id: UUID(), fullName: "Demo User", password: Self.demoPassword)
        users = [Self.demoEmail: demo]
        let checking = MockAccount(id: UUID(), name: "Main Account", type: .checking, currency: "PKR")
        let savings = MockAccount(id: UUID(), name: "Savings", type: .savings, currency: "PKR")
        accountsByUser = [demo.id: [checking, savings]]

        let now = Date()
        func entry(_ account: MockAccount, _ minor: Int64, _ kind: Transaction.Kind, _ text: String, daysAgo: Double) -> Transaction {
            Transaction(id: UUID(), accountID: account.id, amount: Money(minorUnits: minor, currency: account.currency),
                        kind: kind, description: text, date: now.addingTimeInterval(-daysAgo * 86_400))
        }
        ledger = [
            entry(checking, 25_000_000, .deposit, "Salary", daysAgo: 10),
            entry(checking, -450_000, .withdrawal, "Groceries", daysAgo: 6),
            entry(checking, -120_000, .fee, "Electricity bill", daysAgo: 3),
            entry(savings, 5_000_000, .deposit, "Opening deposit", daysAgo: 30),
        ]
    }

    // MARK: AuthService

    func signIn(email: String, password: String) async throws -> UserSession {
        try await Task.sleep(for: latency)
        guard let user = users[email.lowercased()], user.password == password else {
            throw BankingError.invalidCredentials
        }
        currentUser = user
        return session(for: user, email: email.lowercased())
    }

    func restoreSession() async -> UserSession? { nil }   // mock data lives in memory only

    func sendPasswordReset(email: String) async throws {
        try await Task.sleep(for: latency)
        // Like Supabase: always "succeeds" so attackers can't discover which emails exist.
    }

    func signUp(fullName: String, email: String, password: String) async throws -> SignUpResult {
        try await Task.sleep(for: latency)
        let email = email.lowercased()
        guard users[email] == nil else { throw BankingError.emailAlreadyRegistered }
        guard password.count >= 8 else { throw BankingError.weakPassword }
        let user = User(id: UUID(), fullName: fullName, password: password)
        users[email] = user
        // Same as the Supabase signup trigger: every new customer gets a checking account.
        accountsByUser[user.id] = [MockAccount(id: UUID(), name: "Main Account", type: .checking, currency: "PKR")]
        currentUser = user
        return .signedIn(session(for: user, email: email))
    }

    func signOut() async { currentUser = nil }

    // MARK: BankingService

    func accounts() async throws -> [Account] {
        try await Task.sleep(for: latency)
        let user = try requireUser()
        return (accountsByUser[user.id] ?? []).map { acct in
            let total = ledger.filter { $0.accountID == acct.id }.reduce(Int64(0)) { $0 + $1.amount.minorUnits }
            return Account(id: acct.id, name: acct.name, type: acct.type,
                           balance: Money(minorUnits: total, currency: acct.currency))
        }
    }

    func transactions(accountID: UUID) async throws -> [Transaction] {
        try await Task.sleep(for: latency)
        let user = try requireUser()
        guard accountsByUser[user.id]?.contains(where: { $0.id == accountID }) == true else {
            throw BankingError.accountNotFound   // like RLS: other people's data is invisible
        }
        return ledger.filter { $0.accountID == accountID }.sorted { $0.date > $1.date }
    }

    func transfer(from: UUID, to: UUID, amount: Money, description: String,
                  idempotencyKey: String) async throws -> UUID {
        try await Task.sleep(for: latency)
        let user = try requireUser()
        if let existing = processedKeys["\(user.id)/\(idempotencyKey)"] { return existing }
        guard amount.isPositive else { throw BankingError.invalidAmount }
        guard from != to else { throw BankingError.sameAccount }

        let mine = accountsByUser[user.id] ?? []
        guard let source = mine.first(where: { $0.id == from }) else { throw BankingError.accountNotFound }
        guard let destination = accountsByUser.values.flatMap({ $0 }).first(where: { $0.id == to }) else {
            throw BankingError.accountNotFound
        }
        let balance = ledger.filter { $0.accountID == source.id }.reduce(Int64(0)) { $0 + $1.amount.minorUnits }
        guard balance >= amount.minorUnits else { throw BankingError.insufficientFunds }

        let txID = UUID()
        let now = Date()
        let text = description.isEmpty ? "Transfer" : description
        ledger.append(Transaction(id: txID, accountID: source.id, amount: -amount, kind: .transfer,
                                  description: "\(text) → \(destination.name)", date: now))
        ledger.append(Transaction(id: txID, accountID: destination.id, amount: amount, kind: .transfer,
                                  description: "\(text) ← \(source.name)", date: now))
        processedKeys["\(user.id)/\(idempotencyKey)"] = txID
        return txID
    }

    // MARK: Helpers

    private func requireUser() throws -> User {
        guard let currentUser else { throw BankingError.notAuthenticated }
        return currentUser
    }

    private func session(for user: User, email: String) -> UserSession {
        UserSession(userID: user.id, email: email, fullName: user.fullName, accessToken: "mock-token-\(UUID())")
    }
}
