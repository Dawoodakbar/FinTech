#if DEBUG
import Foundation

/// Sample data for SwiftUI previews (#Preview). Only compiled in Debug builds, never shipped.
///
/// - `PreviewData.banking` → the instant mock backend, already signed in as the demo user
///   (same data you see when running the app).
/// - `PreviewBankingStub(.empty / .offline / .loading)` → shows empty, error and loading screens.
enum PreviewData {
    static let session = UserSession(userID: UUID(), email: MockBackend.demoEmail,
                                     fullName: "Demo User", accessToken: "preview-token")

    /// A fresh, signed-in mock backend with instant responses.
    static var banking: any BankingService { MockBackend(latency: .zero, signedInAsDemo: true) }

    // Ids match the mock backend's demo records, so actions in previews (e.g. Send) really work.
    static let checking = Account(id: MockBackend.demoCheckingID, name: "Main Account", type: .checking,
                                  balance: Money(minorUnits: 48_765_000, currency: "PKR"), number: "1000000001")
    static let savings = Account(id: MockBackend.demoSavingsID, name: "Savings", type: .savings,
                                 balance: Money(minorUnits: 156_250_000, currency: "PKR"), number: "1000000002")
    static let accounts = [checking, savings]

    static let payee = Payee(id: MockBackend.ayeshaPayeeID, nickname: "Ayesha (sister)",
                             accountNumber: "1002003004", holderName: "A***** K***")
    static let otherPayee = Payee(id: UUID(), nickname: "Bilal", accountNumber: "2003004005",
                                  holderName: "B**** A****")

    static let moneyIn = Transaction(id: UUID(), accountID: checking.id,
                                     amount: Money(minorUnits: 25_000_000, currency: "PKR"),
                                     kind: .deposit, description: "Salary – Acme Pvt Ltd",
                                     date: Date().addingTimeInterval(-3_600))
    static let moneyOut = Transaction(id: UUID(), accountID: checking.id,
                                      amount: Money(minorUnits: -845_000, currency: "PKR"),
                                      kind: .withdrawal, description: "Groceries – Imtiaz",
                                      date: Date().addingTimeInterval(-90_000))
    static let bill = Transaction(id: UUID(), accountID: checking.id,
                                  amount: Money(minorUnits: -1_420_000, currency: "PKR"),
                                  kind: .fee, description: "Electricity bill – K-Electric",
                                  date: Date().addingTimeInterval(-200_000))

    static let receipt = TransferReceipt(id: UUID(), amount: Money(minorUnits: 500_000, currency: "PKR"),
                                         fromName: "Main Account •••• 0001", toName: "Ayesha (sister)",
                                         toDetail: "A***** K*** · •••• 3004", note: "Dinner",
                                         date: Date())
}

/// A fake backend that is always empty, always offline, or never answers —
/// for previewing empty, error and loading states.
struct PreviewBankingStub: BankingService {
    enum Mode: Sendable { case empty, offline, loading }
    let mode: Mode

    init(_ mode: Mode) { self.mode = mode }

    private func respond<T: Sendable>(_ emptyValue: T) async throws -> T {
        switch mode {
        case .empty: return emptyValue
        case .offline: throw BankingError.network
        case .loading:
            try await Task.sleep(for: .seconds(3_600))
            return emptyValue
        }
    }

    func accounts() async throws -> [Account] {
        try await respond(mode == .empty ? [PreviewData.checking.withBalance(0)] : [])
    }
    func transactions(accountID: UUID, before: Date?, limit: Int) async throws -> [Transaction] {
        try await respond([])
    }
    func transfer(from: UUID, to: UUID, amount: Money, description: String,
                  idempotencyKey: String) async throws -> UUID {
        throw BankingError.network
    }
    func payees() async throws -> [Payee] { try await respond([]) }
    func lookupAccount(number: String) async throws -> String { try await respond("A***** K***") }
    func addPayee(nickname: String, accountNumber: String) async throws -> Payee {
        try await respond(PreviewData.payee)
    }
    func deletePayee(id: UUID) async throws { _ = try await respond(()) }
    func transferLimits() async throws -> TransferLimits {
        let pkr = { (rupees: Int64) in Money(minorUnits: rupees * 100, currency: "PKR") }
        return try await respond(TransferLimits(perTransfer: pkr(500_000), daily: pkr(1_000_000), usedToday: pkr(0)))
    }
    func pay(payeeID: UUID, from: UUID, amount: Money, description: String,
             idempotencyKey: String) async throws -> UUID {
        throw BankingError.network
    }
}

private extension Account {
    func withBalance(_ minor: Int64) -> Account {
        Account(id: id, name: name, type: type, balance: Money(minorUnits: minor, currency: balance.currency), number: number)
    }
}
#endif
