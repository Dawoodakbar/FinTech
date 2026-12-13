import Foundation
import Testing
@testable import Vaultly

/// Phase 2: loading history page by page, error states and totals.
@MainActor
struct AccountDetailViewModelTests {
    private func model(_ banking: TestBanking) async throws -> AccountDetailViewModel {
        let checking = try #require(try await banking.accounts().first { $0.type == .checking })
        return AccountDetailViewModel(account: checking, banking: banking)
    }

    @Test func firstLoadShowsOnePageNewestFirst() async throws {
        let model = try await model(try await TestBanking.signedIn())
        await model.load()

        #expect(model.errorMessage == nil)
        #expect(model.transactions.count == AccountDetailViewModel.pageSize)
        #expect(model.hasMore)
        #expect(model.transactions.map(\.date) == model.transactions.map(\.date).sorted(by: >))
    }

    @Test func scrollingLoadsOlderPagesUntilTheEndWithoutDuplicates() async throws {
        let banking = try await TestBanking.signedIn()
        let model = try await model(banking)
        await model.load()

        var pages = 1
        while model.hasMore && pages < 50 {
            let before = model.transactions.count
            await model.loadMore()
            #expect(model.transactions.count > before || !model.hasMore)
            pages += 1
        }

        let everything = try await banking.base.transactions(accountID: model.account.id, before: nil, limit: 10_000)
        #expect(!model.hasMore)
        #expect(model.transactions.count == everything.count)
        #expect(Set(model.transactions.map(\.id)).count == model.transactions.count)   // no duplicates
        #expect(model.transactions.map(\.date) == model.transactions.map(\.date).sorted(by: >))
    }

    @Test func firstPageErrorShowsTryAgainAndRecovers() async throws {
        let banking = try await TestBanking.signedIn()
        let model = try await model(banking)

        await banking.setFailures(firstPage: true)
        await model.load()
        #expect(model.errorMessage == BankingError.network.localizedDescription)
        #expect(model.transactions.isEmpty)

        await banking.setFailures()          // network is back → "Try again"
        await model.load()
        #expect(model.errorMessage == nil)
        #expect(!model.transactions.isEmpty)
    }

    @Test func olderPageErrorKeepsTheListVisible() async throws {
        let banking = try await TestBanking.signedIn()
        let model = try await model(banking)
        await model.load()
        let shown = model.transactions

        await banking.setFailures(olderPages: true)
        await model.loadMore()
        #expect(model.loadMoreError != nil)
        #expect(model.errorMessage == nil)
        #expect(model.transactions == shown)

        await banking.setFailures()
        await model.loadMore()
        #expect(model.loadMoreError == nil)
        #expect(model.transactions.count > shown.count)
    }

    @Test func totalsFollowTheFilter() async throws {
        let model = try await model(try await TestBanking.signedIn())
        await model.load()
        while model.hasMore { await model.loadMore() }

        let all = model.visibleTransactions
        let expectedIn = all.filter(\.amount.isPositive).reduce(Int64(0)) { $0 + $1.amount.minorUnits }
        let expectedOut = all.filter { !$0.amount.isPositive }.reduce(Int64(0)) { $0 + $1.amount.minorUnits }
        #expect(model.totalIn.minorUnits == expectedIn)
        #expect(model.totalOut.minorUnits == expectedOut)

        model.filter.direction = .moneyIn
        #expect(model.totalOut.minorUnits == 0)
        let allMoneyIn = model.visibleTransactions.allSatisfy { $0.amount.isPositive }
        #expect(allMoneyIn)

        model.clearFilters()
        #expect(!model.filter.isActive)
        #expect(model.visibleTransactions.count == all.count)
    }

    @Test func searchingSalaryFindsTheThreeSalaries() async throws {
        let model = try await model(try await TestBanking.signedIn())
        await model.load()
        while model.hasMore { await model.loadMore() }

        model.filter.searchText = "salary"
        #expect(model.visibleTransactions.count == 3)
        #expect(model.totalIn == rupees(750_000))
    }
}
