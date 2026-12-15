import CommonCrypto
import Foundation
import Security

/// Where the PIN record is kept. The app uses the Keychain; tests use memory.
protocol SecretStore: Sendable {
    func read() -> Data?
    func write(_ data: Data) -> Bool
    func delete()
}

/// One Keychain item: only readable while the phone is unlocked, never synced or backed up.
struct KeychainSecretStore: SecretStore {
    var account = "applock.pin"

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Bundle.main.bundleIdentifier ?? "Vaultly",
         kSecAttrAccount as String: account]
    }

    func read() -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    func write(_ data: Data) -> Bool {
        delete()
        var request = query
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        request[kSecValueData as String] = data
        return SecItemAdd(request as CFDictionary, nil) == errSecSuccess
    }

    func delete() {
        SecItemDelete(query as CFDictionary)
    }
}

/// The app PIN. The PIN itself is never stored: only a random salt and a slow hash of salt + PIN.
/// The record remembers whose PIN it is, so another customer on the same phone never inherits it.
struct PINVault: Sendable {
    static let length = 6

    private struct Record: Codable {
        let owner: String
        let salt: Data
        let hash: Data
        let rounds: UInt32
    }

    var store: any SecretStore = KeychainSecretStore()
    /// Higher = each guess is slower. Tests use a small number.
    var rounds: UInt32 = 200_000

    static func isValid(_ pin: String) -> Bool {
        pin.count == length && pin.allSatisfy { $0.isASCII && $0.isNumber }
    }

    func hasPIN(owner: String) -> Bool { record(owner: owner) != nil }

    func save(_ pin: String, owner: String) -> Bool {
        guard Self.isValid(pin) else { return false }
        var generator = SystemRandomNumberGenerator()
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        guard let hash = Self.hash(pin, salt: salt, rounds: rounds),
              let data = try? JSONEncoder().encode(Record(owner: owner, salt: salt, hash: hash, rounds: rounds))
        else { return false }
        return store.write(data)
    }

    func matches(_ pin: String, owner: String) -> Bool {
        guard let record = record(owner: owner),
              let hash = Self.hash(pin, salt: record.salt, rounds: record.rounds),
              hash.count == record.hash.count else { return false }
        // Compare every byte, so the time taken doesn't hint at how close a guess was.
        return zip(hash, record.hash).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    func delete() { store.delete() }

    private func record(owner: String) -> Record? {
        guard let data = store.read(),
              let record = try? JSONDecoder().decode(Record.self, from: data),
              record.owner == owner else { return nil }
        return record
    }

    /// PBKDF2-HMAC-SHA256.
    private static func hash(_ pin: String, salt: Data, rounds: UInt32) -> Data? {
        var output = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { saltBytes in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pin, pin.utf8.count,
                                 saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                                 &output, output.count)
        }
        return status == kCCSuccess ? Data(output) : nil
    }
}

#if DEBUG
/// For previews and tests: keeps the PIN record in memory.
final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private(set) var data: Data?
    func read() -> Data? { data }
    func write(_ data: Data) -> Bool { self.data = data; return true }
    func delete() { data = nil }
}
#endif
