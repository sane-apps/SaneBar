import Foundation
#if !SETAPP
import StoreKit
#endif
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

    @Test("A Mac marketing version and an iPhone build number both prove an earlier paid purchase on any device")
    func paidVersions() {
        for boughtOnMac in [nil, true, false] as [Bool?] {
            for paid in ["3.0", "3.0.1", "3005"] {
                #expect(PaidVersion.includes(paid, boughtOnMac: boughtOnMac, environment: .production) == true, "\(paid)")
            }
            for unreadable in ["", "0", "3..1", "3.0.1.1", "3.0b"] {
                #expect(PaidVersion.includes(unreadable, boughtOnMac: boughtOnMac, environment: .production) == nil, "\(unreadable)")
            }
        }
    }

    @Test("A later version rules out a paid purchase only in the form of the platform it was bought on")
    func laterVersions() {
        for version in ["3.0.2", "3.0.10", "3.1"] {
            #expect(PaidVersion.includes(version, boughtOnMac: true, environment: .production) == false, "\(version)")
            #expect(PaidVersion.includes(version, boughtOnMac: false, environment: .production) == nil, "\(version)")
        }
        for build in ["3006", "3007"] {
            #expect(PaidVersion.includes(build, boughtOnMac: false, environment: .production) == false)
            #expect(PaidVersion.includes(build, boughtOnMac: true, environment: .production) == nil)
        }
        // Older systems do not say where the app was bought, so either form decides.
        for version in ["3.0.2", "3006", "3007"] {
            #expect(PaidVersion.includes(version, boughtOnMac: nil, environment: .production) == false, "\(version)")
        }
    }

    @Test("A saved purchase is dropped once StoreKit verifies another Apple Account, and kept while it cannot tell")
    func accountChange() {
        // The new account is verified as Basic, or cannot be placed: the old account's purchase goes either way.
        for paid in [false, nil] as [Bool?] {
            for saved in [ProEntitlementReason.purchased, .grandfathered] {
                #expect(ProEntitlementReason.resolve(previous: saved, savedFor: "A", account: "B", paid: paid, purchased: nil) == .none)
            }
        }
        #expect(ProEntitlementReason.resolve(previous: .purchased, savedFor: "A", account: "B", paid: false, purchased: true) == .purchased)
        #expect(ProEntitlementReason.resolve(previous: .purchased, savedFor: "A", account: "B", paid: true, purchased: nil) == .grandfathered)

        // Same account, no verified account, or none saved yet: a missing purchase record proves nothing.
        #expect(ProEntitlementReason.resolve(previous: .purchased, savedFor: "A", account: "A", paid: false, purchased: nil) == .purchased)
        #expect(ProEntitlementReason.resolve(previous: .purchased, savedFor: "A", account: nil, paid: nil, purchased: nil) == .purchased)
        #expect(ProEntitlementReason.resolve(previous: .purchased, savedFor: nil, account: "A", paid: false, purchased: nil) == .purchased)
    }

    @Test("Sandbox and Xcode never count as an earlier paid purchase, so App Review sees the paywall")
    func testEnvironmentsStartInBasic() {
        for environment in [AppStore.Environment.sandbox, .xcode] {
            #expect(PaidVersion.includes("1.0", boughtOnMac: nil, environment: environment) == false)
        }
    }

    @Test("The saved answer survives an offline relaunch, and a refund replaces it for the app and the popup")
    func savedAnswer() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sanebar-pro-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(SaneBarSharedStorage.savedProReason(at: file) == nil)
        #expect(!SaneBarSharedStorage.isProUnlocked(at: file))

        for paid in [ProEntitlementReason.purchased, .grandfathered] {
            SaneBarSharedStorage.saveProReason(paid.rawValue, to: file)
            #expect(SaneBarSharedStorage.isProUnlocked(at: file))
            let saved = try #require(SaneBarSharedStorage.savedProReason(at: file))
            let relaunched = try #require(ProEntitlementReason(rawValue: saved))
            #expect(ProEntitlementReason.resolve(previous: relaunched, paid: nil, purchased: nil) == paid)
        }

        let refunded = ProEntitlementReason.resolve(previous: .purchased, paid: false, purchased: false)
        SaneBarSharedStorage.saveProReason(refunded.rawValue, to: file)
        #expect(!SaneBarSharedStorage.isProUnlocked(at: file))
    }

    @Test("New Mac and iOS downloads do not qualify as earlier paid purchases")
    func newDownloadsStartInBasic() throws {
        let bundle = Bundle(for: SaneBarEntitlementManager.self)
        let version = try #require(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let build = try #require(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        #expect(PaidVersion.includes(version, boughtOnMac: true, environment: .production) == false)
        #expect(PaidVersion.includes(build, boughtOnMac: false, environment: .production) == false)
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
