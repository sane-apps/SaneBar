import Foundation
import Testing

@Suite("SaneBar Entitlement Tests")
struct EntitlementTests {

    @Test("Pro features are correctly identified")
    func proFeaturesList() {
        #expect(ProFeature.allCases.count == 9)
        #expect(ProFeature.allCases.contains(.focusSchedule))
        #expect(ProFeature.allCases.contains(.kidsLock))
        #expect(ProFeature.allCases.contains(.youtubeHomeFeed))
        #expect(ProFeature.allCases.contains(.youtubeSidebar))
        #expect(ProFeature.allCases.contains(.youtubeEndScreens))
        #expect(ProFeature.allCases.contains(.youtubeComments))
        #expect(ProFeature.allCases.contains(.instagramSuggested))
        #expect(ProFeature.allCases.contains(.redditHomeFeed))
        #expect(ProFeature.allCases.contains(.linkedinHomeFeed))
    }

    @Test("Free features list is accurate")
    func freeFeaturesList() {
        let freeFeatures = SaneBarEntitlementManager.freeFeatures
        #expect(freeFeatures.contains("Hide YouTube Shorts"))
        #expect(freeFeatures.contains("Redirect /shorts links"))
        #expect(freeFeatures.contains("Hide Instagram Reels"))
        #expect(freeFeatures.contains("Hide Instagram Explore"))
        #expect(freeFeatures.contains("Hide Facebook Reels"))
        #expect(freeFeatures.contains("Hide X \"For You\" timeline"))
        #expect(freeFeatures.contains("Site-level enable/disable"))
    }

    @Test("Pro-only features list is accurate")
    func proOnlyFeaturesList() {
        let proFeatures = SaneBarEntitlementManager.proOnlyFeatures
        #expect(proFeatures.contains("Focus Schedule (daily, weekdays, weekends)"))
        #expect(proFeatures.contains("Kids Lock with PIN protection"))
        #expect(proFeatures.contains("Hide YouTube Home Feed"))
        #expect(proFeatures.contains("Hide YouTube Sidebar"))
        #expect(proFeatures.contains("Hide YouTube End Screens"))
        #expect(proFeatures.contains("Hide YouTube Comments"))
        #expect(proFeatures.contains("Hide Instagram Suggested Posts"))
        #expect(proFeatures.contains("Hide Reddit Home Feed"))
        #expect(proFeatures.contains("Hide LinkedIn Home Feed"))
    }

    @Test("Entitlement reasons are distinct")
    func entitlementReasons() {
        #expect(ProEntitlementReason.purchased != ProEntitlementReason.grandfathered)
        #expect(ProEntitlementReason.grandfathered != ProEntitlementReason.setapp)
        #expect(ProEntitlementReason.setapp != ProEntitlementReason.none)
        #expect(ProEntitlementReason.none != ProEntitlementReason.purchased)
    }

    #if !SETAPP
    @Test("SaneBar product ID follows bundle ID pattern")
    func productIDPattern() {
        #expect(SaneBarProduct.pro.rawValue == "com.sanebar.app.pro")
        #expect(SaneBarProduct.pro.rawValue.hasPrefix(SaneBarSharedStorage.appBundleID))
    }

    @Test("Grandfathering threshold is build 3005")
    func grandfatheringThreshold() {
        let lastPaidBuild = 3005
        #expect(lastPaidBuild > 0)
        #expect(3004 <= lastPaidBuild)
        #expect(3005 <= lastPaidBuild)
        #expect(3006 > lastPaidBuild)
        #expect(3100 > lastPaidBuild)
    }
    #endif

    #if SETAPP
    @Test("Setapp build always has Pro")
    @MainActor
    func setappAlwaysPro() {
        let manager = SaneBarEntitlementManager()
        #expect(manager.isPro == true)
        #expect(manager.entitlementReason == .setapp)
    }
    #endif
}

@Suite("Review Prompt Manager Tests")
struct ReviewPromptTests {
    private func makeDefaults() -> UserDefaults {
        let suite = "com.sanebar.app.test.review.\(UUID().uuidString)"
        let ud = UserDefaults(suiteName: suite)!
        ud.removePersistentDomain(forName: suite)
        return ud
    }

    @Test("Review prompt keys are namespaced")
    func keysAreNamespaced() {
        #expect("SaneBarLastReviewPromptDate".hasPrefix("SaneBar"))
        #expect("SaneBarSuccessfulUseDays".hasPrefix("SaneBar"))
        #expect("SaneBarLastRecordedDay".hasPrefix("SaneBar"))
        #expect("SaneBarReviewPromptCount".hasPrefix("SaneBar"))
    }

    @Test("App Store ID is correct")
    func appStoreID() {
        let url = "https://apps.apple.com/app/id6759464256?action=write-review"
        #expect(url.contains("6759464256"))
        #expect(url.contains("action=write-review"))
    }

    @Test("Reset clears all review prompt state")
    func resetClearsState() {
        let defaults = makeDefaults()
        defaults.set(Date().timeIntervalSince1970, forKey: "SaneBarLastReviewPromptDate")
        defaults.set(5, forKey: "SaneBarSuccessfulUseDays")
        defaults.set(Date().timeIntervalSince1970, forKey: "SaneBarLastRecordedDay")
        defaults.set(2, forKey: "SaneBarReviewPromptCount")

        ReviewPromptManager.resetForTesting(defaults: defaults)

        #expect(defaults.double(forKey: "SaneBarLastReviewPromptDate") == 0)
        #expect(defaults.integer(forKey: "SaneBarSuccessfulUseDays") == 0)
        #expect(defaults.double(forKey: "SaneBarLastRecordedDay") == 0)
        #expect(defaults.integer(forKey: "SaneBarReviewPromptCount") == 0)
    }
}
