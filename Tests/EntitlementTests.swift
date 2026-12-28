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
    @MainActor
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
    @MainActor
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
    @Test("SaneBar Pro matches the App Store ID and local StoreKit catalog")
    func proProductID() throws {
        #expect(SaneBarProduct.pro.rawValue == "com.sanebar.app.pro")
        #expect(SaneBarProduct.pro.rawValue.hasPrefix(SaneBarSharedStorage.appBundleID))

        struct Catalog: Decodable {
            struct Product: Decodable { let productID: String }
            let products: [Product]
        }

        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("SaneBar/SaneBarProducts.storekit")
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
        #expect(catalog.products.map(\.productID) == SaneBarProduct.allCases.map(\.rawValue))
    }

    @Test("Original paid versions use marketing versions on Mac and build numbers on iOS")
    func paidVersions() {
        #expect(PaidVersion.mac.includes("3.0") == true)
        #expect(PaidVersion.mac.includes("3.0.1") == true)
        #expect(PaidVersion.mac.includes("3.0.10") == false)
        #expect(PaidVersion.mac.includes("3.1") == false)
        #expect(PaidVersion.mac.includes("") == nil)
        #expect(PaidVersion.mac.includes("3..1") == nil)
        #expect(PaidVersion.iOS.includes("3005") == true)
        #expect(PaidVersion.iOS.includes("3006") == false)
        #expect(PaidVersion.iOS.includes("3.0.1") == nil)
    }

    @Test("New Mac and iOS downloads do not qualify as earlier paid purchases")
    func newDownloadsStartInBasic() throws {
        let bundle = Bundle(for: SaneBarEntitlementManager.self)
        let version = try #require(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let build = try #require(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        #expect(PaidVersion.mac.includes(version) == false)
        #expect(PaidVersion.iOS.includes(build) == false)
    }

    @Test("An inconclusive refresh preserves access until StoreKit supplies a decision")
    func refresh() {
        #expect(ProEntitlementReason.resolve(previous: .purchased, paid: nil, purchased: nil) == .purchased)
        #expect(ProEntitlementReason.resolve(previous: .grandfathered, paid: nil, purchased: false) == .grandfathered)
        #expect(ProEntitlementReason.resolve(previous: .purchased, paid: nil, purchased: false) == .none)
        #expect(ProEntitlementReason.resolve(previous: .none, paid: false, purchased: true) == .purchased)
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

#if !SETAPP
@MainActor
struct ReviewPromptTests {
    @Test("Count distinct successful days and allow three requests in a rolling year")
    func rateLimit() throws {
        let suite = "SaneBar.review.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var requests: [Int] = []
        for day in [0, 0, 1, 2, 3, 91, 92, 182, 272, 366, 367] {
            ReviewPromptManager.recordSuccessfulUse(defaults: defaults, now: start.addingTimeInterval(Double(day) * 86400)) {
                requests.append(day)
            }
        }
        #expect(requests == [2, 92, 182, 367])
    }
}
#endif
