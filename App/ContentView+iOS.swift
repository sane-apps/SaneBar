#if os(iOS)
    import SafariServices
    import SwiftUI
    import UIKit

    // iPhone and iPad layouts. The Mac window lives in ContentView.swift and is not touched by this file.
    //   iPhone (and an iPad in a narrow Split View): compact header, standard bottom tab bar,
//     one row per site that opens to show its switches.
    //   iPad at full width: sidebar (status, main switch, schedule, site list) and a detail pane.
    // Every switch writes the same setting as on the Mac; no switch or default exists only here.

    /// The six sites, in the order people see them.
    enum SaneBarSite: String, CaseIterable, Identifiable {
        case youtube, instagram, facebook, x, reddit, linkedin

        var id: String { rawValue }

        var title: String {
            switch self {
            case .youtube: "YouTube"
            case .instagram: "Instagram"
            case .facebook: "Facebook"
            case .x: "X"
            case .reddit: "Reddit"
            case .linkedin: "LinkedIn"
            }
        }

        var icon: String {
            switch self {
            case .youtube: "play.rectangle.fill"
            case .instagram: "camera.fill"
            case .facebook: "person.2.fill"
            case .x: "bubble.left.fill"
            case .reddit: "text.bubble.fill"
            case .linkedin: "briefcase.fill"
            }
        }

        /// What stays visible. Only the two sites with several switches have a line.
        var keeps: String? {
            switch self {
            case .youtube: "Keep search, subscriptions, and full videos."
            case .instagram: "Keep messages and family photos."
            default: nil
            }
        }
    }

    /// One switch on one site.
    struct SaneBarRule: Identifiable {
        let id: String
        let label: String
        var detail: String?
        let icon: String
        let isOn: Binding<Bool>
        var proFeature: ProFeature?
    }

    /// Opens the Settings page where the person switches the extension on.
    @MainActor
    enum SaneBarSafariSettings {
        static func open() {
            if #available(iOS 26.2, *) {
                // Straight to SaneBar's own page under Safari > Extensions.
                SFSafariSettings.openExtensionsSettings(
                    forIdentifiers: [SaneBarSharedStorage.extensionBundleID]
                ) { error in
                    if error != nil { openAppSettings() }
                }
            } else {
                openAppSettings()
            }
        }

        private static func openAppSettings() {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
    }

    extension ContentView {
        // MARK: - Site data

        func rules(for site: SaneBarSite) -> [SaneBarRule] {
            switch site {
            case .youtube:
                [
                    SaneBarRule(id: "youtube.hideShorts", label: "Hide Shorts", detail: "Shelf, tab and search",
                                icon: "rectangle.stack.badge.minus", isOn: binding(\.sites.youtube.hideShorts)),
                    SaneBarRule(id: "youtube.redirectShorts", label: "Open /shorts links normally", detail: "Plays in the normal player",
                                icon: "arrow.uturn.right.circle", isOn: binding(\.sites.youtube.redirectShorts)),
                    SaneBarRule(id: "youtube.hideHomeFeed", label: "Hide Home feed",
                                icon: "square.grid.2x2", isOn: binding(\.sites.youtube.hideHomeFeed), proFeature: .youtubeHomeFeed),
                    SaneBarRule(id: "youtube.hideSidebar", label: "Hide sidebar recommendations",
                                icon: "sidebar.right", isOn: binding(\.sites.youtube.hideSidebar), proFeature: .youtubeSidebar),
                    SaneBarRule(id: "youtube.hideEndScreens", label: "Hide end screens",
                                icon: "rectangle.on.rectangle.slash", isOn: binding(\.sites.youtube.hideEndScreens), proFeature: .youtubeEndScreens),
                    SaneBarRule(id: "youtube.hideComments", label: "Hide comments",
                                icon: "text.bubble", isOn: binding(\.sites.youtube.hideComments), proFeature: .youtubeComments),
                ]
            case .instagram:
                [
                    SaneBarRule(id: "instagram.hideReels", label: "Hide Reels",
                                icon: "film.stack", isOn: binding(\.sites.instagram.hideReels)),
                    SaneBarRule(id: "instagram.hideExplore", label: "Hide Explore grid",
                                icon: "safari", isOn: binding(\.sites.instagram.hideExplore)),
                    SaneBarRule(id: "instagram.hideSuggested", label: "Hide suggested posts",
                                icon: "sparkles", isOn: binding(\.sites.instagram.hideSuggested), proFeature: .instagramSuggested),
                ]
            case .facebook:
                [SaneBarRule(id: "facebook.hideReels", label: "Hide Facebook Reels",
                             icon: "play.square.stack", isOn: binding(\.sites.facebook.hideReels))]
            case .x:
                [SaneBarRule(id: "x.hideForYou", label: "Hide X \"For you\" timeline",
                             icon: "text.alignleft", isOn: binding(\.sites.x.hideForYou))]
            case .reddit:
                [SaneBarRule(id: "reddit.hideHomeFeed", label: "Hide Reddit home feed",
                             icon: "list.bullet.rectangle", isOn: binding(\.sites.reddit.hideHomeFeed), proFeature: .redditHomeFeed)]
            case .linkedin:
                [SaneBarRule(id: "linkedin.hideHomeFeed", label: "Hide LinkedIn home feed",
                             icon: "briefcase", isOn: binding(\.sites.linkedin.hideHomeFeed), proFeature: .linkedinHomeFeed)]
            }
        }

        /// The site's own on/off switch. Only YouTube and Instagram have one; the other four sites
        /// have a single switch each, which is the rule itself.
        func masterBinding(for site: SaneBarSite) -> Binding<Bool>? {
            switch site {
            case .youtube: binding(\.sites.youtube.enabled)
            case .instagram: binding(\.sites.instagram.enabled)
            default: nil
            }
        }

        func activeCount(for site: SaneBarSite) -> Int {
            let sites = store.settings.sites
            switch site {
            case .youtube: return sites.youtube.activeRuleCount
            case .instagram: return sites.instagram.activeRuleCount
            case .facebook: return sites.facebook.activeRuleCount
            case .x: return sites.x.activeRuleCount
            case .reddit: return sites.reddit.activeRuleCount
            case .linkedin: return sites.linkedin.activeRuleCount
            }
        }

        /// "2 of 6 on", "On" or "Off".
        func statusText(for site: SaneBarSite) -> String {
            let total = rules(for: site).count
            let active = activeCount(for: site)
            if total == 1 { return active == 1 ? "On" : "Off" }
            if masterBinding(for: site)?.wrappedValue == false || active == 0 { return "Off" }
            return "\(active) of \(total) on"
        }

        /// Short form for the iPad sidebar: "2/6", "On" or "Off".
        func badgeText(for site: SaneBarSite) -> String {
            let total = rules(for: site).count
            let active = activeCount(for: site)
            if total == 1 { return active == 1 ? "On" : "Off" }
            return active == 0 ? "Off" : "\(active)/\(total)"
        }

        var masterSwitch: some View {
            Toggle(isOn: binding(\.globalEnabled)) { EmptyView() }
                .labelsHidden()
                .toggleStyle(switchStyle)
                .fixedSize()
                .accessibilityLabel("Master SaneBar Protection")
                .accessibilityIdentifier("master.toggle")
        }

        /// Shown while Safari reports the extension as off. `stacked` puts the button under the text,
        /// for the iPad sidebar, which is too narrow for both side by side.
        @ViewBuilder func extensionOffBanner(stacked: Bool) -> some View {
            if store.safariExtensionState == .disabled {
                let message = HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SaneBarPalette.teal)
                    Text(ProtectionStatus.turnOnHint)
                        .font(.system(size: stacked ? 15 : 13, weight: .medium))
                        .foregroundStyle(Color.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let button = Button {
                    selectedTab = .setup
                } label: {
                    Text("See 3 Steps")
                        .font(.system(size: stacked ? 16 : 13, weight: .bold))
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(maxWidth: stacked ? .infinity : nil, minHeight: 44)
                        .background(SaneBarPalette.teal)
                        .foregroundStyle(SaneBarPalette.navyDeep)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("header.seeSteps")

                Group {
                    if stacked {
                        VStack(alignment: .leading, spacing: 10) { message; button }
                    } else {
                        HStack(spacing: 12) { message; Spacer(minLength: 4); button.fixedSize() }
                    }
                }
                .padding(12)
                .background(Color.white.opacity(0.09))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }

        // MARK: - iPhone

        var phoneLayout: some View {
            VStack(spacing: 0) {
                phoneHeader
                TabView(selection: $selectedTab) {
                    phonePage { phoneSitesTab }
                        .tabItem { Label(SaneBarTab.sites.rawValue, systemImage: SaneBarTab.sites.icon) }
                        .tag(SaneBarTab.sites)
                    phonePage { phoneKidsLockTab }
                        .tabItem { Label(SaneBarTab.kidsLock.rawValue, systemImage: SaneBarTab.kidsLock.icon) }
                        .tag(SaneBarTab.kidsLock)
                    phonePage { phoneSetupTab }
                        .tabItem { Label(SaneBarTab.setup.rawValue, systemImage: SaneBarTab.setup.icon) }
                        .tag(SaneBarTab.setup)
                }
                .tint(SaneBarPalette.navy)
            }
        }

        func phonePage(@ViewBuilder _ content: () -> some View) -> some View {
            ScrollView {
                VStack(spacing: 14) { content() }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 16)
                    // Wide enough that on an iPhone on its side the cards line up with the header above them.
                    .frame(maxWidth: 840)
                    .frame(maxWidth: .infinity)
            }
            .background(SaneBarPalette.surface)
        }

        var phoneHeader: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    SaneBarLogoMark(size: 38)
                    // Name and status share one line where they fit; on a narrow iPhone the status drops below.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { phoneTitle; statusIndicator.fixedSize() }
                        VStack(alignment: .leading, spacing: 4) { phoneTitle; statusIndicator.fixedSize() }
                    }
                    Spacer(minLength: 4)
                    masterSwitch
                }
                Text(statusSubtitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                extensionOffBanner(stacked: false)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SaneBarPalette.navyGradient.ignoresSafeArea(edges: [.top, .horizontal]))
        }

        var phoneTitle: some View {
            SaneBarWordmark(size: 19)
        }

        var phoneSitesTab: some View {
            Group {
                if store.isKidsLocked { kidsLockedBanner }
                sectionCard(title: "Focus Schedule", icon: "clock.fill") { focusScheduleGrid }
                ForEach(SaneBarSite.allCases) { site in phoneSiteCard(site) }
                savedFootnote
            }
        }

        var savedFootnote: some View {
            // One line where it fits; on a narrow iPhone it breaks before "Ruleset", never in the middle of it.
            ViewThatFits(in: .horizontal) {
                Text("Saved on this device · Zero tracking · Ruleset \(SaneBarSettings.rulesetVersion)")
                    .lineLimit(1)
                Text("Saved on this device · Zero tracking\nRuleset \(SaneBarSettings.rulesetVersion)")
            }
                .font(.system(size: fs(13), weight: .medium))
                .foregroundStyle(SaneBarPalette.inkMuted)
                .multilineTextAlignment(.center)
                .padding(.top, 4)
        }

        /// The four schedule choices as two rows of two, so no label is squeezed.
        var focusScheduleGrid: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Focus Schedule")
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(SaneBarPalette.inkMuted)
                    if !isPro {
                        proBadge
                    }
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(FocusScheduleMode.allCases) { mode in
                        let selected = store.settings.focusSchedule.mode == mode
                        Button {
                            requirePro(for: .focusSchedule) {
                                _ = store.mutate { $0.focusSchedule.mode = mode }
                            }
                        } label: {
                            Text(mode.title)
                                .font(.system(size: fs(15), weight: selected ? .bold : .semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(selected ? SaneBarPalette.navy : SaneBarPalette.surface)
                                .foregroundStyle(selected ? SaneBarPalette.teal : SaneBarPalette.navy)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(selected ? Color.clear : SaneBarPalette.border, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(store.isKidsLocked || !isPro)
                        .opacity((store.isKidsLocked || !isPro) && !selected ? 0.6 : 1)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("schedule.\(mode.rawValue)")
                    }
                }

                if store.settings.focusSchedule.mode != .always {
                    hourStepper(label: "Start", hour: binding(\.focusSchedule.startHour))
                    hourStepper(label: "End", hour: binding(\.focusSchedule.endHour))
                }

                Text(store.settings.focusSchedule.humanSummary)
                    .font(.system(size: fs(13)))
                    .foregroundStyle(SaneBarPalette.inkMuted)
            }
        }

        /// One row per site. YouTube and Instagram open to show their switches; the other four are one switch each.
        func phoneSiteCard(_ site: SaneBarSite) -> some View {
            let siteRules = rules(for: site)
            let master = masterBinding(for: site)
            let opens = siteRules.count > 1
            let isOpen = expandedSites.contains(site)
            let siteOn = master?.wrappedValue ?? true

            return VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button {
                        guard opens else { return }
                        withAnimation(.easeOut(duration: 0.2)) {
                            if isOpen { expandedSites.remove(site) } else { expandedSites.insert(site) }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: site.icon)
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(SaneBarPalette.navy)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(site.title)
                                    .font(.system(size: 17, weight: .bold, design: .rounded))
                                    .foregroundStyle(SaneBarPalette.navy)
                                Text(opens ? statusText(for: site) : siteRules[0].label)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(SaneBarPalette.inkMuted)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            Spacer(minLength: 4)
                            if opens {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(SaneBarPalette.inkMuted)
                                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                            }
                        }
                        .frame(minHeight: 60)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("site.\(site.rawValue).row")
                    .accessibilityHint(opens ? (isOpen ? "Hides this site's switches" : "Shows this site's switches") : "")

                    Toggle(isOn: master ?? siteRules[0].isOn) { EmptyView() }
                        .labelsHidden()
                        .toggleStyle(switchStyle)
                        .fixedSize()
                        .accessibilityLabel(opens ? site.title : siteRules[0].label)
                        .accessibilityIdentifier("site.\(site.rawValue).toggle")
                }
                .padding(.horizontal, 18)

                if opens, isOpen {
                    Divider().padding(.horizontal, 18)
                    VStack(spacing: 0) {
                        if let keeps = site.keeps {
                            Text(keeps)
                                .font(.system(size: 13))
                                .foregroundStyle(SaneBarPalette.inkMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 10)
                        }
                        ForEach(Array(siteRules.enumerated()), id: \.element.id) { index, rule in
                            if index > 0 { rowDivider }
                            ruleRow(rule)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 4)
                    .opacity(siteOn ? 1 : 0.45)
                    .disabled(!siteOn)
                }
            }
            .background(SaneBarPalette.canvas)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(SaneBarPalette.border, lineWidth: 1)
            )
        }

        func ruleRow(_ rule: SaneBarRule) -> some View {
            let isProFeature = rule.proFeature != nil
            let gatedBinding = Binding<Bool>(
                get: { rule.isOn.wrappedValue },
                set: { newValue in
                    if let feature = rule.proFeature {
                        requirePro(for: feature) {
                            rule.isOn.wrappedValue = newValue
                        }
                    } else {
                        rule.isOn.wrappedValue = newValue
                    }
                }
            )
            return Toggle(isOn: gatedBinding) {
                HStack(spacing: 10) {
                    Image(systemName: rule.icon)
                        .font(.system(size: fs(15), weight: .semibold))
                        .foregroundStyle(SaneBarPalette.tealLink)
                        .frame(width: fs(24))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(rule.label)
                                .font(.system(size: fs(15), weight: .medium))
                                .foregroundStyle(SaneBarPalette.navy)
                            if isProFeature && !isPro {
                                proBadge
                            }
                        }
                        if let detail = rule.detail {
                            Text(detail)
                                .font(.system(size: fs(13)))
                                .foregroundStyle(SaneBarPalette.inkMuted)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
            .toggleStyle(switchStyle)
            .frame(minHeight: 52)
            .disabled(isProFeature && !isPro)
            .opacity(isProFeature && !isPro ? 0.7 : 1)
            .accessibilityIdentifier("rule.\(rule.id)")
        }

        var phoneKidsLockTab: some View {
            Group {
                kidsStatusCard(showsActions: true)
                parentGuideCard
            }
        }

        var phoneSetupTab: some View {
            Group {
                safariSetupCard
                setupGuideCard
                savedOnDeviceCard
                privacyAboutCard
            }
        }

        // MARK: - Shared by iPhone and iPad

        /// Kids Lock status. On iPhone it carries the buttons that open the PIN sheet;
        /// on iPad the PIN pad sits beside it, so it only reports the state.
        func kidsStatusCard(showsActions: Bool) -> some View {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: store.isKidsLocked ? "lock.shield.fill" : "shield.lefthalf.filled")
                        .font(.system(size: fs(30)))
                        .foregroundStyle(SaneBarPalette.teal)
                    VStack(alignment: .leading, spacing: 4) {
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
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if showsActions {
                    if store.isKidsLocked {
                        kidsActionButton("Unlock with PIN", id: "kids.unlock", primary: true) { activePINMode = .unlock }
                    } else if store.hasConfiguredPIN {
                        kidsActionButton("Lock Now", id: "kids.lockNow", primary: true) { _ = store.lockWithExistingPIN() }
                        kidsActionButton("Remove PIN", id: "kids.removePIN", primary: false) { activePINMode = .removePIN }
                    } else {
                        kidsActionButton(isPro ? "Set 4-Digit Kids Lock PIN" : "Upgrade to Pro to Use Kids Lock", id: "kids.setPIN", primary: true) {
                            requirePro(for: .kidsLock) {
                                activePINMode = .createNew
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(SaneBarPalette.navyGradient)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }

        func kidsActionButton(_ title: String, id: String, primary: Bool, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Text(title)
                    .font(.system(size: fs(16), weight: .bold))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(primary ? SaneBarPalette.teal : Color.white.opacity(0.12))
                    .foregroundStyle(primary ? SaneBarPalette.navyDeep : Color.white)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id)
        }

        /// Setup steps with a live line for the extension's switch (iOS 26.2 and later can report it)
        /// and one button that opens the right Settings page.
        var safariSetupCard: some View {
            sectionCard(title: "Enable SaneBar in Safari", icon: "safari.fill") {
                extensionStatusLine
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
                Button {
                    SaneBarSafariSettings.open()
                } label: {
                    Text("Open Settings")
                        .font(.system(size: fs(16), weight: .bold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(SaneBarPalette.navy)
                        .foregroundStyle(SaneBarPalette.teal)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
                .accessibilityIdentifier("setup.openSettings")
            }
        }

        @ViewBuilder var extensionStatusLine: some View {
            switch store.safariExtensionState {
            case .enabled:
                extensionStatus("Safari extension: On", symbol: "checkmark.circle.fill")
            case .disabled:
                extensionStatus("Safari extension: Off", symbol: "exclamationmark.circle.fill")
            case .unknown:
                EmptyView()
            }
        }

        func extensionStatus(_ text: String, symbol: String) -> some View {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: fs(16), weight: .bold))
                    .foregroundStyle(SaneBarPalette.tealLink)
                Text(text)
                    .font(.system(size: fs(15), weight: .bold))
                    .foregroundStyle(SaneBarPalette.navy)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(SaneBarPalette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("setup.extensionStatus")
        }
    }
#endif
