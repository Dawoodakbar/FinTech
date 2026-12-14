import Foundation
import Testing
@testable import FinTech

/// Phase 3 rules for payees and limits. These mirror supabase/tests/payees_test.sql —
/// the mock and the real database must agree, so a rule tested here should also be tested there.
struct PayeeBackendTests {
    static let ayeshaNumber = "1002003004"
    static let bilalNumber = "2003004005"

    private struct Demo {
        let backend: MockBackend
        let checking: Account
        let savings: Account
        let ayesha: Payee
    }

    private func signedIn() async throws -> Demo {
        let backend = MockBackend(latency: .zero)
        _ = try await backend.signIn(email: MockBackend.demoEmail, password: MockBackend.demoPassword)
        let accounts = try await backend.accounts()
        let ayesha = try #require(try await backend.payees().first)
        return Demo(backend: backend,
                    checking: try #require(accounts.first { $0.type == .checking }),
                    savings: try #require(accounts.first { $0.type == .savings }),
                    ayesha: ayesha)
    }

    private func balance(_ backend: MockBackend, _ id: UUID) async throws -> Money {
        try #require(try await backend.accounts().first { $0.id == id }).balance
    }

    // MARK: Account numbers and names

    @Test(arguments: [("Ayesha Khan", "A***** K***"), ("Bilal", "B****"), ("", "FinTech customer"), ("A B", "A* B*")])
    func namesAreMasked(name: String, masked: String) {
        #expect(MockBackend.maskName(name) == masked)
    }

    @Test func accountNumbersAreNormalisedAndMasked() {
        #expect(AccountNumber.normalize("1000-0000 01") == "1000000001")
        #expect(AccountNumber.isValid("1000-0000 01"))
        #expect(!AccountNumber.isValid("12345"))
        #expect(!AccountNumber.isValid("12345678901"))
        #expect(AccountNumber.masked("1002003004") == "•••• 3004")
    }

    @Test func everyAccountHasATenDigitNumber() async throws {
        let demo = try await signedIn()
        #expect(AccountNumber.isValid(demo.checking.number))
        #expect(AccountNumber.isValid(demo.savings.number))
        #expect(demo.checking.number != demo.savings.number)
    }

    // MARK: Looking up and saving payees

    @Test func lookupShowsOnlyTheMaskedName() async throws {
        let demo = try await signedIn()
        #expect(try await demo.backend.lookupAccount(number: Self.bilalNumber) == "B**** A****")
    }

    @Test func lookupRejectsBadOrUnknownNumbers() async throws {
        let demo = try await signedIn()
        await #expect(throws: BankingError.invalidAccountNumber) {
            _ = try await demo.backend.lookupAccount(number: "123")
        }
        await #expect(throws: BankingError.accountNotFound) {
            _ = try await demo.backend.lookupAccount(number: "9999999999")
        }
    }

    @Test func lookupNeedsSignIn() async {
        let backend = MockBackend(latency: .zero)
        await #expect(throws: BankingError.notAuthenticated) {
            _ = try await backend.lookupAccount(number: Self.bilalNumber)
        }
    }

    @Test func addAndDeleteAPayee() async throws {
        let demo = try await signedIn()
        let bilal = try await demo.backend.addPayee(nickname: "  Bilal (work) ", accountNumber: "2003-0040 05")
        #expect(bilal.nickname == "Bilal (work)")
        #expect(bilal.accountNumber == Self.bilalNumber)
        #expect(bilal.holderName == "B**** A****")
        #expect(try await demo.backend.payees().count == 2)

        try await demo.backend.deletePayee(id: bilal.id)
        #expect(try await demo.backend.payees().map(\.id) == [demo.ayesha.id])
    }

    @Test func cannotAddYourOwnAccountOrTheSamePayeeTwice() async throws {
        let demo = try await signedIn()
        await #expect(throws: BankingError.cannotAddOwnAccount) {
            _ = try await demo.backend.addPayee(nickname: "Me", accountNumber: demo.savings.number)
        }
        await #expect(throws: BankingError.payeeAlreadyAdded) {
            _ = try await demo.backend.addPayee(nickname: "Ayesha again", accountNumber: Self.ayeshaNumber)
        }
    }

    @Test(arguments: ["", "   ", String(repeating: "x", count: 41)])
    func nicknameMustBe1To40Characters(nickname: String) async throws {
        let demo = try await signedIn()
        await #expect(throws: BankingError.self) {
            _ = try await demo.backend.addPayee(nickname: nickname, accountNumber: Self.bilalNumber)
        }
    }

    @Test func payeesArePrivateToEachCustomer() async throws {
        let demo = try await signedIn()
        await demo.backend.signOut()
        _ = try await demo.backend.signIn(email: "bilal@fintech.test", password: MockBackend.demoPassword)
        #expect(try await demo.backend.payees().isEmpty)
        await #expect(throws: BankingError.payeeNotFound) {
            let bilalAccount = try #require(try await demo.backend.accounts().first)
            _ = try await demo.backend.pay(payeeID: demo.ayesha.id, from: bilalAccount.id, amount: rupees(1),
                                           description: "", idempotencyKey: UUID().uuidString)
        }
    }

    // MARK: Paying

    @Test func payingMovesMoneyToTheOtherCustomer() async throws {
        let demo = try await signedIn()
        let before = try await balance(demo.backend, demo.checking.id)

        _ = try await demo.backend.pay(payeeID: demo.ayesha.id, from: demo.checking.id, amount: rupees(2_500),
                                       description: "Lunch", idempotencyKey: UUID().uuidString)

        #expect(try await balance(demo.backend, demo.checking.id) == before + -rupees(2_500))
        let limits = try await demo.backend.transferLimits()
        #expect(limits.usedToday == rupees(2_500))

        // Ayesha sees the money arrive.
        await demo.backend.signOut()
        _ = try await demo.backend.signIn(email: "ayesha@fintech.test", password: MockBackend.demoPassword)
        let ayeshaAccount = try #require(try await demo.backend.accounts().first)
        let latest = try #require(try await demo.backend.transactions(accountID: ayeshaAccount.id).first)
        #expect(latest.amount == rupees(2_500))
        #expect(latest.description.contains("Demo User"))
    }

    @Test func sameKeyNeverPaysTwice() async throws {
        let demo = try await signedIn()
        let before = try await balance(demo.backend, demo.checking.id)
        let key = UUID().uuidString

        let first = try await demo.backend.pay(payeeID: demo.ayesha.id, from: demo.checking.id,
                                               amount: rupees(1_000), description: "", idempotencyKey: key)
        let retry = try await demo.backend.pay(payeeID: demo.ayesha.id, from: demo.checking.id,
                                               amount: rupees(1_000), description: "", idempotencyKey: key)

        #expect(first == retry)
        #expect(try await balance(demo.backend, demo.checking.id) == before + -rupees(1_000))
    }

    @Test func cannotPayMoreThanTheBalance() async throws {
        let demo = try await signedIn()
        let tooMuch = demo.checking.balance + rupees(1)
        await #expect(throws: BankingError.insufficientFunds) {
            _ = try await demo.backend.pay(payeeID: demo.ayesha.id, from: demo.checking.id, amount: tooMuch,
                                           description: "", idempotencyKey: UUID().uuidString)
        }
    }

    @Test func cannotPayFromSomeoneElsesAccountOrPayZero() async throws {
        let demo = try await signedIn()
        await #expect(throws: BankingError.accountNotFound) {
            _ = try await demo.backend.pay(payeeID: demo.ayesha.id, from: UUID(), amount: rupees(1),
                                           description: "", idempotencyKey: UUID().uuidString)
        }
        await #expect(throws: BankingError.invalidAmount) {
            _ = try await demo.backend.pay(payeeID: demo.ayesha.id, from: demo.checking.id, amount: rupees(0),
                                           description: "", idempotencyKey: UUID().uuidString)
        }
    }

    // MARK: Limits (Rs 500,000 per transfer, Rs 1,000,000 per day — to other people only)

    @Test func startsWithTheDefaultLimits() async throws {
        let limits = try await signedIn().backend.transferLimits()
        #expect(limits.perTransfer == rupees(500_000))
        #expect(limits.daily == rupees(1_000_000))
        #expect(limits.usedToday == rupees(0))
        #expect(limits.maxNow == rupees(500_000))
    }

    @Test func perTransferLimitIsExactlyRs500000() async throws {
        let demo = try await signedIn()      // Savings has Rs 1.56m, enough to test limits
        await #expect(throws: BankingError.overPerTransferLimit) {
            _ = try await demo.backend.pay(payeeID: demo.ayesha.id, from: demo.savings.id,
                                           amount: rupees(500_000) + Money(minorUnits: 1, currency: "PKR"),
                                           description: "", idempotencyKey: UUID().uuidString)
        }
        _ = try await demo.backend.pay(payeeID: demo.ayesha.id, from: demo.savings.id, amount: rupees(500_000),
                                       description: "", idempotencyKey: UUID().uuidString)
    }

    @Test func dailyLimitCountsEverythingSentToOthersToday() async throws {
        let demo = try await signedIn()
        let bilal = try await demo.backend.addPayee(nickname: "Bilal", accountNumber: Self.bilalNumber)

        _ = try await demo.backend.pay(payeeID: demo.ayesha.id, from: demo.savings.id, amount: rupees(500_000),
                                       description: "", idempotencyKey: UUID().uuidString)
        _ = try await demo.backend.pay(payeeID: bilal.id, from: demo.savings.id, amount: rupees(499_999),
                                       description: "", idempotencyKey: UUID().uuidString)
        #expect(try await demo.backend.transferLimits().remainingToday == rupees(1))

        await #expect(throws: BankingError.overDailyLimit) {
            _ = try await demo.backend.pay(payeeID: demo.ayesha.id, from: demo.savings.id, amount: rupees(2),
                                           description: "", idempotencyKey: UUID().uuidString)
        }
        _ = try await demo.backend.pay(payeeID: demo.ayesha.id, from: demo.savings.id, amount: rupees(1),
                                       description: "", idempotencyKey: UUID().uuidString)
        #expect(try await demo.backend.transferLimits().maxNow == rupees(0))
    }

    @Test func movingMoneyBetweenYourOwnAccountsHasNoLimit() async throws {
        let demo = try await signedIn()
        _ = try await demo.backend.transfer(from: demo.savings.id, to: demo.checking.id, amount: rupees(1_200_000),
                                            description: "", idempotencyKey: UUID().uuidString)
        #expect(try await demo.backend.transferLimits().usedToday == rupees(0))
    }
}
