import Foundation
#if !SETAPP
import StoreKit
#endif

/// Manages app review prompts: rate-limited system prompt after positive moments,
/// plus a manual "Rate SaneBar" action that opens the App Store review page.
public final class ReviewPromptManager: Sendable {
    public static let shared = ReviewPromptManager()

    private static let appStoreID = "6759464256"
    private static let lastPromptDateKey = "SaneBarLastReviewPromptDate"
    private static let successfulDaysKey = "SaneBarSuccessfulUseDays"
    private static let lastRecordedDayKey = "SaneBarLastRecordedDay"
    private static let promptCountKey = "SaneBarReviewPromptCount"
    private static let daysBeforeFirstPrompt = 3
    private static let daysBetweenPrompts = 90
    private static let maxPromptsPerYear = 3

    private init() {}

    #if !SETAPP
    @MainActor
    public func recordSuccessfulUse(defaults: UserDefaults = .standard) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let todayInterval = today.timeIntervalSince1970

        let lastRecordedInterval = defaults.double(forKey: Self.lastRecordedDayKey)
        let lastRecordedDay = Date(timeIntervalSince1970: lastRecordedInterval)

        guard !calendar.isDate(today, inSameDayAs: lastRecordedDay) else { return }

        defaults.set(todayInterval, forKey: Self.lastRecordedDayKey)
        let successfulDays = defaults.integer(forKey: Self.successfulDaysKey) + 1
        defaults.set(successfulDays, forKey: Self.successfulDaysKey)

        if shouldPromptForReview(successfulDays: successfulDays, defaults: defaults) {
            requestReview()
            defaults.set(Date().timeIntervalSince1970, forKey: Self.lastPromptDateKey)
            defaults.set(defaults.integer(forKey: Self.promptCountKey) + 1, forKey: Self.promptCountKey)
        }
    }

    private func shouldPromptForReview(successfulDays: Int, defaults: UserDefaults) -> Bool {
        guard successfulDays >= Self.daysBeforeFirstPrompt else { return false }

        let promptCount = defaults.integer(forKey: Self.promptCountKey)
        guard promptCount < Self.maxPromptsPerYear else { return false }

        let lastPromptInterval = defaults.double(forKey: Self.lastPromptDateKey)
        if lastPromptInterval > 0 {
            let lastPrompt = Date(timeIntervalSince1970: lastPromptInterval)
            let daysSinceLastPrompt = Calendar.current.dateComponents([.day], from: lastPrompt, to: Date()).day ?? 0
            guard daysSinceLastPrompt >= Self.daysBetweenPrompts else { return false }
        }

        return true
    }

    @MainActor
    private func requestReview() {
        #if os(macOS)
        if let scene = NSApplication.shared.keyWindow?.windowScene {
            AppStore.requestReview(in: scene)
        }
        #elseif os(iOS)
        if let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) {
            AppStore.requestReview(in: scene)
        }
        #endif
    }
    #else
    @MainActor
    public func recordSuccessfulUse(defaults: UserDefaults = .standard) {}
    #endif

    public func openAppStoreReviewPage() {
        guard let url = URL(string: "https://apps.apple.com/app/id\(Self.appStoreID)?action=write-review") else { return }
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #elseif os(iOS)
        UIApplication.shared.open(url)
        #endif
    }

    public static func resetForTesting(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: lastPromptDateKey)
        defaults.removeObject(forKey: successfulDaysKey)
        defaults.removeObject(forKey: lastRecordedDayKey)
        defaults.removeObject(forKey: promptCountKey)
    }
}

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif
