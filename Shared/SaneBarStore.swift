import Foundation
import Observation
#if os(macOS)
import SafariServices
#endif

public enum SafariExtensionState: Equatable, Sendable {
    case unknown
    case enabled
    case disabled
}

public enum SettingsMutationResult: Equatable, Sendable {
    case applied
    case blockedByKidsLock
}

/// Shared persistence helper usable from both the main app and the Safari Web Extension handler.
public struct SaneBarSharedStorage: Sendable {
    public static let macExtensionBundleID = "com.sanebar.app.SafariExtension"
    public static let iosExtensionBundleID = "com.sanebar.ios.SafariExtension"

    public static func defaults() -> UserDefaults {
        UserDefaults(suiteName: SaneBarSettings.appGroupID) ?? .standard
    }

    public static func load(from defaults: UserDefaults = defaults(), iCloud: NSUbiquitousKeyValueStore? = nil) -> SaneBarSettings {
        let local = defaults.data(forKey: SaneBarSettings.storageKey).flatMap(SaneBarSettings.decode(from:))
        let remote = iCloud?.data(forKey: SaneBarSettings.storageKey).flatMap(SaneBarSettings.decode(from:))

        switch (local, remote) {
        case let (l?, r?):
            return r.updatedAt > l.updatedAt ? r : l
        case let (l?, nil):
            return l
        case let (nil, r?):
            return r
        case (nil, nil):
            return .default
        }
    }

    @discardableResult
    public static func save(
        _ settings: SaneBarSettings,
        to defaults: UserDefaults = defaults(),
        iCloud: NSUbiquitousKeyValueStore? = nil
    ) -> Bool {
        guard let data = try? settings.encodedJSONData() else { return false }
        defaults.set(data, forKey: SaneBarSettings.storageKey)
        if let iCloud {
            iCloud.set(data, forKey: SaneBarSettings.storageKey)
            iCloud.synchronize()
        }
        return true
    }

    /// Fail-closed handler for Safari popup native messages.
    /// Rejects any popup mutation when `kidsLock.enabled == true` and never lets the popup change `kidsLock.enabled`.
    public static func handleNativeMessage(
        _ message: [String: Any],
        defaults: UserDefaults = defaults(),
        iCloud: NSUbiquitousKeyValueStore? = nil
    ) -> [String: Any] {
        let type = message["type"] as? String ?? ""
        let current = load(from: defaults, iCloud: iCloud)

        switch type {
        case "getSettings":
            return [
                "ok": true,
                "settings": current.encodedDictionary()
            ]

        case "setSettings":
            if current.kidsLock.enabled {
                return [
                    "ok": false,
                    "locked": true,
                    "error": "Kids Lock is active. Unlock inside the SaneBar app with your PIN.",
                    "settings": current.encodedDictionary()
                ]
            }
            guard let raw = message["settings"] as? [String: Any],
                  var incoming = SaneBarSettings.decode(from: raw) else {
                return [
                    "ok": false,
                    "error": "Invalid settings payload.",
                    "settings": current.encodedDictionary()
                ]
            }
            // Popup can never enable or disable Kids Lock; only the container app with PIN can.
            incoming.kidsLock.enabled = current.kidsLock.enabled
            incoming.updatedAt = Date().timeIntervalSince1970
            save(incoming, to: defaults, iCloud: iCloud)
            return [
                "ok": true,
                "settings": incoming.encodedDictionary()
            ]

        default:
            return [
                "ok": false,
                "error": "Unknown message type."
            ]
        }
    }
}

@MainActor
@Observable
public final class SaneBarStore {
    public private(set) var settings: SaneBarSettings
    public private(set) var safariExtensionState: SafariExtensionState = .unknown
    public private(set) var lastSyncedAt: Date?
    public var showingUnlockPrompt: Bool = false

    private let defaults: UserDefaults
    private let iCloud: NSUbiquitousKeyValueStore?
    private let pinManager: KidsLockPINManager
    private var cloudObserver: NSObjectProtocol?

    public static var isICloudKVAvailable: Bool {
        #if os(macOS)
        // Unsigned/ad-hoc Debug builds without an iCloud KV entitlement must not touch NSUbiquitousKeyValueStore.default
        guard FileManager.default.ubiquityIdentityToken != nil else { return false }
        return Bundle.main.object(forInfoDictionaryKey: "SaneBarICloudEnabled") as? Bool == true
        #else
        return FileManager.default.ubiquityIdentityToken != nil
            && Bundle.main.object(forInfoDictionaryKey: "SaneBarICloudEnabled") as? Bool == true
        #endif
    }

    public init(
        defaults: UserDefaults = SaneBarSharedStorage.defaults(),
        useICloud: Bool = SaneBarStore.isICloudKVAvailable,
        pinManager: KidsLockPINManager = KidsLockPINManager()
    ) {
        self.defaults = defaults
        self.iCloud = useICloud ? NSUbiquitousKeyValueStore.default : nil
        self.pinManager = pinManager
        self.settings = SaneBarSharedStorage.load(from: defaults, iCloud: self.iCloud)

        if let cloud = self.iCloud {
            cloud.synchronize()
            self.cloudObserver = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                object: cloud,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.reloadFromStorage()
                }
            }
        }
    }

    public var isKidsLocked: Bool {
        settings.kidsLock.enabled
    }

    public var hasConfiguredPIN: Bool {
        pinManager.hasPIN
    }

    public func reloadFromStorage() {
        let loaded = SaneBarSharedStorage.load(from: defaults, iCloud: iCloud)
        if loaded != settings {
            settings = loaded
            lastSyncedAt = Date()
        }
    }

    @discardableResult
    public func mutate(_ edit: (inout SaneBarSettings) -> Void) -> SettingsMutationResult {
        if settings.kidsLock.enabled {
            showingUnlockPrompt = true
            return .blockedByKidsLock
        }
        var next = settings
        edit(&next)
        next.updatedAt = Date().timeIntervalSince1970
        settings = next
        persist(next)
        return .applied
    }

    public func enableKidsLock(withNewPIN pin: String) -> Bool {
        guard pinManager.setPIN(pin) else { return false }
        var next = settings
        next.kidsLock.enabled = true
        next.updatedAt = Date().timeIntervalSince1970
        settings = next
        persist(next)
        return true
    }

    public func lockWithExistingPIN() -> Bool {
        guard pinManager.hasPIN else { return false }
        var next = settings
        next.kidsLock.enabled = true
        next.updatedAt = Date().timeIntervalSince1970
        settings = next
        persist(next)
        return true
    }

    public func unlockKidsLock(withPIN pin: String) -> Bool {
        guard pinManager.verifyPIN(pin) else { return false }
        var next = settings
        next.kidsLock.enabled = false
        next.updatedAt = Date().timeIntervalSince1970
        settings = next
        persist(next)
        showingUnlockPrompt = false
        return true
    }

    public func removeKidsLockPIN(verifyingCurrentPIN pin: String) -> Bool {
        guard pinManager.verifyPIN(pin) else { return false }
        _ = pinManager.clearPIN()
        var next = settings
        next.kidsLock.enabled = false
        next.updatedAt = Date().timeIntervalSince1970
        settings = next
        persist(next)
        return true
    }

    public func syncNow() {
        persist(settings)
        reloadFromStorage()
        lastSyncedAt = Date()
    }

    public func refreshSafariExtensionState() {
        #if os(macOS)
        Self.fetchSafariExtensionEnabled(identifier: SaneBarSharedStorage.macExtensionBundleID) { [weak self] isEnabled in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let isEnabled {
                    self.safariExtensionState = isEnabled ? .enabled : .disabled
                } else {
                    self.safariExtensionState = .unknown
                }
            }
        }
        #else
        safariExtensionState = .unknown
        #endif
    }

    public func openSafariExtensionPreferences() {
        #if os(macOS)
        Self.openSafariPreferencesNonisolated(identifier: SaneBarSharedStorage.macExtensionBundleID)
        #endif
    }

    private func persist(_ next: SaneBarSettings) {
        SaneBarSharedStorage.save(next, to: defaults, iCloud: iCloud)
        lastSyncedAt = Date()
        #if os(macOS)
        Self.dispatchSettingsNonisolated(
            identifier: SaneBarSharedStorage.macExtensionBundleID,
            userInfo: ["settings": next.encodedDictionary()]
        )
        #endif
    }

    #if os(macOS)
    @_silgen_name("sanebar_get_safari_extension_state")
    private nonisolated static func _sanebarGetSafariExtensionState(
        _ identifier: NSString,
        _ completion: @escaping @convention(block) (Int) -> Void
    )

    private nonisolated static func fetchSafariExtensionEnabled(
        identifier: String,
        completion: @escaping @Sendable (Bool?) -> Void
    ) {
        _sanebarGetSafariExtensionState(identifier as NSString) { code in
            switch code {
            case 1: completion(true)
            case 0: completion(false)
            default: completion(nil)
            }
        }
    }

    private nonisolated static func openSafariPreferencesNonisolated(identifier: String) {
        SFSafariApplication.showPreferencesForExtension(withIdentifier: identifier) { _ in }
    }

    private nonisolated static func dispatchSettingsNonisolated(
        identifier: String,
        userInfo: [String: Any]
    ) {
        SFSafariApplication.dispatchMessage(
            withName: "settingsUpdated",
            toExtensionWithIdentifier: identifier,
            userInfo: userInfo
        ) { _ in }
    }
    #endif
}
