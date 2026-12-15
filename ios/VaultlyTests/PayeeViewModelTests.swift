import Foundation
import Testing
@testable import Vaultly

/// Phase 3 screens: Payees list, Add payee, Pay payee.
@MainActor
struct PayeeViewModelTests {
    /// The user passes Face ID.
    private let yes: ConfirmAction = { _ in true }

    // MARK: Payees list

    @Test func listLoadsAndDeleteRemovesTheRow() async throws {
        let banking = try await TestBanking.signedIn()
        let model = PayeesViewModel(banking: banking)
        await model.load()
        #expect(model.hasLoaded)
        let ayesha = try #require(model.payees.first)

        await model.delete(ayesha)
        #expect(model.payees.isEmpty)
        #expect(try await banking.payees().isEmpty)
        #expect(model.errorMessage == nil)
    }

    // MARK: Add payee

    @Test func addPayeeNeedsVerifyBeforeSave() async throws {
        let model = AddPayeeViewModel(banking: try await TestBanking.signedIn())
        model.nickname = "Bilal"
        model.accountNumber = "12345"
        #expect(!model.canVerify)
        #expect(!model.canSave)

        model.accountNumber = "2003 0040 05"
        model.accountNumberChanged()
        #expect(model.canVerify)
        #expect(!model.canSave)                    // not verified yet

        await model.verify()
        #expect(model.verifiedName == "B**** A****")
        #expect(model.canSave)

        let saved = await model.save(confirm: yes)
        #expect(saved?.accountNumber == "2003004005")
        #expect(saved?.nickname == "Bilal")
    }

    @Test func changingTheNumberAfterVerifyMeansVerifyAgain() async throws {
        let model = AddPayeeViewModel(banking: try await TestBanking.signedIn())
        model.nickname = "Bilal"
        model.accountNumber = "2003004005"
        await model.verify()
        #expect(model.canSave)

        model.accountNumber = "1002003004"
        model.accountNumberChanged()
        #expect(model.verifiedName == nil)
        #expect(!model.canSave)
        #expect(await model.save(confirm: yes) == nil)
    }

    @Test func unknownNumberShowsAFriendlyMessage() async throws {
        let model = AddPayeeViewModel(banking: try await TestBanking.signedIn())
        model.accountNumber = "9999999999"
        await model.verify()
        #expect(model.verifiedName == nil)
        #expect(model.errorMessage?.contains("No Vaultly account") == true)
    }

    @Test func savingAnExistingPayeeShowsTheError() async throws {
        let model = AddPayeeViewModel(banking: try await TestBanking.signedIn())
        model.nickname = "Ayesha again"
        model.accountNumber = "1002003004"
        await model.verify()
        #expect(await model.save(confirm: yes) == nil)
        #expect(model.errorMessage == BankingError.payeeAlreadyAdded.localizedDescription)
    }

    // MARK: Pay payee

    private func payModel(_ banking: TestBanking) async throws -> PayPayeeViewModel {
        let ayesha = try #require(try await banking.payees().first)
        let model = PayPayeeViewModel(payee: ayesha, banking: banking)
        await model.load()
        return model
    }

    @Test func loadPicksCheckingAndTheLimits() async throws {
        let model = try await payModel(try await TestBanking.signedIn())
        #expect(model.loadError == nil)
        #expect(model.source?.type == .checking)
        #expect(model.limits?.perTransfer == rupees(500_000))
    }

    @Test func amountIsCheckedAgainstLimitsAndBalanceAsYouType() async throws {
        let model = try await payModel(try await TestBanking.signedIn())

        model.amountText = ""
        #expect(model.validationMessage == nil)
        #expect(!model.canSend)

        model.amountText = "abc"
        #expect(model.validationMessage == BankingError.invalidAmount.localizedDescription)

        model.amountText = "500000.01"
        #expect(model.validationMessage?.contains("Max per transfer") == true)

        let checking = try #require(model.source)
        model.amountText = "\(checking.balance.minorUnits / 100 + 1)"       // more than the balance, under the limit
        #expect(model.validationMessage?.contains("Not enough balance") == true)
        #expect(!model.canSend)

        model.amountText = "1500.50"
        #expect(model.validationMessage == nil)
        #expect(model.canSend)
    }

    @Test func sendingShowsAReceipt() async throws {
        let banking = try await TestBanking.signedIn()
        let model = try await payModel(banking)
        model.amountText = "1500.50"
        model.note = "Books"
        await model.send(confirm: yes)

        let receipt = try #require(model.receipt)
        #expect(model.errorMessage == nil)
        #expect(receipt.amount == Money(minorUnits: 150_050, currency: "PKR"))
        #expect(receipt.toName == "Ayesha (sister)")
        #expect(receipt.toDetail == "A***** K*** · •••• 3004")
        #expect(receipt.note == "Books")
    }

    /// The most important money test on this screen: the payment reaches the server but the reply is lost.
    /// The user presses Send again — they must NOT be charged twice.
    @Test func tryAgainAfterALostReplyDoesNotPayTwice() async throws {
        let banking = try await TestBanking.signedIn()
        let model = try await payModel(banking)
        let before = try #require(model.source).balance

        model.amountText = "1000"
        await banking.setFailures(losePayResponseOnce: true)
        await model.send(confirm: yes)
        #expect(model.receipt == nil)
        #expect(model.errorMessage == BankingError.network.localizedDescription)

        await model.send(confirm: yes)                       // "Try again"
        #expect(model.receipt != nil)

        let after = try #require(try await banking.accounts().first { $0.id == model.fromID }).balance
        #expect(after == before + -rupees(1_000))
    }

    @Test func aSecondPaymentIsANewPayment() async throws {
        let banking = try await TestBanking.signedIn()
        let model = try await payModel(banking)
        let before = try #require(model.source).balance

        model.amountText = "100"
        await model.send(confirm: yes)
        let first = try #require(model.receipt)
        model.receipt = nil
        await model.send(confirm: yes)
        let second = try #require(model.receipt)

        #expect(first.id != second.id)
        let after = try #require(try await banking.accounts().first { $0.id == model.fromID }).balance
        #expect(after == before + -rupees(200))
    }
}
