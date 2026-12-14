import Foundation
import Supabase

/// Real backend: Supabase Auth + Postgres (through Row Level Security and the
/// `transfer_funds` database function defined in supabase/migrations).
///
/// The SDK keeps the session in the Keychain and refreshes the access token automatically.
final class SupabaseBackend: AuthService, BankingService {
    private let client: SupabaseClient

    init(url: URL, anonKey: String) {
        client = SupabaseClient(supabaseURL: url, supabaseKey: anonKey)
    }

    // MARK: - AuthService

    func restoreSession() async -> UserSession? {
        guard let session = try? await client.auth.session else { return nil }  // refreshes if expired
        return Self.userSession(from: session)
    }

    func signIn(email: String, password: String) async throws -> UserSession {
        do {
            let session = try await client.auth.signIn(email: email, password: password)
            return Self.userSession(from: session)
        } catch {
            throw Self.map(error)
        }
    }

    func signUp(fullName: String, email: String, password: String) async throws -> SignUpResult {
        do {
            let response = try await client.auth.signUp(
                email: email,
                password: password,
                data: ["full_name": .string(fullName)]   // read by the handle_new_user() trigger
            )
            switch response {
            case .session(let session): return .signedIn(Self.userSession(from: session))
            case .user: return .confirmationRequired(email: email)
            }
        } catch {
            throw Self.map(error)
        }
    }

    func sendPasswordReset(email: String) async throws {
        do {
            try await client.auth.resetPasswordForEmail(email)
        } catch {
            throw Self.map(error)
        }
    }

    func signOut() async {
        try? await client.auth.signOut()
    }

    // MARK: - BankingService

    private struct AccountRow: Decodable {
        let id: UUID
        let name: String
        let type: String
        let currency: String
        let account_number: String
    }

    private struct BalanceRow: Decodable {
        let account_id: UUID
        let balance_minor: Int64
    }

    private struct EntryRow: Decodable {
        struct TxRow: Decodable { let kind: String; let description: String }
        let id: UUID
        let account_id: UUID
        let amount_minor: Int64
        let created_at: Date
        let transactions: TxRow
    }

    private struct TransferParams: Encodable {
        let p_from_account: UUID
        let p_to_account: UUID
        let p_amount_minor: Int64
        let p_idempotency_key: String
        let p_description: String
    }

    func accounts() async throws -> [Account] {
        do {
            // RLS makes these return only the signed-in user's rows.
            async let accountRows: [AccountRow] = client.from("accounts")
                .select("id,name,type,currency,account_number")
                .order("created_at")
                .execute().value
            async let balanceRows: [BalanceRow] = client.from("account_balances")
                .select("account_id,balance_minor")
                .execute().value

            let balances = Dictionary(uniqueKeysWithValues: try await balanceRows.map { ($0.account_id, $0.balance_minor) })
            return try await accountRows.map { row in
                Account(id: row.id,
                        name: row.name,
                        type: AccountType(rawValue: row.type) ?? .checking,
                        balance: Money(minorUnits: balances[row.id] ?? 0, currency: row.currency),
                        number: row.account_number)
            }
        } catch {
            throw Self.map(error)
        }
    }

    func transactions(accountID: UUID, before: Date?, limit: Int) async throws -> [Transaction] {
        do {
            let account: CurrencyRow = try await client.from("accounts")
                .select("currency")
                .eq("id", value: accountID.uuidString)
                .single()
                .execute().value
            let currency = account.currency

            var query = client.from("ledger_entries")
                .select("id,account_id,amount_minor,created_at,transactions(kind,description)")
                .eq("account_id", value: accountID.uuidString)
            if let before {
                query = query.lt("created_at", value: Self.timestamp(before))
            }
            let rows: [EntryRow] = try await query
                .order("created_at", ascending: false)
                .limit(limit)
                .execute().value

            return rows.map { row in
                Transaction(id: row.id,
                            accountID: row.account_id,
                            amount: Money(minorUnits: row.amount_minor, currency: currency),
                            kind: Transaction.Kind(rawValue: row.transactions.kind) ?? .transfer,
                            description: row.transactions.description.isEmpty
                                ? row.transactions.kind.capitalized
                                : row.transactions.description,
                            date: row.created_at)
            }
        } catch {
            throw Self.map(error)
        }
    }

    func transfer(from: UUID, to: UUID, amount: Money, description: String,
                  idempotencyKey: String) async throws -> UUID {
        do {
            let params = TransferParams(p_from_account: from, p_to_account: to,
                                        p_amount_minor: amount.minorUnits,
                                        p_idempotency_key: idempotencyKey,
                                        p_description: description)
            return try await client.rpc("transfer_funds", params: params).execute().value
        } catch {
            throw Self.map(error)
        }
    }

    private struct CurrencyRow: Decodable { let currency: String }

    // MARK: - Payees (Phase 3 — see migrations/20261211000000_payees_and_limits.sql)

    private struct PayeeRow: Decodable {
        let id: UUID
        let nickname: String
        let account_number: String
        let holder_name: String

        var payee: Payee {
            Payee(id: id, nickname: nickname, accountNumber: account_number, holderName: holder_name)
        }
    }

    private struct LookupRow: Decodable { let holder_name: String }

    private struct LimitsRow: Decodable {
        let per_transfer_minor: Int64
        let daily_minor: Int64
        let used_today_minor: Int64
    }

    private struct PayParams: Encodable {
        let p_payee_id: UUID
        let p_from_account: UUID
        let p_amount_minor: Int64
        let p_idempotency_key: String
        let p_description: String
    }

    func payees() async throws -> [Payee] {
        do {
            let rows: [PayeeRow] = try await client.from("payees")
                .select("id,nickname,account_number,holder_name")
                .order("created_at")
                .execute().value
            return rows.map(\.payee)
        } catch {
            throw Self.map(error)
        }
    }

    func lookupAccount(number: String) async throws -> String {
        let digits = AccountNumber.normalize(number)
        guard AccountNumber.isValid(digits) else { throw BankingError.invalidAccountNumber }
        do {
            let rows: [LookupRow] = try await client
                .rpc("lookup_account", params: ["p_account_number": digits])
                .execute().value
            guard let row = rows.first else { throw BankingError.accountNotFound }
            return row.holder_name
        } catch let error as BankingError {
            throw error
        } catch {
            throw Self.map(error)
        }
    }

    func addPayee(nickname: String, accountNumber: String) async throws -> Payee {
        let digits = AccountNumber.normalize(accountNumber)
        guard AccountNumber.isValid(digits) else { throw BankingError.invalidAccountNumber }
        do {
            let row: PayeeRow = try await client
                .rpc("add_payee", params: ["p_nickname": nickname, "p_account_number": digits])
                .execute().value
            return row.payee
        } catch {
            throw Self.map(error)
        }
    }

    func deletePayee(id: UUID) async throws {
        do {
            try await client.from("payees").delete().eq("id", value: id.uuidString).execute()
        } catch {
            throw Self.map(error)
        }
    }

    func transferLimits() async throws -> TransferLimits {
        do {
            let rows: [LimitsRow] = try await client.rpc("get_transfer_limits").execute().value
            guard let row = rows.first else { throw BankingError.server("Limits unavailable.") }
            let currency = "PKR"   // all accounts are PKR for now
            return TransferLimits(perTransfer: Money(minorUnits: row.per_transfer_minor, currency: currency),
                                  daily: Money(minorUnits: row.daily_minor, currency: currency),
                                  usedToday: Money(minorUnits: row.used_today_minor, currency: currency))
        } catch let error as BankingError {
            throw error
        } catch {
            throw Self.map(error)
        }
    }

    func pay(payeeID: UUID, from: UUID, amount: Money, description: String,
             idempotencyKey: String) async throws -> UUID {
        do {
            let params = PayParams(p_payee_id: payeeID, p_from_account: from,
                                   p_amount_minor: amount.minorUnits,
                                   p_idempotency_key: idempotencyKey,
                                   p_description: description)
            return try await client.rpc("pay_payee", params: params).execute().value
        } catch {
            throw Self.map(error)
        }
    }

    // MARK: - Helpers

    /// Postgres-compatible timestamp with milliseconds, used for paging.
    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func userSession(from session: Session) -> UserSession {
        let name: String
        if case .string(let value)? = session.user.userMetadata["full_name"] {
            name = value
        } else {
            name = ""
        }
        return UserSession(userID: session.user.id,
                           email: session.user.email ?? "",
                           fullName: name,
                           accessToken: session.accessToken)
    }

    /// Converts SDK/database errors into the app's BankingError so screens show friendly text.
    private static func map(_ error: Error) -> BankingError {
        if let authError = error as? AuthError {
            switch authError.errorCode {
            case .invalidCredentials: return .invalidCredentials
            case .emailNotConfirmed: return .emailNotConfirmed
            case .userAlreadyExists, .emailExists: return .emailAlreadyRegistered
            case .weakPassword: return .weakPassword
            default:
                if case .sessionMissing = authError { return .notAuthenticated }
                return .server(authError.localizedDescription)
            }
        }
        if let dbError = error as? PostgrestError {
            // Messages come from the RAISE EXCEPTION lines in transfer_funds().
            let message = dbError.message.lowercased()
            if message.contains("insufficient funds") { return .insufficientFunds }
            if message.contains("over per-transfer limit") { return .overPerTransferLimit }
            if message.contains("over daily limit") { return .overDailyLimit }
            if message.contains("invalid account number") { return .invalidAccountNumber }
            if message.contains("your own account") { return .cannotAddOwnAccount }
            if message.contains("payee already added") { return .payeeAlreadyAdded }
            if message.contains("payee not found") { return .payeeNotFound }
            if message.contains("same account") { return .sameAccount }
            if message.contains("amount must be positive") { return .invalidAmount }
            if message.contains("not authenticated") || dbError.code == "PGRST301" { return .notAuthenticated }
            if message.contains("not found") || dbError.code == "42501" { return .accountNotFound }
            return .server(dbError.message)
        }
        if error is URLError { return .network }
        return .server(error.localizedDescription)
    }
}
