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

        ledger = Self.sampleHistory(checking: checking, savings: savings, now: Date())
    }

    /// ~3 months of realistic history so search, filters and paging have something to show.
    private static func sampleHistory(checking: MockAccount, savings: MockAccount, now: Date) -> [Transaction] {
        func entry(_ account: MockAccount, _ minor: Int64, _ kind: Transaction.Kind, _ text: String,
                   daysAgo: Double, hour: Double = 12) -> Transaction {
            let date = Calendar.current.startOfDay(for: now).addingTimeInterval(-daysAgo * 86_400 + hour * 3_600)
            return Transaction(id: UUID(), accountID: account.id,
                               amount: Money(minorUnits: minor, currency: account.currency),
                               kind: kind, description: text, date: min(date, now))
        }
        // (description, amount in rupees, kind, hour of day) — spending repeats every 9 days.
        let spending: [(String, Int64, Transaction.Kind, Double)] = [
            ("Groceries – Imtiaz", 8_450, .withdrawal, 18), ("Fuel – PSO", 6_000, .withdrawal, 9),
            ("Foodpanda order", 2_340, .withdrawal, 21), ("Mobile top-up", 1_000, .withdrawal, 11),
            ("ATM withdrawal", 10_000, .withdrawal, 16), ("Electricity bill – K-Electric", 14_200, .fee, 10),
            ("Internet bill – PTCL", 4_999, .fee, 10), ("Daraz purchase", 5_670, .withdrawal, 20),
            ("Coffee – Gloria Jean's", 950, .withdrawal, 8),
        ]
        var result: [Transaction] = []
        for month in 0..<3 {                                   // salary on the 1st of each of the last 3 months
            result.append(entry(checking, 25_000_000, .deposit, "Salary – Acme Pvt Ltd", daysAgo: Double(month * 30 + 2), hour: 9))
        }
        for day in stride(from: 0, to: 88, by: 2) {            // a spend every 2 days
            let item = spending[(day / 2) % spending.count]
            result.append(entry(checking, -item.1 * 100, item.2, item.0, daysAgo: Double(day), hour: item.3))
        }
        result.append(entry(checking, -50_000, .fee, "Monthly account fee", daysAgo: 15, hour: 0.5))
        result.append(entry(savings, 5_000_000, .deposit, "Opening deposit", daysAgo: 85))
        result.append(entry(savings, 1_250_000, .deposit, "Profit payout", daysAgo: 30))
        return result.sorted { $0.date > $1.date }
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
        try failIfOffline()
        let user = try requireUser()
        return (accountsByUser[user.id] ?? []).map { acct in
            let total = ledger.filter { $0.accountID == acct.id }.reduce(Int64(0)) { $0 + $1.amount.minorUnits }
            return Account(id: acct.id, name: acct.name, type: acct.type,
                           balance: Money(minorUnits: total, currency: acct.currency))
        }
    }

    func transactions(accountID: UUID, before: Date?, limit: Int) async throws -> [Transaction] {
        try await Task.sleep(for: latency)
        try failIfOffline()
        let user = try requireUser()
        guard accountsByUser[user.id]?.contains(where: { $0.id == accountID }) == true else {
            throw BankingError.accountNotFound   // like RLS: other people's data is invisible
        }
        return Array(ledger
            .filter { $0.accountID == accountID && (before == nil || $0.date < before!) }
            .sorted { $0.date > $1.date }
            .prefix(limit))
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

    /// Manual testing aid: launch with `-mockOffline` to see the app's error screens.
    private func failIfOffline() throws {
        if ProcessInfo.processInfo.arguments.contains("-mockOffline") { throw BankingError.network }
    }

    private func requireUser() throws -> User {
        guard let currentUser else { throw BankingError.notAuthenticated }
        return currentUser
    }

    private func session(for user: User, email: String) -> UserSession {
        UserSession(userID: user.id, email: email, fullName: user.fullName, accessToken: "mock-token-\(UUID())")
    }
}
