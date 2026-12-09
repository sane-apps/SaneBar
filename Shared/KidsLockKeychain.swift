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

public enum PINVerificationResult: Equatable, Sendable {
    case verified
    case incorrect(failedAttempts: Int, pauseSeconds: TimeInterval?)
    case paused(remainingSeconds: TimeInterval)
    case invalidOrNotConfigured
}

public struct KidsLockPINManager: Sendable {
    private struct StoredPIN: Codable {
        let saltHex: String
        let hashHex: String
    }

    private struct AttemptState: Codable {
        var failedAttempts: Int
        var lockedUntilTimestamp: TimeInterval?
    }

    public static let service = "com.sanebar.app.kidslock"
    public static let account = "pin-hash-v1"
    public static let attemptsAccount = "pin-attempts-v1"
    public static let maxAttemptsBeforePause = 5
    /// Progressive cooldowns after 5, 6, 7, and 8+ consecutive wrong PINs.
    public static let pauseScheduleSeconds: [TimeInterval] = [30, 60, 300, 900]

    private let keychain: any KeychainStoring
    private let now: @Sendable () -> Date

    public init(
        keychain: any KeychainStoring = SystemKeychainStore(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.keychain = keychain
        self.now = now
    }

    public static func isValidPIN(_ pin: String) -> Bool {
        pin.count == 4 && pin.allSatisfy(\.isNumber)
    }

    public static func pauseDuration(forFailedAttempts failedAttempts: Int) -> TimeInterval? {
        guard failedAttempts >= maxAttemptsBeforePause else { return nil }
        let index = min(failedAttempts - maxAttemptsBeforePause, pauseScheduleSeconds.count - 1)
        return pauseScheduleSeconds[index]
    }

    public static func formatPauseDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "1s" }
        let total = max(1, Int(ceil(seconds)))
        let mins = total / 60
        let secs = total % 60
        if mins == 0 {
            return "\(secs)s"
        }
        if secs == 0 {
            return mins == 1 ? "1 minute" : "\(mins) minutes"
        }
        return "\(mins)m \(secs)s"
    }

    public var hasPIN: Bool {
        keychain.load(service: Self.service, account: Self.account) != nil
    }

    public var failedAttemptCount: Int {
        loadAttemptState().failedAttempts
    }

    public var lockoutUntil: Date? {
        let currentDate = now()
        let remaining = remainingPauseSeconds(at: currentDate)
        guard remaining > 0 else { return nil }
        return currentDate.addingTimeInterval(remaining)
    }

    public func remainingPauseSeconds(at referenceDate: Date? = nil) -> TimeInterval {
        let currentDate = referenceDate ?? now()
        guard let until = loadAttemptState().lockedUntilTimestamp else { return 0 }
        let remaining = until - currentDate.timeIntervalSince1970
        guard remaining > 0 else { return 0 }
        let maxPause = Self.pauseScheduleSeconds.last ?? 900
        return min(remaining, maxPause)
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
        guard keychain.save(data: data, service: Self.service, account: Self.account) else {
            return false
        }
        clearAttemptState()
        return true
    }

    public func verifyPINWithThrottle(_ pin: String) -> PINVerificationResult {
        guard Self.isValidPIN(pin),
              let data = keychain.load(service: Self.service, account: Self.account),
              let stored = try? JSONDecoder().decode(StoredPIN.self, from: data) else {
            return .invalidOrNotConfigured
        }

        let currentDate = now()
        let remaining = remainingPauseSeconds(at: currentDate)
        if remaining > 0 {
            return .paused(remainingSeconds: remaining)
        }

        let candidate = Self.hash(pin: pin, saltHex: stored.saltHex)
        if constantTimeEqual(candidate, stored.hashHex) {
            clearAttemptState()
            return .verified
        }

        var state = loadAttemptState()
        state.failedAttempts += 1
        let pause = Self.pauseDuration(forFailedAttempts: state.failedAttempts)
        state.lockedUntilTimestamp = pause.map { currentDate.timeIntervalSince1970 + $0 }
        saveAttemptState(state)
        return .incorrect(failedAttempts: state.failedAttempts, pauseSeconds: pause)
    }

    public func verifyPIN(_ pin: String) -> Bool {
        verifyPINWithThrottle(pin) == .verified
    }

    public func clearPIN() -> Bool {
        clearAttemptState()
        return keychain.delete(service: Self.service, account: Self.account)
    }

    private func loadAttemptState() -> AttemptState {
        guard let data = keychain.load(service: Self.service, account: Self.attemptsAccount),
              let state = try? JSONDecoder().decode(AttemptState.self, from: data) else {
            return AttemptState(failedAttempts: 0, lockedUntilTimestamp: nil)
        }
        return state
    }

    private func saveAttemptState(_ state: AttemptState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        _ = keychain.save(data: data, service: Self.service, account: Self.attemptsAccount)
    }

    private func clearAttemptState() {
        _ = keychain.delete(service: Self.service, account: Self.attemptsAccount)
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
