import Foundation

/// In-memory fake backend. Implements the SAME rules as the Supabase `transfer_funds`
/// function (positive amount, different accounts, enough balance, idempotency),
/// so screens and tests behave like production without a server.
///
/// Demo login:  demo@fintech.test  /  Password123!
/// Other customers you can pay (add them as payees):  1002003004 (Ayesha Khan), 2003004005 (Bilal Ahmed)
actor MockBackend: AuthService, BankingService {
    struct User { let id: UUID; let fullName: String; let password: String }

    static let demoEmail = "demo@fintech.test"
    static let demoPassword = "Password123!"

    private var users: [String: User]
    private var accountsByUser: [UUID: [MockAccount]]
    private var ledger: [Transaction] = []
    private var processedKeys: [String: UUID] = [:]
    private var payeesByUser: [UUID: [StoredPayee]] = [:]
    private var nextAccountNumber = 1_000_000_100
    private var currentUser: User?
    private let latency: Duration

    struct MockAccount {
        let id: UUID; let name: String; let type: AccountType; let currency: String; let number: String
    }
    struct StoredPayee { let payee: Payee; let accountID: UUID }

    /// Same defaults as the `transfer_limits` defaults in the Supabase migration.
    static let perTransferLimitMinor: Int64 = 50_000_000    // Rs 500,000
    static let dailyLimitMinor: Int64 = 100_000_000         // Rs 1,000,000

    /// Fixed ids, so previews and sample data can point at the demo user's real mock records.
    static let demoCheckingID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let demoSavingsID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    static let ayeshaPayeeID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!

    /// `signedInAsDemo: true` starts already logged in as the demo user (used by SwiftUI previews).
    init(latency: Duration = .milliseconds(400), signedInAsDemo: Bool = false) {
        self.latency = latency
        let demo = User(id: UUID(), fullName: "Demo User", password: Self.demoPassword)
        let ayesha = User(id: UUID(), fullName: "Ayesha Khan", password: Self.demoPassword)
        let bilal = User(id: UUID(), fullName: "Bilal Ahmed", password: Self.demoPassword)
        users = [Self.demoEmail: demo, "ayesha@fintech.test": ayesha, "bilal@fintech.test": bilal]
        let checking = MockAccount(id: Self.demoCheckingID, name: "Main Account", type: .checking, currency: "PKR", number: "1000000001")
        let savings = MockAccount(id: Self.demoSavingsID, name: "Savings", type: .savings, currency: "PKR", number: "1000000002")
        let ayeshaAccount = MockAccount(id: UUID(), name: "Main Account", type: .checking, currency: "PKR", number: "1002003004")
        let bilalAccount = MockAccount(id: UUID(), name: "Main Account", type: .checking, currency: "PKR", number: "2003004005")
        accountsByUser = [demo.id: [checking, savings], ayesha.id: [ayeshaAccount], bilal.id: [bilalAccount]]

        ledger = Self.sampleHistory(checking: checking, savings: savings, now: Date())
        // One payee already saved, so the list isn't empty the first time.
        payeesByUser[demo.id] = [StoredPayee(
            payee: Payee(id: Self.ayeshaPayeeID, nickname: "Ayesha (sister)", accountNumber: ayeshaAccount.number,
                         holderName: Self.maskName(ayesha.fullName)),
            accountID: ayeshaAccount.id)]
        if signedInAsDemo { currentUser = demo }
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
        result.append(entry(savings, 150_000_000, .deposit, "Plot sale proceeds", daysAgo: 60))   // Rs 1.5m, to test limits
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

    /// Mock data lives in memory only, so normally there's nothing to restore
    /// (unless created with `signedInAsDemo: true`).
    func restoreSession() async -> UserSession? {
        currentUser.map { session(for: $0, email: Self.demoEmail) }
    }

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
        nextAccountNumber += 1
        accountsByUser[user.id] = [MockAccount(id: UUID(), name: "Main Account", type: .checking, currency: "PKR",
                                               number: String(nextAccountNumber))]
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
                           balance: Money(minorUnits: total, currency: acct.currency), number: acct.number)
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
        return try move(user: user, from: from, to: to, amount: amount, description: description,
                        idempotencyKey: idempotencyKey)
    }

    // MARK: Payees

    func payees() async throws -> [Payee] {
        try await Task.sleep(for: latency)
        try failIfOffline()
        let user = try requireUser()
        return (payeesByUser[user.id] ?? []).map(\.payee)
    }

    func lookupAccount(number: String) async throws -> String {
        try await Task.sleep(for: latency)
        try failIfOffline()
        _ = try requireUser()
        let (owner, _) = try findAccount(number: number)
        return Self.maskName(owner.fullName)
    }

    func addPayee(nickname: String, accountNumber: String) async throws -> Payee {
        try await Task.sleep(for: latency)
        let user = try requireUser()
        let (owner, account) = try findAccount(number: accountNumber)
        guard owner.id != user.id else { throw BankingError.cannotAddOwnAccount }
        let trimmed = nickname.trimmingCharacters(in: .whitespaces)
        guard (1...40).contains(trimmed.count) else { throw BankingError.server("Nickname must be 1–40 characters.") }
        var list = payeesByUser[user.id] ?? []
        guard !list.contains(where: { $0.accountID == account.id }) else { throw BankingError.payeeAlreadyAdded }
        let payee = Payee(id: UUID(), nickname: trimmed, accountNumber: account.number,
                          holderName: Self.maskName(owner.fullName))
        list.append(StoredPayee(payee: payee, accountID: account.id))
        payeesByUser[user.id] = list
        return payee
    }

    func deletePayee(id: UUID) async throws {
        try await Task.sleep(for: latency)
        let user = try requireUser()
        payeesByUser[user.id]?.removeAll { $0.payee.id == id }
    }

    func transferLimits() async throws -> TransferLimits {
        try await Task.sleep(for: latency)
        try failIfOffline()
        let user = try requireUser()
        return TransferLimits(perTransfer: Money(minorUnits: Self.perTransferLimitMinor, currency: "PKR"),
                              daily: Money(minorUnits: Self.dailyLimitMinor, currency: "PKR"),
                              usedToday: Money(minorUnits: sentToOthersToday(by: user), currency: "PKR"))
    }

    func pay(payeeID: UUID, from: UUID, amount: Money, description: String,
             idempotencyKey: String) async throws -> UUID {
        try await Task.sleep(for: latency)
        try failIfOffline()
        let user = try requireUser()
        if let existing = processedKeys["\(user.id)/\(idempotencyKey)"] { return existing }
        guard let stored = payeesByUser[user.id]?.first(where: { $0.payee.id == payeeID }) else {
            throw BankingError.payeeNotFound
        }
        return try move(user: user, from: from, to: stored.accountID, amount: amount,
                        description: description, idempotencyKey: idempotencyKey)
    }

    /// The one place money moves — mirrors `transfer_funds()` in the database, including limits.
    private func move(user: User, from: UUID, to: UUID, amount: Money, description: String,
                      idempotencyKey: String) throws -> UUID {
        if let existing = processedKeys["\(user.id)/\(idempotencyKey)"] { return existing }
        guard amount.isPositive else { throw BankingError.invalidAmount }
        guard from != to else { throw BankingError.sameAccount }

        let mine = accountsByUser[user.id] ?? []
        guard let source = mine.first(where: { $0.id == from }) else { throw BankingError.accountNotFound }
        guard let destination = accountsByUser.values.flatMap({ $0 }).first(where: { $0.id == to }) else {
            throw BankingError.accountNotFound
        }
        let toSomeoneElse = !mine.contains { $0.id == to }
        if toSomeoneElse {
            guard amount.minorUnits <= Self.perTransferLimitMinor else { throw BankingError.overPerTransferLimit }
            guard sentToOthersToday(by: user) + amount.minorUnits <= Self.dailyLimitMinor else {
                throw BankingError.overDailyLimit
            }
        }
        let balance = ledger.filter { $0.accountID == source.id }.reduce(Int64(0)) { $0 + $1.amount.minorUnits }
        guard balance >= amount.minorUnits else { throw BankingError.insufficientFunds }

        let txID = UUID()
        let now = Date()
        let text = description.isEmpty ? "Transfer" : description
        let senderName = user.fullName.isEmpty ? source.name : user.fullName
        let receiverName = toSomeoneElse ? (owner(of: destination.id)?.fullName ?? destination.name) : destination.name
        ledger.append(Transaction(id: txID, accountID: source.id, amount: -amount, kind: .transfer,
                                  description: "\(text) → \(receiverName)", date: now))
        ledger.append(Transaction(id: txID, accountID: destination.id, amount: amount, kind: .transfer,
                                  description: "\(text) ← \(toSomeoneElse ? senderName : source.name)", date: now))
        processedKeys["\(user.id)/\(idempotencyKey)"] = txID
        return txID
    }

    /// Total sent today to accounts the user does NOT own (counts against the daily limit).
    private func sentToOthersToday(by user: User) -> Int64 {
        let mine = Set((accountsByUser[user.id] ?? []).map(\.id))
        let startOfDay = Calendar.current.startOfDay(for: Date())
        return ledger
            .filter { mine.contains($0.accountID) && $0.kind == .transfer && !$0.amount.isPositive && $0.date >= startOfDay }
            .filter { sent in
                ledger.contains { $0.id == sent.id && $0.amount.isPositive && !mine.contains($0.accountID) }
            }
            .reduce(Int64(0)) { $0 - $1.amount.minorUnits }
    }

    private func findAccount(number: String) throws -> (User, MockAccount) {
        let digits = AccountNumber.normalize(number)
        guard AccountNumber.isValid(digits) else { throw BankingError.invalidAccountNumber }
        for (userID, accounts) in accountsByUser {
            if let account = accounts.first(where: { $0.number == digits }),
               let owner = users.values.first(where: { $0.id == userID }) {
                return (owner, account)
            }
        }
        throw BankingError.accountNotFound
    }

    private func owner(of accountID: UUID) -> User? {
        guard let userID = accountsByUser.first(where: { $0.value.contains { $0.id == accountID } })?.key else { return nil }
        return users.values.first { $0.id == userID }
    }

    /// "Ayesha Khan" → "A***** K***" — enough to recognise, not enough to leak. Same as `mask_name()` in SQL.
    static func maskName(_ name: String) -> String {
        let words = name.split(separator: " ")
        guard !words.isEmpty else { return "FinTech customer" }
        return words.map { $0.prefix(1) + String(repeating: "*", count: max($0.count - 1, 1)) }.joined(separator: " ")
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
