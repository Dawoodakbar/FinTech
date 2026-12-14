import Foundation
import Testing
@testable import FinTech

/// These rules mirror supabase/tests/core_banking_test.sql — mock and real backend must agree.
struct MockBackendTests {
    private func signedInBackend() async throws -> (MockBackend, checking: Account, savings: Account) {
        let backend = MockBackend(latency: .zero)
        _ = try await backend.signIn(email: MockBackend.demoEmail, password: MockBackend.demoPassword)
        let accounts = try await backend.accounts()
        let checking = try #require(accounts.first { $0.type == .checking })
        let savings = try #require(accounts.first { $0.type == .savings })
        return (backend, checking, savings)
    }

    private func pkr(_ minor: Int64) -> Money { Money(minorUnits: minor, currency: "PKR") }

    @Test func wrongPasswordIsRejected() async {
        let backend = MockBackend(latency: .zero)
        await #expect(throws: BankingError.invalidCredentials) {
            try await backend.signIn(email: MockBackend.demoEmail, password: "wrong-password")
        }
    }

    @Test func dataRequiresSignIn() async {
        let backend = MockBackend(latency: .zero)
        await #expect(throws: BankingError.notAuthenticated) { try await backend.accounts() }
    }

    @Test func signUpOpensACheckingAccount() async throws {
        let backend = MockBackend(latency: .zero)
        let result = try await backend.signUp(fullName: "Test", email: "new@fintech.test", password: "Password123!")
        guard case .signedIn(let session) = result else {
            Issue.record("Mock sign-up should sign in immediately")
            return
        }
        #expect(session.fullName == "Test")
        let accounts = try await backend.accounts()
        #expect(accounts.count == 1)
        #expect(accounts.first?.balance.minorUnits == 0)
    }

    @Test func duplicateSignUpIsRejected() async {
        let backend = MockBackend(latency: .zero)
        await #expect(throws: BankingError.emailAlreadyRegistered) {
            try await backend.signUp(fullName: "X", email: MockBackend.demoEmail, password: "Password123!")
        }
    }

    @Test func transferMovesMoneyBetweenAccounts() async throws {
        let (backend, checking, savings) = try await signedInBackend()
        _ = try await backend.transfer(from: checking.id, to: savings.id, amount: pkr(10_000),
                                       description: "Save", idempotencyKey: "key-1")
        let after = try await backend.accounts()
        #expect(after.first { $0.id == checking.id }?.balance == checking.balance + (-pkr(10_000)))
        #expect(after.first { $0.id == savings.id }?.balance == savings.balance + pkr(10_000))
    }

    @Test func retryWithSameKeyDoesNotChargeTwice() async throws {
        let (backend, checking, savings) = try await signedInBackend()
        let first = try await backend.transfer(from: checking.id, to: savings.id, amount: pkr(5_000),
                                               description: "", idempotencyKey: "same-key")
        let second = try await backend.transfer(from: checking.id, to: savings.id, amount: pkr(5_000),
                                                description: "", idempotencyKey: "same-key")
        #expect(first == second)
        let after = try await backend.accounts()
        #expect(after.first { $0.id == checking.id }?.balance.minorUnits == checking.balance.minorUnits - 5_000)
    }

    @Test func cannotOverdraw() async throws {
        let (backend, checking, savings) = try await signedInBackend()
        await #expect(throws: BankingError.insufficientFunds) {
            try await backend.transfer(from: checking.id, to: savings.id,
                                       amount: pkr(checking.balance.minorUnits + 1),
                                       description: "", idempotencyKey: "too-much")
        }
    }

    @Test func rejectsZeroAndSameAccount() async throws {
        let (backend, checking, savings) = try await signedInBackend()
        await #expect(throws: BankingError.invalidAmount) {
            try await backend.transfer(from: checking.id, to: savings.id, amount: pkr(0),
                                       description: "", idempotencyKey: "zero")
        }
        await #expect(throws: BankingError.sameAccount) {
            try await backend.transfer(from: checking.id, to: checking.id, amount: pkr(100),
                                       description: "", idempotencyKey: "same")
        }
    }

    @Test func cannotReadOtherUsersAccount() async throws {
        let (backend, checking, _) = try await signedInBackend()
        await backend.signOut()
        _ = try await backend.signUp(fullName: "Eve", email: "eve@fintech.test", password: "Password123!")
        await #expect(throws: BankingError.accountNotFound) {
            try await backend.transactions(accountID: checking.id)
        }
    }
}
