import Foundation
import Observation
#if os(macOS) || os(iOS)
import SafariServices
#endif

public enum SafariExtensionState: Equatable, Sendable {
    case unknown
    case enabled
    case disabled
}

/// What the header says, with the same words on iPhone, iPad and Mac. Only a Safari extension that is
/// known to be on may be called active.
public enum ProtectionStatus: Equatable, Sendable {
    case extensionOff
    case locked
    case paused
    case checkSafari
    case active

    public init(extensionState: SafariExtensionState, globalEnabled: Bool, kidsLocked: Bool) {
        if extensionState == .disabled {
            self = .extensionOff
        } else if kidsLocked {
            self = .locked
        } else if !globalEnabled {
            self = .paused
        } else {
            self = extensionState == .enabled ? .active : .checkSafari
        }
    }

    public var label: String {
        switch self {
        case .extensionOff: "Status: Off"
        case .locked: "Status: PIN Locked"
        case .paused: "Status: Paused"
        case .checkSafari: "Check Safari settings"
        case .active: "Status: Active"
        }
    }

    /// How to turn the extension on. True on every platform.
    public static let turnOnHint = "Turn on SaneBar in Safari's Extensions settings."
}

#if DEBUG
/// Debug builds only: `-SANEBAR_FAKE_SAFARI_QUERY on|off|none` stands in for Safari's extension-state
/// query, so the setup guide's own logic can be driven from a test run. `none` is Safari giving no
/// answer, which is the case the app has to resolve from the extension's own report.
/// The whole type and its one caller sit inside `#if DEBUG`, so a Release build has no such switch.
enum FakeSafariQuery: String, Sendable {
    case on
    case off
    case noAnswer = "none"

    static let argument = "-SANEBAR_FAKE_SAFARI_QUERY"

    /// Safari's answer this stands for: nil means Safari could not answer.
    var answer: Bool? {
        switch self {
        case .on: return true
        case .off: return false
        case .noAnswer: return nil
        }
    }

    init?(arguments: [String]) {
        guard let i = arguments.firstIndex(of: Self.argument), arguments.indices.contains(i + 1),
              let parsed = FakeSafariQuery(rawValue: arguments[i + 1].lowercased())
        else { return nil }
        self = parsed
    }
}
#endif

public enum SettingsMutationResult: Equatable, Sendable {
    case applied
    case blockedByKidsLock
}

/// The small part of iCloud key-value storage SaneBar uses.
/// A protocol so tests can stand in for iCloud.
public protocol CloudKeyValueStoring: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ data: Data?, forKey key: String)
    func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: CloudKeyValueStoring {}

/// Shared persistence helper usable from both the main app and the Safari Web Extension handler.
public struct SaneBarSharedStorage: Sendable {
    #if SETAPP
    /// The Setapp build (Setapp app 1848) keeps the bundle ID that Setapp listing has always had,
    /// so it arrives as an update for people who already have SaneBar from Setapp.
    public static let appBundleID = "com.sanebar.app-setapp"
    public static let extensionBundleID = "com.sanebar.app-setapp.SafariExtension"
    #else
    /// One bundle ID for Mac, iPhone and iPad: a single App Store purchase covers all three only
    /// when every platform shares it. It is the ID the SaneBar name has always had on the App Store record.
    public static let appBundleID = "com.sanebar.app"
    public static let extensionBundleID = "com.sanebar.app.SafariExtension"
    #endif

    public static func defaults() -> UserDefaults {
        UserDefaults(suiteName: SaneBarSettings.appGroupID) ?? .standard
    }

    /// File in the app-group container that mirrors the settings. The app and the Safari extension
    /// run in different sandboxes and processes; a plain file written atomically does not depend on
    /// the preferences daemon (cfprefsd) agreeing on a suite, which on macOS left the app-group
    /// plist empty so toggles never reached the extension.
    public static func groupSettingsFileURL() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: SaneBarSettings.appGroupID)?
            .appendingPathComponent("sanebar-settings.json", isDirectory: false)
    }

    /// File in the app-group container that the Safari extension rewrites each time it messages the app.
    /// Safari runs only an enabled extension, so a recent file shows SaneBar is switched on. The app reads it
    /// when Safari's state query cannot answer: while Safari is open the query can fail with
    /// "no extension found" (SFErrorDomain 1) even though the extension is on.
    public static func extensionReportFileURL() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: SaneBarSettings.appGroupID)?
            .appendingPathComponent("extension-reported", isDirectory: false)
    }

    public static func recordExtensionReport(at url: URL?) {
        guard let url else { return }
        try? Data().write(to: url, options: .atomic)
    }

    /// File in the app-group container holding what the app last knew: "purchased", "grandfathered" or
    /// "none". The app starts from it when the App Store cannot be reached, and the Safari extension
    /// reads it because only the app asks the App Store.
    public static func proReasonFileURL() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: SaneBarSettings.appGroupID)?
            .appendingPathComponent("pro-entitlement", isDirectory: false)
    }

    public static func saveProReason(_ reason: String, to url: URL? = proReasonFileURL()) {
        guard let url else { return }
        try? Data(reason.utf8).write(to: url, options: .atomic)
    }

    public static func savedProReason(at url: URL? = proReasonFileURL()) -> String? {
        url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// Whether the popup may switch Pro rules on. False also covers "the app has not asked yet", so it
    /// must never be used to switch anything off.
    public static func isProUnlocked(at url: URL? = proReasonFileURL()) -> Bool {
        #if SETAPP
        return true
        #else
        guard let reason = savedProReason(at: url) else { return false }
        return ["purchased", "grandfathered"].contains(reason)
        #endif
    }

    /// How long a report from the extension counts. Switching SaneBar on starts its background
    /// worker, which reports at once; every page load on the six sites reports again. A switched-off
    /// extension cannot report, so an old file must not keep saying it is on.
    public static let extensionReportLifetime: TimeInterval = 5 * 60

    /// Safari's answer wins. When Safari gives none, a fresh report from the extension means it is on;
    /// otherwise the last answer Safari did give stands.
    public static func resolveExtensionState(
        queried: Bool?,
        reportedFresh: Bool,
        previous: SafariExtensionState
    ) -> SafariExtensionState {
        switch queried {
        case true?: return .enabled
        case false?: return .disabled
        case nil: return reportedFresh ? .enabled : previous
        }
    }

    /// Newest of the defaults copy and the file copy.
    static func loadLocal(defaults: UserDefaults, fileURL: URL?) -> SaneBarSettings? {
        let fromDefaults = defaults.data(forKey: SaneBarSettings.storageKey).flatMap(SaneBarSettings.decode(from:))
        let fromFile = fileURL.flatMap { try? Data(contentsOf: $0) }.flatMap(SaneBarSettings.decode(from:))
        switch (fromDefaults, fromFile) {
        case let (d?, f?): return f.updatedAt > d.updatedAt ? f : d
        case let (d?, nil): return d
        case let (nil, f?): return f
        case (nil, nil): return nil
        }
    }

    /// Reads this device's settings and, when given, the iCloud copy.
    ///
    /// Kids Lock belongs to one device, because its PIN lives in that device's Keychain:
    /// - a locked device keeps its own settings and ignores iCloud until a parent unlocks it,
    ///   so nobody can loosen the rules from another device;
    /// - the lock itself is never taken from iCloud, so a device cannot end up locked with no PIN.
    public static func load(from defaults: UserDefaults = defaults(), iCloud: (any CloudKeyValueStoring)? = nil, fileURL: URL? = nil) -> SaneBarSettings {
        let local = loadLocal(defaults: defaults, fileURL: fileURL)
        let remote = iCloud?.data(forKey: SaneBarSettings.storageKey).flatMap(SaneBarSettings.decode(from:))

        switch (local, remote) {
        case let (l?, r?):
            if l.kidsLock.enabled { return l }
            guard r.updatedAt > l.updatedAt else { return l }
            var adopted = r
            adopted.kidsLock = l.kidsLock
            return adopted
        case let (l?, nil):
            return l
        case let (nil, r?):
            var adopted = r
            adopted.kidsLock = KidsLockSettings()
            return adopted
        case (nil, nil):
            return .default
        }
    }

    @discardableResult
    public static func save(
        _ settings: SaneBarSettings,
        to defaults: UserDefaults = defaults(),
        iCloud: (any CloudKeyValueStoring)? = nil,
        fileURL: URL? = nil
    ) -> Bool {
        guard let data = try? settings.encodedJSONData() else { return false }
        defaults.set(data, forKey: SaneBarSettings.storageKey)
        if let fileURL { try? data.write(to: fileURL, options: .atomic) }
        if let iCloud {
            // The copy that leaves the device never carries the lock (see `load`).
            var cloudCopy = settings
            cloudCopy.kidsLock = KidsLockSettings()
            if let cloudData = try? cloudCopy.encodedJSONData() {
                iCloud.set(cloudData, forKey: SaneBarSettings.storageKey)
                _ = iCloud.synchronize()
            }
        }
        return true
    }

    /// Reads the build flag that says this build carries the iCloud key-value entitlement.
    /// Info files hold it as text ("YES"/"NO") filled in from a build setting.
    public static func infoFlagEnabled(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let text = value as? String {
            return ["yes", "true", "1"].contains(text.lowercased())
        }
        return false
    }

    /// Fail-closed handler for Safari popup native messages.
    /// Rejects any popup mutation when `kidsLock.enabled == true` and never lets the popup change `kidsLock.enabled`.
    /// Without Pro it refuses to switch a Pro rule on; rules already on stay on and can be switched off.
    public static func handleNativeMessage(
        _ message: [String: Any],
        defaults: UserDefaults = defaults(),
        iCloud: (any CloudKeyValueStoring)? = nil,
        fileURL: URL? = nil,
        isPro: Bool = false
    ) -> [String: Any] {
        let type = message["type"] as? String ?? ""
        let current = load(from: defaults, iCloud: iCloud, fileURL: fileURL)

        switch type {
        case "getSettings":
            return [
                "ok": true,
                "isPro": isPro,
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
            if !isPro, incoming.sites.turnsOnProRule(from: current.sites) {
                return [
                    "ok": false,
                    "error": "This switch needs SaneBar Pro. Open the SaneBar app to unlock it.",
                    "settings": current.encodedDictionary()
                ]
            }
            // Popup can never enable or disable Kids Lock; only the container app with PIN can.
            incoming.kidsLock.enabled = current.kidsLock.enabled
            // The popup only shows the schedule, which is also a Pro feature.
            incoming.focusSchedule = current.focusSchedule
            incoming.updatedAt = Date().timeIntervalSince1970
            save(incoming, to: defaults, iCloud: iCloud, fileURL: fileURL)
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
    /// Last time this device sent settings to iCloud or took them from it. Nil while sync is off.
    public private(set) var lastSyncedAt: Date?
    /// Non-nil while Kids Lock PIN entry is paused after repeated wrong PINs.
    public private(set) var pinLockoutUntil: Date?
    public var showingUnlockPrompt: Bool = false

    private let defaults: UserDefaults
    private let settingsFile: URL?
    private let extensionReportFile: URL?
    private let iCloud: (any CloudKeyValueStoring)?
    private let pinManager: KidsLockPINManager
    private var cloudObserver: NSObjectProtocol?

    /// True only in a build whose Info file sets `SaneBarICloudEnabled` and that is signed with the
    /// iCloud key-value entitlement. No shipped configuration does either today: settings stay on the device.
    /// A build without the entitlement must not touch `NSUbiquitousKeyValueStore.default`.
    public static var isICloudKVAvailable: Bool {
        SaneBarSharedStorage.infoFlagEnabled(Bundle.main.object(forInfoDictionaryKey: "SaneBarICloudEnabled"))
    }

    /// Whether this build copies settings to and from iCloud. The screens read it so they
    /// never promise sync in a build that cannot do it.
    public var isCloudSyncOn: Bool {
        iCloud != nil
    }

    public init(
        defaults injectedDefaults: UserDefaults? = nil,
        settingsFile injectedFile: URL? = nil,
        extensionReportFile injectedReportFile: URL? = nil,
        useICloud: Bool = SaneBarStore.isICloudKVAvailable,
        cloudStore: (any CloudKeyValueStoring)? = nil,
        pinManager: KidsLockPINManager = KidsLockPINManager()
    ) {
        // No injected defaults means production: shared app-group defaults plus the group file.
        let defaults = injectedDefaults ?? SaneBarSharedStorage.defaults()
        let file = injectedDefaults == nil ? SaneBarSharedStorage.groupSettingsFileURL() : injectedFile
        self.defaults = defaults
        self.settingsFile = file
        self.extensionReportFile = injectedDefaults == nil ? SaneBarSharedStorage.extensionReportFileURL() : injectedReportFile
        self.iCloud = cloudStore ?? (useICloud ? NSUbiquitousKeyValueStore.default : nil)
        self.pinManager = pinManager
        self.pinLockoutUntil = pinManager.lockoutUntil
        self.settings = SaneBarSharedStorage.load(from: defaults, iCloud: self.iCloud, fileURL: file)
        // The Safari extension reads only this device's shared storage, so anything
        // taken from iCloud at launch has to be written there.
        SaneBarSharedStorage.save(self.settings, to: defaults, iCloud: nil, fileURL: file)

        if let cloud = self.iCloud {
            _ = cloud.synchronize()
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

    public func remainingPINPauseSeconds(at date: Date = Date()) -> TimeInterval {
        pinManager.remainingPauseSeconds(at: date)
    }

    public func reloadFromStorage() {
        let loaded = SaneBarSharedStorage.load(from: defaults, iCloud: iCloud, fileURL: settingsFile)
        if loaded != settings {
            settings = loaded
            // Write what came from iCloud where the Safari extension can read it.
            SaneBarSharedStorage.save(loaded, to: defaults, iCloud: nil, fileURL: settingsFile)
            if iCloud != nil { lastSyncedAt = Date() }
            notifyExtension(of: loaded)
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
        pinLockoutUntil = nil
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

    public func attemptUnlockKidsLock(withPIN pin: String) -> PINVerificationResult {
        let result = pinManager.verifyPINWithThrottle(pin)
        pinLockoutUntil = pinManager.lockoutUntil
        guard result == .verified else { return result }
        var next = settings
        next.kidsLock.enabled = false
        next.updatedAt = Date().timeIntervalSince1970
        settings = next
        persist(next)
        showingUnlockPrompt = false
        return .verified
    }

    public func unlockKidsLock(withPIN pin: String) -> Bool {
        attemptUnlockKidsLock(withPIN: pin) == .verified
    }

    public func attemptRemoveKidsLockPIN(verifyingCurrentPIN pin: String) -> PINVerificationResult {
        let result = pinManager.verifyPINWithThrottle(pin)
        pinLockoutUntil = pinManager.lockoutUntil
        guard result == .verified else { return result }
        _ = pinManager.clearPIN()
        pinLockoutUntil = nil
        var next = settings
        next.kidsLock.enabled = false
        next.updatedAt = Date().timeIntervalSince1970
        settings = next
        persist(next)
        return .verified
    }

    public func removeKidsLockPIN(verifyingCurrentPIN pin: String) -> Bool {
        attemptRemoveKidsLockPIN(verifyingCurrentPIN: pin) == .verified
    }

    public func syncNow() {
        guard iCloud != nil else { return }
        persist(settings)
        reloadFromStorage()
        lastSyncedAt = Date()
    }

    public var protectionStatus: ProtectionStatus {
        ProtectionStatus(extensionState: safariExtensionState, globalEnabled: settings.globalEnabled, kidsLocked: isKidsLocked)
    }

    public func refreshSafariExtensionState() {
        #if DEBUG
        // Debug builds only: stand in for Safari's answer so the guide's own state logic can be
        // driven without switching the real extension on. A Release build has no such switch.
        if let fake = FakeSafariQuery(arguments: ProcessInfo.processInfo.arguments) {
            applySafariExtensionQuery(fake.answer)
            return
        }
        #endif
        #if os(macOS)
        Self.fetchSafariExtensionEnabled(identifier: SaneBarSharedStorage.extensionBundleID) { [weak self] isEnabled in
            Task { @MainActor [weak self] in
                self?.applySafariExtensionQuery(isEnabled)
            }
        }
        #elseif os(iOS)
        // iOS 26.2 and later can report the extension's switch. Earlier systems cannot, so the
        // screens fall back to asking the person.
        if #available(iOS 26.2, *) {
            Self.fetchSafariExtensionEnabledOnIOS(identifier: SaneBarSharedStorage.extensionBundleID) { [weak self] isEnabled in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let isEnabled {
                        self.safariExtensionState = isEnabled ? .enabled : .disabled
                    } else {
                        self.safariExtensionState = .unknown
                    }
                }
            }
        } else {
            safariExtensionState = .unknown
        }
        #else
        safariExtensionState = .unknown
        #endif
    }

    /// Takes Safari's answer (nil when it could not give one) and settles the extension state.
    func applySafariExtensionQuery(_ isEnabled: Bool?, now: Date = Date()) {
        // Safari says off: an older report from the extension no longer counts.
        if isEnabled == false, let file = extensionReportFile {
            try? FileManager.default.removeItem(at: file)
        }
        let reportedAt = extensionReportFile
            .flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
        let fresh = reportedAt.map { now.timeIntervalSince($0) < SaneBarSharedStorage.extensionReportLifetime } ?? false
        safariExtensionState = SaneBarSharedStorage.resolveExtensionState(
            queried: isEnabled, reportedFresh: fresh, previous: safariExtensionState
        )
    }

    #if os(iOS)
    @available(iOS 26.2, *)
    private nonisolated static func fetchSafariExtensionEnabledOnIOS(
        identifier: String,
        completion: @escaping @Sendable (Bool?) -> Void
    ) {
        SFSafariExtensionManager.getStateOfExtension(withIdentifier: identifier) { state, _ in
            completion(state?.isEnabled)
        }
    }
    #endif

    public func openSafariExtensionPreferences() {
        #if os(macOS)
        Self.openSafariPreferencesNonisolated(identifier: SaneBarSharedStorage.extensionBundleID)
        #endif
    }

    private func persist(_ next: SaneBarSettings) {
        SaneBarSharedStorage.save(next, to: defaults, iCloud: iCloud, fileURL: settingsFile)
        if iCloud != nil { lastSyncedAt = Date() }
        notifyExtension(of: next)
    }

    private func notifyExtension(of next: SaneBarSettings) {
        #if os(macOS)
        Self.dispatchSettingsNonisolated(
            identifier: SaneBarSharedStorage.extensionBundleID,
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
