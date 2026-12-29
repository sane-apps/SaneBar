import SwiftUI
#if !SETAPP
import StoreKit
#endif
#if os(iOS)
import UIKit
#endif

enum SaneBarTab: String, CaseIterable, Identifiable {
    case sites = "Sites"
    case kidsLock = "Kids Lock"
    case setup = "Setup"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .sites: return "slider.horizontal.3"
        case .kidsLock: return "lock.shield.fill"
        case .setup: return "safari.fill"
        }
    }
}


#if DEBUG
private enum DebugTabBridge {
    static let names: [(String, SaneBarTab)] = [
        ("com.sanebar.debug.tab.sites", .sites),
        ("com.sanebar.debug.tab.kidslock", .kidsLock),
        ("com.sanebar.debug.tab.setup", .setup),
    ]
    static let notification = Notification.Name("SaneBarDebugSwitchTab")

    static func installOnce() {
        struct Holder { nonisolated(unsafe) static var installed = false }
        guard !Holder.installed else { return }
        Holder.installed = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        for (name, _) in names {
            CFNotificationCenterAddObserver(
                center,
                nil,
                { _, _, cfName, _, _ in
                    guard let raw = cfName?.rawValue as String? else { return }
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: DebugTabBridge.notification, object: raw)
                    }
                },
                name as CFString,
                nil,
                .deliverImmediately
            )
        }
    }
}
#endif

struct ContentView: View {
    @Bindable var store: SaneBarStore
    @Bindable var entitlementManager: SaneBarEntitlementManager
    @State var selectedTab: SaneBarTab = .sites
    @State var activePINMode: PINPadMode?
    let onboardingOptions = OnboardingLaunchOptions(arguments: ProcessInfo.processInfo.arguments)
    @State var showingOnboarding: Bool
    #if !SETAPP
    @Environment(\.requestReview) private var requestReview
    @State var showingPaywall: Bool = false
    #endif
    #if os(iOS)
    @State var selectedSite: SaneBarSite = .youtube
    @State var expandedSites: Set<SaneBarSite> = []
    @State var padRemovingPIN = false
    #endif
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @Environment(\.scenePhase) var scenePhase

    init(store: SaneBarStore, entitlementManager: SaneBarEntitlementManager) {
        self.store = store
        self.entitlementManager = entitlementManager
        let options = OnboardingLaunchOptions(arguments: ProcessInfo.processInfo.arguments)
        _showingOnboarding = State(initialValue: OnboardingProgress.shouldShow(
            defaults: SaneBarSharedStorage.defaults(), options: options
        ))
    }

    var body: some View {
        rootLayout
        .background(SaneBarPalette.canvas)
        .overlay {
            if showingOnboarding {
                OnboardingView(store: store, options: onboardingOptions) { showingOnboarding = false }
                    .transition(.opacity)
            }
        }
        // Every surface uses the fixed light palette, so system controls (steppers, the iPhone tab bar)
        // must not switch to their dark look underneath it.
        .preferredColorScheme(.light)
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            #if os(iOS)
            // Coming back from Settings or Safari: pick up the extension's switch and any change made in the popup.
            store.refreshSafariExtensionState()
            store.reloadFromStorage()
            #endif
            #if SETAPP
            SetappIntegration.settingsUsed()
            #else
            // An offline launch may have missed the App Store, so ask again on every return. Not when Apple's
            // purchase or restore sheet closes: a newer check would cut short the one that flow waits for.
            if !entitlementManager.purchaseInProgress {
                Task { await entitlementManager.checkEntitlement() }
                Task { await entitlementManager.loadProducts() }
            }
            #endif
        }
        #if SETAPP
        .onChange(of: selectedTab) { _, _ in SetappIntegration.settingsUsed() }
        #endif
        .onAppear {
            #if DEBUG
            DebugTabBridge.installOnce()
            #endif
            SetappIntegration.mainWindowOpened()
            store.refreshSafariExtensionState()
            #if DEBUG
            if let requested = ProcessInfo.processInfo.environment["SANEBAR_START_TAB"],
               let tab = SaneBarTab(rawValue: requested) {
                selectedTab = tab
            }
            #endif
        }
        .sheet(item: $activePINMode) { mode in
            PINPadSheet(
                mode: mode,
                remainingPauseSeconds: { store.remainingPINPauseSeconds(at: $0) }
            ) { pin in
                handlePIN(pin, for: mode)
            }
            #if os(iOS)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            #endif
        }
        #if !SETAPP
        .onChange(of: scenePhase == .active && store.safariExtensionState == .enabled && store.settings.globalEnabled && !showingOnboarding, initial: true) { _, active in
            if active { ReviewPromptManager.recordSuccessfulUse { requestReview() } }
        }
        .sheet(isPresented: $showingPaywall) {
            PaywallView(entitlementManager: entitlementManager)
        }
        #endif
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: DebugTabBridge.notification)) { note in
            guard let raw = note.object as? String else { return }
            if let match = DebugTabBridge.names.first(where: { $0.0 == raw }) {
                selectedTab = match.1
            }
        }
        #endif
        .onOpenURL { url in
            guard url.scheme?.lowercased() == "sanebar" else { return }
            let target = (url.pathComponents.last ?? url.host ?? "").lowercased()
            switch target {
            case "sites": selectedTab = .sites
            case "kids-lock", "kidslock", "kids": selectedTab = .kidsLock
            case "setup", "safari": selectedTab = .setup
            default: break
            }
        }
        .onChange(of: store.showingUnlockPrompt) { _, shouldPrompt in
            if shouldPrompt {
                activePINMode = .unlock
                store.showingUnlockPrompt = false
            }
        }
    }

    // MARK: - One layout per device

    /// Mac: one window column. iPhone: header plus the standard bottom tab bar.
    /// iPad at full width: sidebar and detail. An iPad in a narrow Split View gets the iPhone layout.
    @ViewBuilder var rootLayout: some View {
        #if os(iOS)
        if isPad { padLayout } else { phoneLayout }
        #else
        macLayout
        #endif
    }

    var macLayout: some View {
        VStack(spacing: 0) {
            topStatusHero
            tabPickerBar
            ScrollView {
                VStack(spacing: 20) {
                    switch selectedTab {
                    case .sites:
                        sitesTab
                    case .kidsLock:
                        kidsLockTab
                    case .setup:
                        setupTab
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 20)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background(SaneBarPalette.surface)
        }
    }

    /// True only on an iPad that has room for two panes.
    var isPad: Bool {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
        #else
        return false
        #endif
    }

    /// Type size for this device: unchanged on Mac and iPhone, a fifth larger on iPad.
    func fs(_ size: CGFloat) -> CGFloat {
        isPad ? (size * 1.2).rounded() : size
    }

    var switchStyle: SaneBarSwitchStyle {
        SaneBarSwitchStyle(locked: store.isKidsLocked, scale: isPad ? 1.2 : 1)
    }

    func handlePIN(_ pin: String, for mode: PINPadMode) -> PINVerificationResult {
        switch mode {
        case .createNew:
            return store.enableKidsLock(withNewPIN: pin) ? .verified : .invalidOrNotConfigured
        case .unlock:
            return store.attemptUnlockKidsLock(withPIN: pin)
        case .removePIN:
            return store.attemptRemoveKidsLockPIN(verifyingCurrentPIN: pin)
        }
    }

    var isPro: Bool {
        entitlementManager.isPro
    }

    func requirePro(for feature: ProFeature, then action: () -> Void) {
        #if !SETAPP
        guard entitlementManager.canUseFeature(feature) else {
            showingPaywall = true
            return
        }
        #endif
        action()
    }

    func gated(_ isOn: Binding<Bool>, for feature: ProFeature?) -> Binding<Bool> {
        Binding<Bool>(
            get: { isOn.wrappedValue },
            set: { newValue in
                if newValue, let feature {
                    requirePro(for: feature) { isOn.wrappedValue = newValue }
                } else {
                    isOn.wrappedValue = newValue
                }
            }
        )
    }

    func selectSchedule(_ mode: FocusScheduleMode) {
        if mode == .always {
            _ = store.mutate { $0.focusSchedule.mode = mode }
        } else {
            requirePro(for: .focusSchedule) {
                _ = store.mutate { $0.focusSchedule.mode = mode }
            }
        }
    }

    // MARK: - Top Protective Status Bar (always clear at a glance)

    var topStatusHero: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                SaneBarLogoMark(size: 42)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        SaneBarWordmark(size: fs(20))

                        statusIndicator
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    Text(statusSubtitle)
                        .font(.system(size: fs(13), weight: .medium))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                // The switch is flexible too; without this it takes half the row and the line shrinks.
                .layoutPriority(1)

                Spacer(minLength: 6)

                Toggle(isOn: binding(\.globalEnabled)) {
                    EmptyView()
                }
                .labelsHidden()
                .toggleStyle(switchStyle)
                .accessibilityLabel("Master SaneBar Protection")
            }

            if store.safariExtensionState == .disabled {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SaneBarPalette.teal)
                    Text(ProtectionStatus.turnOnHint)
                        .font(.system(size: fs(13), weight: .medium))
                        .foregroundStyle(Color.white)
                    Spacer()
                    #if os(macOS)
                    Button("Enable in Safari") {
                        store.openSafariExtensionPreferences()
                    }
                    .font(.system(size: fs(13), weight: .bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(SaneBarPalette.teal)
                    .foregroundStyle(SaneBarPalette.navyDeep)
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                    #else
                    Button("See 3 Steps") {
                        selectedTab = .setup
                    }
                    .font(.system(size: fs(13), weight: .bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(SaneBarPalette.teal)
                    .foregroundStyle(SaneBarPalette.navyDeep)
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                    #endif
                }
                .padding(12)
                .background(Color.white.opacity(0.09))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .background(SaneBarPalette.navyGradient)
    }

    var statusIndicator: some View {
        let status = store.protectionStatus
        let isWorking = status == .active || (status == .locked && store.settings.globalEnabled)
        return HStack(spacing: 5) {
            Circle()
                .fill(isWorking ? SaneBarPalette.teal : Color.orange)
                .frame(width: 8, height: 8)
            Text(status.label)
                .font(.system(size: fs(13), weight: .bold))
                .foregroundStyle(SaneBarPalette.teal)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color.white.opacity(0.10))
        .clipShape(Capsule())
    }

    var statusSubtitle: String {
        if store.protectionStatus == .extensionOff {
            return "Nothing is barred until the Safari extension is on."
        }
        if store.protectionStatus == .checkSafari {
            return "Make sure SaneBar is on in Safari's Extensions settings."
        }
        if !store.settings.globalEnabled {
            return "All rules paused. Flip the switch to bar distractions."
        }
        let count = store.settings.activeRuleCount
        let noun = count == 1 ? "distraction" : "distractions"
        return "\(count) barred · Schedule: \(store.settings.focusSchedule.mode.title)"
    }

    // MARK: - Clean Connected Tab Picker

    var tabPickerBar: some View {
        HStack(spacing: 8) {
            ForEach(SaneBarTab.allCases) { tab in
                let active = selectedTab == tab
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.icon)
                            .font(.system(size: fs(13), weight: .semibold))
                        Text(tab.rawValue)
                            .font(.system(size: fs(14), weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(active ? SaneBarPalette.navy : Color.clear)
                    .foregroundStyle(active ? SaneBarPalette.teal : SaneBarPalette.navy)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(SaneBarPalette.canvas)
        .overlay(alignment: .bottom) {
            Rectangle().fill(SaneBarPalette.border).frame(height: 1)
        }
    }

    // MARK: - Tab 1: Sites & Focus Schedule

    var sitesTab: some View {
        VStack(spacing: 18) {
            if store.isKidsLocked {
                kidsLockedBanner
            }

            // Focus Schedule Card
            proSectionCard(title: "Focus Schedule", icon: "clock.fill", feature: .focusSchedule) {
                HStack(spacing: 6) {
                    ForEach(FocusScheduleMode.allCases) { mode in
                        let selected = store.settings.focusSchedule.mode == mode
                        Button {
                            selectSchedule(mode)
                        } label: {
                            Text(mode.title)
                                .font(.system(size: fs(13.5), weight: selected ? .bold : .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(selected ? SaneBarPalette.navy : Color.clear)
                                .foregroundStyle(selected ? SaneBarPalette.teal : SaneBarPalette.navy)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(SegmentButtonStyle())
                        .disabled(store.isKidsLocked)
                        .opacity((store.isKidsLocked || !isPro) && !selected ? 0.6 : 1)
                    }
                }
                .padding(4)
                .background(SaneBarPalette.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(SaneBarPalette.border, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                if store.settings.focusSchedule.mode != .always {
                    VStack(spacing: 8) {
                        hourStepper(
                            label: "Start",
                            hour: binding(\.focusSchedule.startHour)
                        )
                        hourStepper(
                            label: "End",
                            hour: binding(\.focusSchedule.endHour)
                        )
                    }
                    .padding(.top, 8)
                }

                Text(store.settings.focusSchedule.humanSummary)
                    .font(.system(size: fs(13)))
                    .foregroundStyle(SaneBarPalette.inkMuted)
                    .padding(.top, 4)
            }

            // YouTube
            siteSectionCard(
                title: "YouTube",
                subtitle: "Keep search, subscriptions, and full videos.",
                icon: "play.rectangle.fill",
                enabled: binding(\.sites.youtube.enabled)
            ) {
                toggleRow("Hide Shorts (shelf, tab, search)", icon: "rectangle.stack.badge.minus", isOn: binding(\.sites.youtube.hideShorts))
                rowDivider
                toggleRow("Open /shorts links in normal player", icon: "arrow.uturn.right.circle", isOn: binding(\.sites.youtube.redirectShorts))
                rowDivider
                proToggleRow("Hide Home feed", icon: "square.grid.2x2", feature: .youtubeHomeFeed, isOn: binding(\.sites.youtube.hideHomeFeed))
                rowDivider
                proToggleRow("Hide sidebar recommendations", icon: "sidebar.right", feature: .youtubeSidebar, isOn: binding(\.sites.youtube.hideSidebar))
                rowDivider
                proToggleRow("Hide end screens", icon: "rectangle.on.rectangle.slash", feature: .youtubeEndScreens, isOn: binding(\.sites.youtube.hideEndScreens))
                rowDivider
                proToggleRow("Hide comments", icon: "text.bubble", feature: .youtubeComments, isOn: binding(\.sites.youtube.hideComments))
            }

            // Instagram
            siteSectionCard(
                title: "Instagram",
                subtitle: "Keep messages and family photos.",
                icon: "camera.fill",
                enabled: binding(\.sites.instagram.enabled)
            ) {
                toggleRow("Hide Reels", icon: "film.stack", isOn: binding(\.sites.instagram.hideReels))
                rowDivider
                toggleRow("Hide Explore grid", icon: "safari", isOn: binding(\.sites.instagram.hideExplore))
                rowDivider
                proToggleRow("Hide suggested posts", icon: "sparkles", feature: .instagramSuggested, isOn: binding(\.sites.instagram.hideSuggested))
            }

            // Facebook, X, Reddit, LinkedIn
            sectionCard(title: "Facebook, X, Reddit & LinkedIn", icon: "globe") {
                Divider()
                VStack(spacing: 10) {
                    toggleRow("Hide Facebook Reels", icon: "play.square.stack", isOn: binding(\.sites.facebook.hideReels))
                    rowDivider
                    toggleRow("Hide X \"For you\" timeline", icon: "text.alignleft", isOn: binding(\.sites.x.hideForYou))
                    rowDivider
                    proToggleRow("Hide Reddit home feed", icon: "list.bullet.rectangle", feature: .redditHomeFeed, isOn: binding(\.sites.reddit.hideHomeFeed))
                    rowDivider
                    proToggleRow("Hide LinkedIn home feed", icon: "briefcase", feature: .linkedinHomeFeed, isOn: binding(\.sites.linkedin.hideHomeFeed))
                }
            }

            Text("Saved on this device · Zero tracking · Ruleset \(SaneBarSettings.rulesetVersion)")
                .font(.system(size: fs(13), weight: .medium))
                .foregroundStyle(SaneBarPalette.inkMuted)
                .padding(.top, 4)
        }
    }

    var kidsLockedBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .foregroundStyle(SaneBarPalette.teal)
            Text("Kids Lock is ON. Unlock with your 4\u{2011}digit PIN to change switches.")
                .font(.system(size: fs(13.5), weight: .semibold))
                .foregroundStyle(Color.white)
            Spacer()
            Button("Unlock") {
                activePINMode = .unlock
            }
            .font(.system(size: fs(13), weight: .bold))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(SaneBarPalette.teal)
            .foregroundStyle(SaneBarPalette.navyDeep)
            .clipShape(Capsule())
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(SaneBarPalette.navyGradient)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Tab 2: Kids Lock Security Sanctuary

    var kidsLockTab: some View {
        VStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: store.isKidsLocked ? "lock.shield.fill" : "shield.lefthalf.filled")
                        .font(.system(size: fs(30)))
                        .foregroundStyle(SaneBarPalette.teal)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(store.isKidsLocked ? "Kids Lock is Active" : "Kids Lock is Off")
                                .font(.system(size: fs(20), weight: .heavy, design: .rounded))
                                .foregroundStyle(Color.white)
                            if !isPro {
                                proBadge
                            }
                        }
                        Text("Protect your toggles with a 4\u{2011}digit PIN stored in your device Keychain.")
                            .font(.system(size: fs(14)))
                            .foregroundStyle(Color.white)
                    }
                }

                HStack(spacing: 12) {
                    if store.isKidsLocked {
                        Button("Unlock with PIN") {
                            activePINMode = .unlock
                        }
                        .font(.system(size: fs(15), weight: .bold))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                        .background(SaneBarPalette.teal)
                        .foregroundStyle(SaneBarPalette.navyDeep)
                        .clipShape(Capsule())
                        .buttonStyle(.plain)
                    } else if store.hasConfiguredPIN {
                        Button("Lock Now") {
                            _ = store.lockWithExistingPIN()
                        }
                        .font(.system(size: fs(15), weight: .bold))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                        .background(SaneBarPalette.teal)
                        .foregroundStyle(SaneBarPalette.navyDeep)
                        .clipShape(Capsule())
                        .buttonStyle(.plain)

                        Button("Remove PIN") {
                            activePINMode = .removePIN
                        }
                        .font(.system(size: fs(14), weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .background(Color.white.opacity(0.12))
                        .foregroundStyle(Color.white)
                        .clipShape(Capsule())
                        .buttonStyle(.plain)
                    } else {
                        Button(isPro ? "Set 4-Digit Kids Lock PIN" : "Upgrade to Pro to Use Kids Lock") {
                            requirePro(for: .kidsLock) {
                                activePINMode = .createNew
                            }
                        }
                        .font(.system(size: fs(15), weight: .bold))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                        .background(SaneBarPalette.teal)
                        .foregroundStyle(SaneBarPalette.navyDeep)
                        .clipShape(Capsule())
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(22)
            .background(SaneBarPalette.navyGradient)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            #if !SETAPP
            parentGuideCard
            #endif
        }
    }

    #if !SETAPP
    // Setapp build is Mac only: this guide is for a child's iPhone or iPad, where SaneBar comes from
    // the App Store, and it names Screen Time's "App Store Purchases" setting. Setapp handles payment.
    /// Honest 60-second Screen Time guide for iPhone and iPad.
    var parentGuideCard: some View {
        sectionCard(title: "60-Second iPhone & iPad Parent Guide", icon: "ipad.and.iphone") {
            Text("Safari extensions work inside Safari, not inside the standalone YouTube or Instagram apps. Pair SaneBar with Apple Screen Time so kids always watch calmly in Safari:")
                .font(.system(size: fs(14)))
                .foregroundStyle(SaneBarPalette.inkMuted)

            guideStep(
                number: 1,
                title: "Remove the standalone YouTube app",
                detail: "Touch and hold the YouTube icon on your child's iPad or iPhone, then tap Remove\u{00A0}App."
            )
            stepDivider
            guideStep(
                number: 2,
                title: "Lock App Store installs in Screen Time",
                detail: "Open Settings\u{00A0}> Screen Time\u{00A0}> Content & Privacy Restrictions\u{00A0}> App Store Purchases\u{00A0}> Installing Apps\u{00A0}> Don't Allow."
            )
            stepDivider
            guideStep(
                number: 3,
                title: "Add youtube.com to the Home Screen",
                detail: "Open youtube.com in Safari, tap Share\u{00A0}> Add to Home Screen, and turn Kids Lock ON above."
            )
        }
    }
    #endif

    // MARK: - Tab 3: Setup, Sync & Privacy

    var setupTab: some View {
        VStack(spacing: 18) {
            sectionCard(title: "Enable SaneBar in Safari", icon: "safari.fill") {
                #if os(macOS)
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(store.safariExtensionState == .enabled ? "Safari extension is enabled" : "Turn on SaneBar in Safari Settings")
                            .font(.system(size: fs(15), weight: .bold))
                            .foregroundStyle(SaneBarPalette.navy)
                        Text("Open Safari Extensions, check SaneBar, and click Always Allow on the 6 supported sites.")
                            .font(.system(size: fs(13.5)))
                            .foregroundStyle(SaneBarPalette.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button("Open Safari Settings") {
                        store.openSafariExtensionPreferences()
                    }
                    .font(.system(size: fs(13.5), weight: .bold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(SaneBarPalette.navy)
                    .foregroundStyle(SaneBarPalette.teal)
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                    .fixedSize()
                }
                #else
                guideStep(
                    number: 1,
                    title: "Open the Settings app",
                    detail: "Tap Apps\u{00A0}> Safari\u{00A0}> Extensions\u{00A0}> SaneBar."
                )
                stepDivider
                guideStep(
                    number: 2,
                    title: "Switch Allow Extension ON",
                    detail: "Set youtube.com, instagram.com, facebook.com, x.com, reddit.com, and linkedin.com to Allow."
                )
                stepDivider
                guideStep(
                    number: 3,
                    title: "Open Safari and enjoy the calm",
                    detail: "Your switches are saved on this device and take effect in Safari right away."
                )
                #endif
            }

            setupGuideCard
            savedOnDeviceCard
            privacyAboutCard
        }
    }

    var setupGuideCard: some View {
        sectionCard(title: "Setup Guide", icon: "sparkles") {
            Button("Show setup guide") { showingOnboarding = true }
                .font(.system(size: fs(14.5), weight: .bold))
                #if os(iOS)
                // Brand link colour and a finger-sized row instead of the system blue text button.
                .buttonStyle(.plain)
                .foregroundStyle(SaneBarPalette.tealLink)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                // The finger-sized row reaches into the card's own margins instead of adding empty space.
                .padding(.vertical, -12)
                #else
                // Same shape as the "Open Safari Settings" button on this page.
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(SaneBarPalette.surface)
                .foregroundStyle(SaneBarPalette.navy)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(SaneBarPalette.border, lineWidth: 1))
                .buttonStyle(.plain)
                #endif
                .accessibilityIdentifier("setup.showGuide")
        }
    }

    var savedOnDeviceCard: some View {
        sectionCard(title: "Saved on This Device", icon: "internaldrive.fill") {
            HStack {
                Text("Your switches stay on this device")
                    .font(.system(size: fs(14.5), weight: .bold))
                    .foregroundStyle(SaneBarPalette.navy)
                Spacer()
            }
        }
    }

    #if SETAPP
    /// Setapp handles payment, so the Setapp build names no price or purchase.
    static let aboutLine = "Zero accounts, no SaneApps servers, 100% Transparent Code."
    #else
    static let aboutLine = "Basic is free. Pro is one optional purchase for Mac, iPhone, and iPad. Zero accounts, no SaneApps servers, zero analytics, 100%\u{00A0}Transparent Code."
    #endif

    var privacyAboutCard: some View {
        sectionCard(title: "Privacy & About", icon: "checkmark.shield.fill") {
            VStack(alignment: .leading, spacing: 8) {
                Text("SaneBar \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · Ruleset \(SaneBarSettings.rulesetVersion)")
                    .font(.system(size: fs(14.5), weight: .bold))
                    .foregroundStyle(SaneBarPalette.navy)
                Text(Self.aboutLine)
                    .font(.system(size: fs(13.5)))
                    .foregroundStyle(SaneBarPalette.inkMuted)
                HStack(spacing: 16) {
                    Link("Guides & Help", destination: URL(string: "https://sanebar.com/articles.html")!)
                        .font(.system(size: fs(13.5), weight: .bold))
                        .foregroundStyle(SaneBarPalette.tealLink)
                    Link("Email Support", destination: URL(string: "mailto:hi@saneapps.com")!)
                        .font(.system(size: fs(13.5), weight: .bold))
                        .foregroundStyle(SaneBarPalette.tealLink)
                }
                .padding(.top, 4)
            }
        }
    }

    // MARK: - Reusable Building Blocks

    func sectionCard<Content: View>(
        title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: fs(16), weight: .bold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(SaneBarPalette.navy)
                    .frame(width: fs(24))
                Text(title)
                    .font(.system(size: fs(16), weight: .bold, design: .rounded))
                    .foregroundStyle(SaneBarPalette.navy)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(SaneBarPalette.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(SaneBarPalette.border, lineWidth: 1)
        )
    }

    func proSectionCard<Content: View>(
        title: String,
        icon: String,
        feature: ProFeature,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: fs(16), weight: .bold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(SaneBarPalette.navy)
                    .frame(width: fs(24))
                Text(title)
                    .font(.system(size: fs(16), weight: .bold, design: .rounded))
                    .foregroundStyle(SaneBarPalette.navy)
                if !isPro {
                    proBadge
                }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(SaneBarPalette.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(SaneBarPalette.border, lineWidth: 1)
        )
        .onTapGesture {
            if !isPro {
                #if !SETAPP
                showingPaywall = true
                #endif
            }
        }
    }

    var proBadge: some View {
        Text("PRO")
            .font(.system(size: fs(13), weight: .heavy))
            .foregroundStyle(SaneBarPalette.navyDeep)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(SaneBarPalette.teal)
            .clipShape(Capsule())
    }

    func siteSectionCard<Content: View>(
        title: String,
        subtitle: String,
        icon: String,
        enabled: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: enabled) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: fs(16), weight: .bold))
                        .foregroundStyle(SaneBarPalette.navy)
                        .frame(width: fs(24))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: fs(16), weight: .bold, design: .rounded))
                            .foregroundStyle(SaneBarPalette.navy)
                        Text(subtitle)
                            .font(.system(size: fs(13)))
                            .foregroundStyle(SaneBarPalette.inkMuted)
                    }
                }
            }
            .toggleStyle(switchStyle)

            if enabled.wrappedValue {
                Divider()
                VStack(spacing: 10) {
                    content()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(SaneBarPalette.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(SaneBarPalette.border, lineWidth: 1)
        )
    }

    func toggleRow(_ label: String, icon: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: fs(14), weight: .semibold))
                    .foregroundStyle(SaneBarPalette.tealLink)
                    .frame(width: fs(24))
                Text(label)
                    .font(.system(size: fs(14.5), weight: .medium))
                    .foregroundStyle(SaneBarPalette.navy)
            }
        }
        .toggleStyle(switchStyle)
    }

    func proToggleRow(_ label: String, icon: String, feature: ProFeature, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: gated(isOn, for: feature)) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: fs(14), weight: .semibold))
                    .foregroundStyle(SaneBarPalette.tealLink)
                    .frame(width: fs(24))
                Text(label)
                    .font(.system(size: fs(14.5), weight: .medium))
                    .foregroundStyle(SaneBarPalette.navy)
                if !isPro {
                    Spacer()
                    proBadge
                }
            }
        }
        .toggleStyle(switchStyle)
        .opacity(isPro ? 1 : 0.7)
    }

    func hourStepper(label: String, hour: Binding<Int>) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: fs(13), weight: .semibold))
                    .foregroundStyle(SaneBarPalette.inkMuted)
                Text(FocusSchedule.formatTime(hour.wrappedValue, 0))
                    .font(.system(size: fs(14), weight: .bold))
                    .foregroundStyle(SaneBarPalette.navy)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 4)
            Stepper("", value: hour, in: 0...23)
                .labelsHidden()
                .disabled(store.isKidsLocked)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(SaneBarPalette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// Lines between rows start under the words, not under the icon.
    var rowDivider: some View {
        Divider().padding(.leading, fs(24) + 10)
    }

    var stepDivider: some View {
        Divider().padding(.leading, 28 + 12)
    }

    func guideStep(number: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.system(size: fs(13), weight: .heavy, design: .rounded))
                .frame(width: 28, height: 28)
                .background(SaneBarPalette.navy)
                .foregroundStyle(SaneBarPalette.teal)
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: fs(14.5), weight: .bold))
                    .foregroundStyle(SaneBarPalette.navy)
                Text(detail)
                    .font(.system(size: fs(13.5)))
                    .foregroundStyle(SaneBarPalette.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func binding<Value>(_ keyPath: WritableKeyPath<SaneBarSettings, Value>) -> Binding<Value> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { newValue in
                store.mutate { settings in
                    settings[keyPath: keyPath] = newValue
                }
            }
        )
    }
}

/// The plain style fades a locked control, which would grey out the schedule in force.
private struct SegmentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
