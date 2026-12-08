import CryptoKit
import Foundation
import Security

public protocol KeychainStoring: Sendable {
    func save(data: Data, service: String, account: String) -> Bool
    func load(service: String, account: String) -> Data?
    func delete(service: String, account: String) -> Bool
}

public struct SystemKeychainStore: KeychainStoring {
    public init() {}

    public func save(data: Data, service: String, account: String) -> Bool {
        _ = delete(service: service, account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    public func load(service: String, account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    public func delete(service: String, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

public struct KidsLockPINManager: Sendable {
    private struct StoredPIN: Codable {
        let saltHex: String
        let hashHex: String
    }

    public static let service = "com.saneapps.sanebar.kidslock"
    public static let account = "pin-hash-v1"

    private let keychain: any KeychainStoring

    public init(keychain: any KeychainStoring = SystemKeychainStore()) {
        self.keychain = keychain
    }

    public static func isValidPIN(_ pin: String) -> Bool {
        pin.count == 4 && pin.allSatisfy(\.isNumber)
    }

    public var hasPIN: Bool {
        keychain.load(service: Self.service, account: Self.account) != nil
    }

    public func setPIN(_ pin: String) -> Bool {
        guard Self.isValidPIN(pin) else { return false }
        var saltBytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, saltBytes.count, &saltBytes)
        if status != errSecSuccess {
            saltBytes = (0..<16).map { _ in UInt8.random(in: 0...255) }
        }
        let saltHex = saltBytes.map { String(format: "%02x", $0) }.joined()
        let hashHex = Self.hash(pin: pin, saltHex: saltHex)
        guard let data = try? JSONEncoder().encode(StoredPIN(saltHex: saltHex, hashHex: hashHex)) else {
            return false
        }
        return keychain.save(data: data, service: Self.service, account: Self.account)
    }

    public func verifyPIN(_ pin: String) -> Bool {
        guard Self.isValidPIN(pin),
              let data = keychain.load(service: Self.service, account: Self.account),
              let stored = try? JSONDecoder().decode(StoredPIN.self, from: data) else {
            return false
        }
        let candidate = Self.hash(pin: pin, saltHex: stored.saltHex)
        return constantTimeEqual(candidate, stored.hashHex)
    }

    public func clearPIN() -> Bool {
        keychain.delete(service: Self.service, account: Self.account)
    }

    private static func hash(pin: String, saltHex: String) -> String {
        let payload = Data("\(saltHex):sanebar-kids-lock:\(pin)".utf8)
        let digest = SHA256.hash(data: payload)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }
}
