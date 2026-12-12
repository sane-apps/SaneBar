import SwiftUI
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
    @State var selectedTab: SaneBarTab = .sites
    @State var activePINMode: PINPadMode?
    let onboardingOptions = OnboardingLaunchOptions(arguments: ProcessInfo.processInfo.arguments)
    @State var showingOnboarding: Bool
    /// iPhone and iPad only: the site whose switches the iPad shows first, the site rows the iPhone
    /// has opened, and whether the iPad's built-in PIN pad is asking for the PIN in order to remove it.
    #if os(iOS)
    @State var selectedSite: SaneBarSite = .youtube
    @State var expandedSites: Set<SaneBarSite> = []
    @State var padRemovingPIN = false
    #endif
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @Environment(\.scenePhase) var scenePhase

    init(store: SaneBarStore) {
        self.store = store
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
        #if os(iOS)
        .onChange(of: scenePhase) { _, phase in
            // Coming back from Settings or Safari: pick up the extension's switch and any change made in the popup.
            if phase == .active {
                store.refreshSafariExtensionState()
                store.reloadFromStorage()
            }
        }
        #endif
        .onAppear {
            #if DEBUG
            DebugTabBridge.installOnce()
            #endif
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
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }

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
                    Text("Safari extension is turned off. Enable it once to bar Shorts and Reels.")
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

    var statusLabel: String {
        if store.isKidsLocked { return "PIN locked" }
        if !store.settings.globalEnabled { return "Paused" }
        #if os(macOS)
        if store.safariExtensionState == .disabled { return "Safari off" }
        if store.safariExtensionState != .enabled { return "Check Safari" }
        #endif
        return "Active"
    }

    var statusIndicator: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(store.settings.globalEnabled && store.safariExtensionState == .enabled ? SaneBarPalette.teal : Color.orange)
                .frame(width: 8, height: 8)
            Text(statusLabel)
                .font(.system(size: fs(12), weight: .bold))
                .foregroundStyle(SaneBarPalette.teal)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color.white.opacity(0.10))
        .clipShape(Capsule())
    }

    var statusSubtitle: String {
        if !store.settings.globalEnabled {
            return "All rules paused. Flip the switch to bar distractions."
        }
        #if os(macOS)
        if store.safariExtensionState != .enabled {
            return "Rules saved. Check Safari to start filtering."
        }
        #endif
        let count = store.settings.activeRuleCount
        let noun = count == 1 ? "distraction" : "distractions"
        return "\(count) \(noun) barred · \(store.settings.focusSchedule.mode.title)"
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
            sectionCard(title: "Focus Schedule", icon: "clock.fill") {
                HStack(spacing: 6) {
                    ForEach(FocusScheduleMode.allCases) { mode in
                        let selected = store.settings.focusSchedule.mode == mode
                        Button {
                            _ = store.mutate { $0.focusSchedule.mode = mode }
                        } label: {
                            Text(mode.title)
                                .font(.system(size: fs(13.5), weight: selected ? .bold : .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(selected ? SaneBarPalette.navy : Color.clear)
                                .foregroundStyle(selected ? SaneBarPalette.teal : SaneBarPalette.navy)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(store.isKidsLocked)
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
                Divider()
                toggleRow("Open /shorts links in normal player", icon: "arrow.uturn.right.circle", isOn: binding(\.sites.youtube.redirectShorts))
                Divider()
                toggleRow("Hide Home feed", icon: "square.grid.2x2", isOn: binding(\.sites.youtube.hideHomeFeed))
                Divider()
                toggleRow("Hide sidebar recommendations", icon: "sidebar.right", isOn: binding(\.sites.youtube.hideSidebar))
                Divider()
                toggleRow("Hide end screens", icon: "rectangle.on.rectangle.slash", isOn: binding(\.sites.youtube.hideEndScreens))
                Divider()
                toggleRow("Hide comments", icon: "text.bubble", isOn: binding(\.sites.youtube.hideComments))
            }

            // Instagram
            siteSectionCard(
                title: "Instagram",
                subtitle: "Keep messages and family photos.",
                icon: "camera.fill",
                enabled: binding(\.sites.instagram.enabled)
            ) {
                toggleRow("Hide Reels", icon: "film.stack", isOn: binding(\.sites.instagram.hideReels))
                Divider()
                toggleRow("Hide Explore grid", icon: "safari", isOn: binding(\.sites.instagram.hideExplore))
                Divider()
                toggleRow("Hide suggested posts", icon: "sparkles", isOn: binding(\.sites.instagram.hideSuggested))
            }

            // Facebook, X, Reddit, LinkedIn
            sectionCard(title: "Facebook, X, Reddit & LinkedIn", icon: "globe") {
                toggleRow("Hide Facebook Reels", icon: "play.square.stack", isOn: binding(\.sites.facebook.hideReels))
                Divider()
                toggleRow("Hide X \"For you\" timeline", icon: "text.alignleft", isOn: binding(\.sites.x.hideForYou))
                Divider()
                toggleRow("Hide Reddit home feed", icon: "list.bullet.rectangle", isOn: binding(\.sites.reddit.hideHomeFeed))
                Divider()
                toggleRow("Hide LinkedIn home feed", icon: "briefcase", isOn: binding(\.sites.linkedin.hideHomeFeed))
            }

            Text("Saved on this device · Zero tracking · Ruleset \(SaneBarSettings.rulesetVersion)")
                .font(.system(size: fs(12.5), weight: .medium))
                .foregroundStyle(SaneBarPalette.inkMuted)
                .padding(.top, 4)
        }
    }

    var kidsLockedBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .foregroundStyle(SaneBarPalette.teal)
            Text("Kids Lock is ON. Unlock with your 4-digit PIN to change switches.")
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
                        Text(store.isKidsLocked ? "Kids Lock is Active" : "Kids Lock is Off")
                            .font(.system(size: fs(20), weight: .heavy, design: .rounded))
                            .foregroundStyle(Color.white)
                        Text("Protect your toggles with a 4-digit PIN stored in your device Keychain.")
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
                        Button("Set 4-Digit Kids Lock PIN") {
                            activePINMode = .createNew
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

            parentGuideCard
        }
    }

    /// Honest 60-second Screen Time guide for iPhone and iPad.
    var parentGuideCard: some View {
        sectionCard(title: "60-Second iPhone & iPad Parent Guide", icon: "ipad.and.iphone") {
            Text("Safari extensions work inside Safari, not inside the standalone YouTube or Instagram apps. Pair SaneBar with Apple Screen Time so kids always watch calmly in Safari:")
                .font(.system(size: fs(14)))
                .foregroundStyle(SaneBarPalette.inkMuted)

            guideStep(
                number: 1,
                title: "Remove the standalone YouTube app",
                detail: "Touch and hold the YouTube icon on your child's iPad or iPhone, then tap Remove App."
            )
            Divider()
            guideStep(
                number: 2,
                title: "Lock App Store installs in Screen Time",
                detail: "Open Settings > Screen Time > Content & Privacy Restrictions > App Store Purchases > Installing Apps > Don't Allow."
            )
            Divider()
            guideStep(
                number: 3,
                title: "Add youtube.com to the Home Screen",
                detail: "Open youtube.com in Safari, tap Share > Add to Home Screen, and turn Kids Lock ON above."
            )
        }
    }

    // MARK: - Tab 3: Setup, Sync & Privacy

    #if os(macOS)
    private var safariSetup: some View {
        let enabled = store.safariExtensionState == .enabled
        let off = store.safariExtensionState == .disabled
        let state = enabled ? "Enabled" : (off ? "Off" : "Not confirmed")
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "safari.fill")
                    .foregroundStyle(SaneBarPalette.teal)
                Text("Safari extension")
                Spacer()
                Label(state, systemImage: enabled ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(enabled ? SaneBarPalette.navyDeep : Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(enabled ? SaneBarPalette.teal : SaneBarPalette.navy, in: Capsule())
                    .overlay(Capsule().stroke(SaneBarPalette.teal, lineWidth: 1))
            }
            .font(.system(size: 19, weight: .bold, design: .rounded))
            .foregroundStyle(Color.white)

            VStack(alignment: .leading, spacing: 12) {
                Label(enabled ? "SaneBar is on in Safari." : "In Safari Settings, select Extensions and turn on SaneBar.",
                      systemImage: enabled ? "checkmark.circle.fill" : "1.circle.fill")
                Label("Allow access on the sites you want SaneBar to filter.", systemImage: "globe")
                Label("Choose what to hide in the Sites tab.", systemImage: "slider.horizontal.3")
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Color.white)
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Button { store.openSafariExtensionPreferences() } label: {
                    Text("Open Safari Settings")
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(SaneBarPalette.teal, in: Capsule())
                        .foregroundStyle(SaneBarPalette.navyDeep)
                }
                Button { showingOnboarding = true } label: {
                    Text("Show setup guide")
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .foregroundStyle(Color.white)
                        .overlay(Capsule().stroke(SaneBarPalette.teal, lineWidth: 1))
                }
                .accessibilityIdentifier("setup.showGuide")
            }
            .buttonStyle(.plain)
            .font(.system(size: 14, weight: .bold))
        }
        .padding(20)
        .background(SaneBarPalette.navyGradient, in: RoundedRectangle(cornerRadius: 18))
    }
    #endif

    var setupTab: some View {
        VStack(spacing: 18) {
            #if os(macOS)
            safariSetup
            #else
            sectionCard(title: "Enable SaneBar in Safari", icon: "safari.fill") {
                guideStep(
                    number: 1,
                    title: "Open the Settings app",
                    detail: "Tap Apps > Safari > Extensions > SaneBar."
                )
                Divider()
                guideStep(
                    number: 2,
                    title: "Switch Allow Extension ON",
                    detail: "Set youtube.com, instagram.com, facebook.com, x.com, reddit.com, and linkedin.com to Allow."
                )
                Divider()
                guideStep(
                    number: 3,
                    title: "Open Safari and enjoy the calm",
                    detail: "Your switches are saved on this device and take effect in Safari right away."
                )
            }
            setupGuideCard
            #endif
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
                #endif
                .accessibilityIdentifier("setup.showGuide")
        }
    }

    var savedOnDeviceCard: some View {
        sectionCard(title: "Saved on This Device", icon: "internaldrive.fill") {
            HStack {
                Text("SaneBar saves your choices on this device.")
                    .font(.system(size: fs(14.5), weight: .bold))
                    .foregroundStyle(SaneBarPalette.navy)
                Spacer()
            }
        }
    }

    var privacyAboutCard: some View {
        sectionCard(title: "Privacy & About", icon: "checkmark.shield.fill") {
            VStack(alignment: .leading, spacing: 8) {
                Text("SaneBar \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · Ruleset \(SaneBarSettings.rulesetVersion)")
                    .font(.system(size: fs(14.5), weight: .bold))
                    .foregroundStyle(SaneBarPalette.navy)
                Text("One purchase covers Mac, iPhone and iPad. SaneBar uses no accounts or analytics.")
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
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: fs(15), weight: .bold))
                    .foregroundStyle(SaneBarPalette.navy)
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
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: fs(16), weight: .bold, design: .rounded))
                            .foregroundStyle(SaneBarPalette.navy)
                        Text(subtitle)
                            .font(.system(size: fs(12.5)))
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
        .background(enabled.wrappedValue ? SaneBarPalette.activeSurface : SaneBarPalette.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(enabled.wrappedValue ? SaneBarPalette.activeEdge : SaneBarPalette.border, lineWidth: enabled.wrappedValue ? 2 : 1)
        )
    }

    func toggleRow(_ label: String, icon: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: fs(14), weight: .semibold))
                    .foregroundStyle(SaneBarPalette.tealLink)
                    .frame(width: 22)
                Text(label)
                    .font(.system(size: fs(14.5), weight: .medium))
                    .foregroundStyle(SaneBarPalette.navy)
            }
        }
        .toggleStyle(switchStyle)
    }

    func hourStepper(label: String, hour: Binding<Int>) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: fs(12), weight: .semibold))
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
