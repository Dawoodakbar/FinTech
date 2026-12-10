import Foundation
import Testing
@testable import FinTech

@MainActor
struct ViewModelTests {
    @Test func loginButtonDisabledUntilInputIsValid() {
        let model = LoginViewModel(auth: MockBackend(latency: .zero))
        #expect(!model.canSubmit)
        model.email = "demo@fintech.test"
        model.password = "short"
        #expect(!model.canSubmit)
        model.password = "Password123!"
        #expect(model.canSubmit)
    }

    @Test func loginShowsErrorForWrongPassword() async {
        let model = LoginViewModel(auth: MockBackend(latency: .zero))
        model.email = MockBackend.demoEmail
        model.password = "WrongPassword1"
        let session = await model.submit()
        #expect(session == nil)
        #expect(model.errorMessage == BankingError.invalidCredentials.localizedDescription)
    }

    @Test func loginSucceedsAndClearsPassword() async {
        let model = LoginViewModel(auth: MockBackend(latency: .zero))
        model.email = MockBackend.demoEmail
        model.password = MockBackend.demoPassword
        let session = await model.submit()
        #expect(session?.email == MockBackend.demoEmail)
        #expect(model.password.isEmpty)
    }

    @Test func transferViewModelValidatesAmount() async throws {
        let backend = MockBackend(latency: .zero)
        _ = try await backend.signIn(email: MockBackend.demoEmail, password: MockBackend.demoPassword)
        let accounts = try await backend.accounts()
        let model = TransferViewModel(accounts: accounts, banking: backend)

        model.amountText = "abc"
        #expect(!model.canSend)
        model.amountText = "100.50"
        #expect(model.canSend)
        model.toID = model.fromID
        #expect(!model.canSend)
    }

    @Test func transferViewModelSucceeds() async throws {
        let backend = MockBackend(latency: .zero)
        _ = try await backend.signIn(email: MockBackend.demoEmail, password: MockBackend.demoPassword)
        let model = TransferViewModel(accounts: try await backend.accounts(), banking: backend)
        model.amountText = "100"
        await model.send()
        #expect(model.didSucceed)
        #expect(model.errorMessage == nil)
    }
}
