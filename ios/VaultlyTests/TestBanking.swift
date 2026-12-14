import Foundation
@testable import Vaultly

/// Test helper: a real MockBackend plus switches that make chosen calls fail,
/// so tests can check error screens and "Try again" behaviour.
actor TestBanking: BankingService {
    let base: MockBackend

    /// Fail the newest page of history (first load / pull-to-refresh).
    private var failFirstPage = false
    /// Fail older pages (scrolling down).
    private var failOlderPages = false
    /// The server takes the payment, but the answer never reaches the phone (e.g. Wi-Fi drops). Happens once.
    private var losePayResponseOnce = false

    init(base: MockBackend = MockBackend(latency: .zero)) {
        self.base = base
    }

    /// A TestBanking already signed in as the demo user.
    static func signedIn() async throws -> TestBanking {
        let banking = TestBanking()
        _ = try await banking.base.signIn(email: MockBackend.demoEmail, password: MockBackend.demoPassword)
        return banking
    }

    func setFailures(firstPage: Bool = false, olderPages: Bool = false, losePayResponseOnce: Bool = false) {
        failFirstPage = firstPage
        failOlderPages = olderPages
        self.losePayResponseOnce = losePayResponseOnce
    }

    func accounts() async throws -> [Account] { try await base.accounts() }

    func transactions(accountID: UUID, before: Date?, limit: Int) async throws -> [Transaction] {
        if before == nil && failFirstPage { throw BankingError.network }
        if before != nil && failOlderPages { throw BankingError.network }
        return try await base.transactions(accountID: accountID, before: before, limit: limit)
    }

    func transfer(from: UUID, to: UUID, amount: Money, description: String,
                  idempotencyKey: String) async throws -> UUID {
        try await base.transfer(from: from, to: to, amount: amount, description: description,
                                idempotencyKey: idempotencyKey)
    }

    func payees() async throws -> [Payee] { try await base.payees() }
    func lookupAccount(number: String) async throws -> String { try await base.lookupAccount(number: number) }
    func addPayee(nickname: String, accountNumber: String) async throws -> Payee {
        try await base.addPayee(nickname: nickname, accountNumber: accountNumber)
    }
    func deletePayee(id: UUID) async throws { try await base.deletePayee(id: id) }
    func transferLimits() async throws -> TransferLimits { try await base.transferLimits() }

    func pay(payeeID: UUID, from: UUID, amount: Money, description: String,
             idempotencyKey: String) async throws -> UUID {
        let id = try await base.pay(payeeID: payeeID, from: from, amount: amount, description: description,
                                    idempotencyKey: idempotencyKey)
        if losePayResponseOnce {
            losePayResponseOnce = false
            throw BankingError.network     // money moved, but the app thinks it failed
        }
        return id
    }
}

/// Short way to write rupee amounts in tests: `rupees(500)` = Rs 500.00.
func rupees(_ amount: Int64) -> Money { Money(minorUnits: amount * 100, currency: "PKR") }
