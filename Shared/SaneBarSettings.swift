import Foundation

public enum FocusScheduleMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case always
    case daily
    case weekdays
    case weekends

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .always: return "Always On"
        case .daily: return "Daily"
        case .weekdays: return "Weekdays"
        case .weekends: return "Weekends"
        }
    }
}

public struct KidsLockSettings: Codable, Equatable, Sendable {
    public var enabled: Bool

    public init(enabled: Bool = false) {
        self.enabled = enabled
    }
}

public struct FocusSchedule: Codable, Equatable, Sendable {
    public var mode: FocusScheduleMode
    public var startHour: Int
    public var startMinute: Int
    public var endHour: Int
    public var endMinute: Int

    public init(
        mode: FocusScheduleMode = .always,
        startHour: Int = 8,
        startMinute: Int = 0,
        endHour: Int = 18,
        endMinute: Int = 0
    ) {
        self.mode = mode
        self.startHour = max(0, min(23, startHour))
        self.startMinute = max(0, min(59, startMinute))
        self.endHour = max(0, min(23, endHour))
        self.endMinute = max(0, min(59, endMinute))
    }

    /// Mirrors SafariExtension/Resources/lib/engine.js `isFocusScheduleActive`.
    public func isActive(at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        if mode == .always { return true }

        // Calendar weekday: 1 = Sunday, 2 = Monday ... 7 = Saturday
        let weekday = calendar.component(.weekday, from: date)
        let isWeekend = (weekday == 1 || weekday == 7)
        if mode == .weekdays && isWeekend { return false }
        if mode == .weekends && !isWeekend { return false }

        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let nowMins = hour * 60 + minute
        let startMins = startHour * 60 + startMinute
        let endMins = endHour * 60 + endMinute

        if startMins == endMins { return true }
        if startMins < endMins {
            return nowMins >= startMins && nowMins < endMins
        }
        // Overnight wrap (e.g. 21:00 -> 07:00)
        return nowMins >= startMins || nowMins < endMins
    }

    public var humanSummary: String {
        switch mode {
        case .always:
            return "Barring distractions 24/7"
        case .daily:
            return "Every day, \(Self.formatTime(startHour, startMinute)) to \(Self.formatTime(endHour, endMinute))"
        case .weekdays:
            return "Mon-Fri, \(Self.formatTime(startHour, startMinute)) to \(Self.formatTime(endHour, endMinute))"
        case .weekends:
            return "Sat-Sun, \(Self.formatTime(startHour, startMinute)) to \(Self.formatTime(endHour, endMinute))"
        }
    }

    public static func formatTime(_ hour: Int, _ minute: Int) -> String {
        let period = hour >= 12 ? "PM" : "AM"
        let displayHour = hour % 12 == 0 ? 12 : hour % 12
        return String(format: "%d:%02d %@", displayHour, minute, period)
    }
}

public struct YouTubeSiteSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var hideShorts: Bool
    public var redirectShorts: Bool
    public var hideHomeFeed: Bool
    public var hideSidebar: Bool
    public var hideEndScreens: Bool
    public var hideComments: Bool

    public init(
        enabled: Bool = true,
        hideShorts: Bool = true,
        redirectShorts: Bool = true,
        hideHomeFeed: Bool = false,
        hideSidebar: Bool = false,
        hideEndScreens: Bool = false,
        hideComments: Bool = false
    ) {
        self.enabled = enabled
        self.hideShorts = hideShorts
        self.redirectShorts = redirectShorts
        self.hideHomeFeed = hideHomeFeed
        self.hideSidebar = hideSidebar
        self.hideEndScreens = hideEndScreens
        self.hideComments = hideComments
    }

    public var activeRuleCount: Int {
        guard enabled else { return 0 }
        return [hideShorts, redirectShorts, hideHomeFeed, hideSidebar, hideEndScreens, hideComments]
            .filter { $0 }.count
    }
}

public struct InstagramSiteSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var hideReels: Bool
    public var hideExplore: Bool
    public var hideSuggested: Bool

    public init(
        enabled: Bool = true,
        hideReels: Bool = true,
        hideExplore: Bool = true,
        hideSuggested: Bool = false
    ) {
        self.enabled = enabled
        self.hideReels = hideReels
        self.hideExplore = hideExplore
        self.hideSuggested = hideSuggested
    }

    public var activeRuleCount: Int {
        guard enabled else { return 0 }
        return [hideReels, hideExplore, hideSuggested].filter { $0 }.count
    }
}

public struct FacebookSiteSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var hideReels: Bool

    public init(enabled: Bool = true, hideReels: Bool = true) {
        self.enabled = enabled
        self.hideReels = hideReels
    }

    public var activeRuleCount: Int {
        (enabled && hideReels) ? 1 : 0
    }
}

public struct XSiteSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var hideForYou: Bool

    public init(enabled: Bool = true, hideForYou: Bool = true) {
        self.enabled = enabled
        self.hideForYou = hideForYou
    }

    public var activeRuleCount: Int {
        (enabled && hideForYou) ? 1 : 0
    }
}

public struct RedditSiteSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var hideHomeFeed: Bool

    public init(enabled: Bool = true, hideHomeFeed: Bool = false) {
        self.enabled = enabled
        self.hideHomeFeed = hideHomeFeed
    }

    public var activeRuleCount: Int {
        (enabled && hideHomeFeed) ? 1 : 0
    }
}

public struct LinkedInSiteSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var hideHomeFeed: Bool

    public init(enabled: Bool = true, hideHomeFeed: Bool = false) {
        self.enabled = enabled
        self.hideHomeFeed = hideHomeFeed
    }

    public var activeRuleCount: Int {
        (enabled && hideHomeFeed) ? 1 : 0
    }
}

public struct SiteSettingsCollection: Codable, Equatable, Sendable {
    public var youtube: YouTubeSiteSettings
    public var instagram: InstagramSiteSettings
    public var facebook: FacebookSiteSettings
    public var x: XSiteSettings
    public var reddit: RedditSiteSettings
    public var linkedin: LinkedInSiteSettings

    public init(
        youtube: YouTubeSiteSettings = .init(),
        instagram: InstagramSiteSettings = .init(),
        facebook: FacebookSiteSettings = .init(),
        x: XSiteSettings = .init(),
        reddit: RedditSiteSettings = .init(),
        linkedin: LinkedInSiteSettings = .init()
    ) {
        self.youtube = youtube
        self.instagram = instagram
        self.facebook = facebook
        self.x = x
        self.reddit = reddit
        self.linkedin = linkedin
    }

    public var totalActiveRules: Int {
        youtube.activeRuleCount
            + instagram.activeRuleCount
            + facebook.activeRuleCount
            + x.activeRuleCount
            + reddit.activeRuleCount
            + linkedin.activeRuleCount
    }

    /// Whether this copy switches on a Pro rule that is off in `current`. rules.json marks the same rules for the popup.
    func turnsOnProRule(from current: SiteSettingsCollection) -> Bool {
        let proRules: [KeyPath<SiteSettingsCollection, Bool>] = [
            \.youtube.hideHomeFeed, \.youtube.hideSidebar, \.youtube.hideEndScreens, \.youtube.hideComments,
            \.instagram.hideSuggested, \.reddit.hideHomeFeed, \.linkedin.hideHomeFeed
        ]
        return proRules.contains { self[keyPath: $0] && !current[keyPath: $0] }
    }
}

public struct SaneBarSettings: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var globalEnabled: Bool
    public var kidsLock: KidsLockSettings
    public var focusSchedule: FocusSchedule
    public var sites: SiteSettingsCollection
    public var updatedAt: TimeInterval

    public static let currentSchemaVersion = 1
    public static let rulesetVersion = "2026.12.17.1"
    #if SETAPP
    /// Team-prefixed group: a Developer ID app and its extension can share it without a
    /// provisioning profile. The Setapp build never shares data with the App Store build.
    public static let appGroupID = "M78L6FXD48.com.sanebar.app-setapp"
    #else
    public static let appGroupID = "group.com.sanebar.app"
    #endif
    public static let storageKey = "sanebarSettingsJSON"

    public init(
        schemaVersion: Int = currentSchemaVersion,
        globalEnabled: Bool = true,
        kidsLock: KidsLockSettings = .init(),
        focusSchedule: FocusSchedule = .init(),
        sites: SiteSettingsCollection = .init(),
        updatedAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.schemaVersion = schemaVersion
        self.globalEnabled = globalEnabled
        self.kidsLock = kidsLock
        self.focusSchedule = focusSchedule
        self.sites = sites
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        self.globalEnabled = try c.decodeIfPresent(Bool.self, forKey: .globalEnabled) ?? true
        self.kidsLock = try c.decodeIfPresent(KidsLockSettings.self, forKey: .kidsLock) ?? .init()
        self.focusSchedule = try c.decodeIfPresent(FocusSchedule.self, forKey: .focusSchedule) ?? .init()
        self.sites = try c.decodeIfPresent(SiteSettingsCollection.self, forKey: .sites) ?? .init()
        self.updatedAt = try c.decodeIfPresent(TimeInterval.self, forKey: .updatedAt) ?? 0
    }

    public static var `default`: SaneBarSettings {
        SaneBarSettings(updatedAt: 0)
    }

    public var activeRuleCount: Int {
        guard globalEnabled else { return 0 }
        return sites.totalActiveRules
    }

    public func encodedJSONData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public func encodedDictionary() -> [String: Any] {
        guard let data = try? encodedJSONData(),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    public static func decode(from data: Data) -> SaneBarSettings? {
        try? JSONDecoder().decode(SaneBarSettings.self, from: data)
    }

    public static func decode(from dictionary: [String: Any]) -> SaneBarSettings? {
        guard JSONSerialization.isValidJSONObject(dictionary),
              let data = try? JSONSerialization.data(withJSONObject: dictionary) else {
            return nil
        }
        return decode(from: data)
    }
}
