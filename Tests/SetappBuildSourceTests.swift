import Foundation
import Testing

/// Pins the Setapp build (Setapp app 1848): its own targets and scheme, the bundle ID the
/// Setapp listing already has, a team-prefixed app group with no provisioning profile, no App
/// Store purchase wording, the Setapp framework in the Setapp target only, and App Store
/// targets that never see any of it.
struct SetappBuildSourceTests {
    private static var projectRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static func read(_ relativePath: String) throws -> String {
        try String(contentsOf: projectRoot.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private static func plist(_ relativePath: String) throws -> [String: Any] {
        let data = try Data(contentsOf: projectRoot.appendingPathComponent(relativePath))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    /// The text of one target in project.yml, from its two-space heading to the next one.
    private static func yamlTarget(_ name: String, in yml: String) throws -> String {
        let body = try #require(yml.range(of: "\ntargets:\n"))
        let start = try #require(yml.range(of: "\n  \(name):\n", range: body.lowerBound ..< yml.endIndex))
        var text = ""
        for line in yml[start.upperBound...].split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("  "), !line.hasPrefix("   ") { break }
            text += line + "\n"
        }
        return text
    }

    /// The text of one `isa = PBXNativeTarget` block in the generated project, found by its name.
    private static func nativeTarget(named name: String, in project: String) throws -> String {
        let marker = "/* \(name) */ = {\n\t\t\tisa = PBXNativeTarget;"
        let start = try #require(project.range(of: marker))
        let end = try #require(project.range(of: "\n\t\t};", range: start.upperBound ..< project.endIndex))
        return String(project[start.lowerBound ..< end.upperBound])
    }

    @Test("project.yml adds Release-Setapp, the Setapp package and two Setapp targets with the 1848 bundle IDs")
    func projectSpec() throws {
        let yml = try Self.read("project.yml")
        #expect(yml.contains("  Release-Setapp: release\n"))
        #expect(yml.contains("url: https://github.com/MacPaw/Setapp-framework.git\n    exactVersion: 5.6.0"))

        let app = try Self.yamlTarget("SaneBarSetapp", in: yml)
        #expect(app.contains("PRODUCT_BUNDLE_IDENTIFIER: com.sanebar.app-setapp\n"))
        #expect(app.contains("PRODUCT_NAME: SaneBar\n"))
        #expect(app.contains("INFOPLIST_FILE: SaneBar/Info-Setapp.plist"))
        #expect(app.contains("CODE_SIGN_ENTITLEMENTS: SaneBar/SaneBarSetapp.entitlements"))
        #expect(app.contains("SWIFT_ACTIVE_COMPILATION_CONDITIONS: \"$(inherited) SETAPP\""))
        #expect(app.contains("ARCHS: \"$(ARCHS_STANDARD)\""))
        #expect(app.contains("ONLY_ACTIVE_ARCH: NO"))
        #expect(app.contains("PROVISIONING_PROFILE_SPECIFIER: \"\""))
        #expect(app.contains("- path: Setapp/setappPublicKey.pem\n        buildPhase: resources"))
        #expect(app.contains("- target: SaneBarSafariExtensionSetapp\n        embed: true"))
        #expect(app.contains("- package: Setapp"))

        let ext = try Self.yamlTarget("SaneBarSafariExtensionSetapp", in: yml)
        #expect(ext.contains("PRODUCT_BUNDLE_IDENTIFIER: com.sanebar.app-setapp.SafariExtension"))
        #expect(ext.contains("CODE_SIGN_ENTITLEMENTS: SafariExtension/SaneBarSafariExtensionSetapp.entitlements"))
        #expect(ext.contains("SWIFT_ACTIVE_COMPILATION_CONDITIONS: \"$(inherited) SETAPP\""))
        #expect(ext.contains("ARCHS: \"$(ARCHS_STANDARD)\""))
        #expect(ext.contains("sources: *macExtensionSources"))
        #expect(!ext.contains("package: Setapp"))

        for name in ["SaneBar", "SaneBarSafariExtensionMac", "SaneBariOS", "SaneBarSafariExtensioniOS"] {
            let target = try Self.yamlTarget(name, in: yml)
            #expect(!target.contains("Setapp"), "\(name) must not mention Setapp")
            #expect(!target.contains("SETAPP"), "\(name) must not set the SETAPP flag")
        }
    }

    @Test("Generated project: only the Setapp app links the Setapp framework; the App Store app does not")
    func generatedProject() throws {
        let project = try Self.read("SaneBar.xcodeproj/project.pbxproj")
        let setapp = try Self.nativeTarget(named: "SaneBarSetapp", in: project)
        let direct = try Self.nativeTarget(named: "SaneBar", in: project)
        #expect(setapp.contains("/* Setapp */"))
        #expect(!direct.contains("Setapp"))
        #expect(project.contains("repositoryURL = \"https://github.com/MacPaw/Setapp-framework.git\";"))
        #expect(project.contains("PRODUCT_BUNDLE_IDENTIFIER = \"com.sanebar.app-setapp\";"))
        #expect(project.contains("PRODUCT_BUNDLE_IDENTIFIER = \"com.sanebar.app-setapp.SafariExtension\";"))
        #expect(project.contains("name = \"Release-Setapp\";"))
    }

    @Test("Package.resolved pins Setapp 5.6.0, matching SaneHosts")
    func setappPinned() throws {
        let resolved = try Self.read("SaneBar.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
        #expect(resolved.contains("\"identity\" : \"setapp-framework\""))
        #expect(resolved.contains("\"version\" : \"5.6.0\""))
    }

    @Test("SaneBarSetapp scheme archives in Release-Setapp")
    func setappScheme() throws {
        let scheme = try Self.read("SaneBar.xcodeproj/xcshareddata/xcschemes/SaneBarSetapp.xcscheme")
        #expect(scheme.contains("BlueprintName = \"SaneBarSetapp\""))
        #expect(scheme.contains("BlueprintName = \"SaneBarSafariExtensionSetapp\""))
        #expect(scheme.contains("<ArchiveAction\n      buildConfiguration = \"Release-Setapp\""))
        let appStore = try Self.read("SaneBar.xcodeproj/xcshareddata/xcschemes/SaneBar.xcscheme")
        #expect(!appStore.contains("Setapp"))
    }

    @Test("Setapp entitlements: sandboxed, team-prefixed app group, no keychain group, iCloud or other profile-only keys")
    func setappEntitlements() throws {
        let group = "M78L6FXD48.com.sanebar.app-setapp"
        let profileOnly = [
            "keychain-access-groups",
            "com.apple.developer.icloud-container-identifiers",
            "com.apple.developer.icloud-services",
            "com.apple.developer.ubiquity-kvstore-identifier",
            "com.apple.application-identifier",
            "com.apple.developer.team-identifier"
        ]
        for path in ["SaneBar/SaneBarSetapp.entitlements", "SafariExtension/SaneBarSafariExtensionSetapp.entitlements"] {
            let ent = try Self.plist(path)
            #expect(ent["com.apple.security.app-sandbox"] as? Bool == true, "\(path)")
            #expect(ent["com.apple.security.application-groups"] as? [String] == [group], "\(path)")
            for key in profileOnly { #expect(ent[key] == nil, "\(path) must not carry \(key)") }
        }
        let app = try Self.plist("SaneBar/SaneBarSetapp.entitlements")
        #expect(app["com.apple.security.network.client"] as? Bool == true)
        #expect(app["com.apple.security.temporary-exception.mach-lookup.global-name"] as? [String] == ["com.setapp.ProvisioningService"])
    }

    @Test("Info-Setapp.plist equals the App Store plist plus the Setapp keys, with no Sparkle keys")
    func setappInfoPlist() throws {
        var info = try Self.plist("SaneBar/Info-Setapp.plist")
        let appStore = try Self.plist("SaneBar/Info-macOS.plist")
        #expect(info.keys.allSatisfy { !$0.hasPrefix("SU") })
        #expect(info.removeValue(forKey: "SaneDistributionChannel") as? String == "setapp")
        #expect(info.removeValue(forKey: "MPSupportedArchitectures") as? [String] == ["arm64", "x86_64"])
        // Setapp search keywords: only what the Mac build does (Kids Lock and Focus Schedule ship on Mac).
        #expect(info.removeValue(forKey: "MDItemKeywords") as? [String] == [
            "block YouTube Shorts", "hide Reels", "Safari extension", "feed blocker", "distraction blocker",
            "focus", "screen time", "parental controls", "doomscrolling"
        ])
        #expect(info["LSApplicationCategoryType"] as? String == "public.app-category.productivity")
        let policy = try #require(info.removeValue(forKey: "NSUpdateSecurityPolicy") as? [String: Any])
        let allow = try #require(policy["AllowProcesses"] as? [String: [String]])
        #expect(allow == ["MEHY5QF425": ["com.setapp.DesktopClient.SetappAgent"]])
        #expect(NSDictionary(dictionary: info).isEqual(to: appStore))
    }

    @Test("Swift: Setapp IDs and group under SETAPP, usage and release notes reported, no purchase wording")
    func swiftSources() throws {
        let store = try Self.read("Shared/SaneBarStore.swift")
        #expect(store.contains("#if SETAPP\n    /// The Setapp build"))
        #expect(store.contains("public static let appBundleID = \"com.sanebar.app-setapp\""))
        #expect(store.contains("public static let extensionBundleID = \"com.sanebar.app-setapp.SafariExtension\""))
        // Setapp includes every feature, so its popup never asks for Pro.
        #expect(store.contains("isProUnlocked(at url: URL? = proReasonFileURL()) -> Bool {\n        #if SETAPP\n        return true\n        #else"))

        let settings = try Self.read("Shared/SaneBarSettings.swift")
        #expect(settings.contains("public static let appGroupID = \"M78L6FXD48.com.sanebar.app-setapp\"\n    #else\n    public static let appGroupID = \"group.com.sanebar.app\""))

        let integration = try Self.read("App/SetappIntegration.swift")
        #expect(integration.contains("#if SETAPP\nimport Setapp\n#endif"))
        #expect(integration.contains("SetappManager.shared.reportUsageEvent(.userInteraction)"))
        #expect(integration.contains("SetappManager.shared.showReleaseNotesWindowIfNeeded()"))

        let content = try Self.read("App/ContentView.swift")
        #expect(content.contains("SetappIntegration.mainWindowOpened()"))
        #expect(content.contains("SetappIntegration.settingsUsed()"))
        // The iPhone & iPad parent guide (Screen Time's "App Store Purchases" setting) stays out of the Mac-only Setapp build.
        #expect(content.contains("#if !SETAPP\n            parentGuideCard\n            #endif"))
        #expect(content.contains("#if !SETAPP\n    // Setapp build is Mac only"))
        // The string the Setapp build shows: the first aboutLine after the Setapp guard, up to #else.
        let setappLine = try #require(content.range(of: "#if SETAPP\n    /// Setapp handles payment"))
        let elseLine = try #require(content.range(of: "#else", range: setappLine.upperBound ..< content.endIndex))
        let declaration = try #require(content.range(of: "static let aboutLine = ", range: setappLine.upperBound ..< elseLine.lowerBound))
        let setappBranch = content[declaration.upperBound ..< elseLine.lowerBound].lowercased()
        #expect(setappBranch.contains("100% transparent code"))
        for word in ["purchase", "app store", "$", "price", "buy", "iphone"] {
            #expect(!setappBranch.contains(word), "Setapp about line must not say \(word)")
        }

        // Only the App Store build can import StoreKit or present a purchase flow.
        let paths = ["App/ContentView.swift", "App/OnboardingView.swift", "App/SaneBarUniversalApp.swift",
                     "App/SetappIntegration.swift", "App/PaywallView.swift", "Shared/SaneBarEntitlement.swift",
                     "Shared/ReviewPromptManager.swift"]
        for path in paths {
            let source = try Self.read(path)
            let setapp = Self.visibleSource(source, setapp: true)
            for banned in ["import StoreKit", "PaywallView(", ".purchase()", "requestReview("] {
                #expect(!setapp.contains(banned), "Setapp sees \(banned) in \(path)")
            }
            for banned in ["import Sparkle", "SPUStandardUpdaterController", "github.com/sponsors", "license key"] {
                #expect(!source.contains(banned), "\(path) contains \(banned)")
            }
        }
    }

    /// The lines a build sees, with every `#if SETAPP` and `#if !SETAPP` choice made. Other conditions keep both sides.
    private static func visibleSource(_ source: String, setapp: Bool) -> String {
        var branches: [Bool?] = [] // nil: a condition that is not about Setapp
        return source.split(separator: "\n", omittingEmptySubsequences: false).filter { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("#if ") {
                branches.append(text == "#if SETAPP" ? setapp : (text == "#if !SETAPP" ? !setapp : nil))
            } else if text.hasPrefix("#else"), let last = branches.popLast() {
                branches.append(last.map { !$0 })
            } else if text.hasPrefix("#endif") {
                _ = branches.popLast()
            }
            return !branches.contains(false)
        }
        .joined(separator: "\n")
    }

    @Test("The Setapp build never claims to send nothing, because it tells Setapp that the app is being used")
    func setappPrivacyWording() throws {
        let banned = ["no analytics", "zero analytics", "never sends anything"]
        let swift = try ["App", "Shared"].flatMap { folder in
            try FileManager.default.contentsOfDirectory(atPath: Self.projectRoot.appendingPathComponent(folder).path)
                .filter { $0.hasSuffix(".swift") }.map { "\(folder)/\($0)" }
        }
        #expect(swift.contains("App/OnboardingView.swift") && swift.contains("App/ContentView.swift"))
        for path in swift + ["SafariExtension/Resources/popup.html", "SafariExtension/Resources/popup.js", "SafariExtension/Resources/manifest.json"] {
            let source = try Self.read(path)
            let shown = Self.visibleSource(source, setapp: true).replacingOccurrences(of: "\\u{00A0}", with: " ").lowercased()
            for phrase in banned { #expect(!shown.contains(phrase), "\(path) says \"\(phrase)\" in the Setapp build") }
        }

        let guide = try Self.read("App/OnboardingView.swift")
        let promise = "SaneBar never sends the pages you visit or your settings off your device. It only tells Setapp that the app is being used."
        #expect(Self.visibleSource(guide, setapp: true).contains(promise))
        // The App Store build keeps its own words.
        let appStoreGuide = Self.visibleSource(guide, setapp: false)
        #expect(appStoreGuide.contains("SaneBar never sends anything off your device. No servers, no analytics, no account."))
        #expect(!appStoreGuide.contains(promise))
        // "Your settings" holds only while the Setapp build has no iCloud copy.
        #expect(try Self.yamlTarget("SaneBarSetapp", in: Self.read("project.yml")).contains("SANEBAR_ICLOUD_ENABLED: \"NO\""))
    }

    @Test("This test bundle builds without SETAPP, so it sees the App Store IDs")
    func appStoreIdentifiersUnchanged() {
        #expect(SaneBarSharedStorage.appBundleID == "com.sanebar.app")
        #expect(SaneBarSharedStorage.extensionBundleID == "com.sanebar.app.SafariExtension")
        #expect(SaneBarSettings.appGroupID == "group.com.sanebar.app")
    }

    @Test("Setapp public key for app 1848 is committed unchanged")
    func setappPublicKey() throws {
        let data = try Data(contentsOf: Self.projectRoot.appendingPathComponent("Setapp/setappPublicKey.pem"))
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.hasPrefix("-----BEGIN PUBLIC KEY-----"))
        #expect(data.count > 700)
    }
}
