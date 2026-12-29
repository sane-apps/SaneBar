#if os(iOS)
    import SwiftUI

    // iPad at full width: sidebar (status, main switch, schedule, site list) and a detail pane.
    // The site data and the pieces shared with iPhone are in ContentView+iOS.swift.

    extension ContentView {
        // MARK: - iPad

        var padLayout: some View {
            HStack(spacing: 0) {
                padSidebar
                    .frame(width: 340)
                Rectangle()
                    .fill(SaneBarPalette.border)
                    .frame(width: 1)
                    .ignoresSafeArea()
                GeometryReader { geo in
                    padDetail(wide: geo.size.width >= 700)
                }
                .background(SaneBarPalette.surface.ignoresSafeArea())
                // Rows scroll away under this strip instead of showing through behind the clock and battery.
                .overlay(alignment: .top) {
                    Color.clear.frame(height: 0)
                        .background(SaneBarPalette.surface.ignoresSafeArea(edges: .top))
                }
            }
        }

        var padSidebar: some View {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        SaneBarLogoMark(size: 46)
                        SaneBarWordmark(size: 24)
                        Spacer(minLength: 4)
                        masterSwitch
                    }
                    statusIndicator
                    Text(statusSubtitle)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.white)
                        .fixedSize(horizontal: false, vertical: true)
                    extensionOffBanner(stacked: true)
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SaneBarPalette.navyGradient.ignoresSafeArea(edges: .top))

                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            padSidebarLabel("Focus Schedule")
                            if !isPro { proBadge.padding(.top, 6) }
                        }
                        focusScheduleGrid
                            .padding(.bottom, 10)

                        padSidebarLabel("Sites")
                        ForEach(SaneBarSite.allCases) { site in
                            padSidebarRow(
                                title: site.title,
                                icon: site.icon,
                                badge: badgeText(for: site),
                                selected: selectedTab == .sites && selectedSite == site,
                                id: "sidebar.site.\(site.rawValue)"
                            ) {
                                selectedTab = .sites
                                selectedSite = site
                            }
                        }

                        Divider().padding(.vertical, 8)

                        padSidebarRow(
                            title: SaneBarTab.kidsLock.rawValue,
                            icon: SaneBarTab.kidsLock.icon,
                            badge: store.isKidsLocked ? "On" : "Off",
                            selected: selectedTab == .kidsLock,
                            id: "sidebar.kidsLock"
                        ) { selectedTab = .kidsLock }

                        padSidebarRow(
                            title: SaneBarTab.setup.rawValue,
                            icon: SaneBarTab.setup.icon,
                            badge: store.safariExtensionState == .disabled ? "To do" : nil,
                            selected: selectedTab == .setup,
                            id: "sidebar.setup"
                        ) { selectedTab = .setup }
                    }
                    .padding(16)
                }
                .background(SaneBarPalette.canvas)
            }
            .background(SaneBarPalette.canvas.ignoresSafeArea())
        }

        func padSidebarLabel(_ text: String) -> some View {
            Text(text.uppercased())
                .font(.system(size: 13, weight: .heavy))
                .kerning(0.8)
                .foregroundStyle(SaneBarPalette.inkMuted)
                .padding(.top, 6)
        }

        func padSidebarRow(
            title: String,
            icon: String,
            badge: String?,
            selected: Bool,
            id: String,
            action: @escaping () -> Void
        ) -> some View {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { action() }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .bold))
                        .frame(width: 30)
                    Text(title)
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                    Spacer(minLength: 4)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 14, weight: .bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(selected ? Color.white.opacity(0.14) : SaneBarPalette.surface)
                            .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 52)
                .foregroundStyle(selected ? SaneBarPalette.teal : SaneBarPalette.navy)
                .background(selected ? SaneBarPalette.navy : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier(id)
        }

        @ViewBuilder func padDetail(wide: Bool) -> some View {
            switch selectedTab {
            case .sites: padSitesDetail(wide: wide)
            case .kidsLock: padKidsDetail(wide: wide)
            case .setup: padSetupDetail(wide: wide)
            }
        }

        func padPage(@ViewBuilder _ content: () -> some View) -> some View {
            VStack(alignment: .leading, spacing: 28) { content() }
                .padding(.horizontal, 32)
                .padding(.vertical, 28)
                .frame(maxWidth: 980, alignment: .leading)
                .frame(maxWidth: .infinity)
        }

        /// Every site's switches on one page; a sidebar row brings its site to the top.
        func padSitesDetail(wide: Bool) -> some View {
            ScrollViewReader { proxy in
                ScrollView {
                    padPage {
                        if store.isKidsLocked { kidsLockedBanner }
                        padSiteSection(.youtube, wide: wide).id(SaneBarSite.youtube)
                        padSiteSection(.instagram, wide: wide).id(SaneBarSite.instagram)
                        padColumns(
                            [SaneBarSite.facebook, .x, .reddit, .linkedin].map { site in
                                AnyView(padSingleSiteCard(site).id(site))
                            },
                            wide: wide
                        )
                        savedFootnote
                            .frame(maxWidth: .infinity)
                    }
                }
                .onChange(of: selectedSite) { _, site in
                    withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(site, anchor: .top) }
                }
            }
        }

        /// Cards in two equal columns when the pane is wide, one column when it is not.
        func padColumns(_ cards: [AnyView], wide: Bool) -> some View {
            let perRow = wide ? 2 : 1
            let rows = stride(from: 0, to: cards.count, by: perRow).map { Array(cards[$0 ..< min($0 + perRow, cards.count)]) }
            return VStack(spacing: 16) {
                ForEach(rows.indices, id: \.self) { row in
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(rows[row].indices, id: \.self) { column in
                            rows[row][column]
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                        if rows[row].count < perRow {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        func padSiteSection(_ site: SaneBarSite, wide: Bool) -> some View {
            let siteOn = masterBinding(for: site)?.wrappedValue ?? true
            return VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    Image(systemName: site.icon)
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(SaneBarPalette.navy)
                        .frame(width: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(site.title)
                            .font(.system(size: 28, weight: .heavy, design: .rounded))
                            .foregroundStyle(SaneBarPalette.navy)
                        if let keeps = site.keeps {
                            Text(keeps)
                                .font(.system(size: 17))
                                .foregroundStyle(SaneBarPalette.inkMuted)
                        }
                    }
                    Spacer(minLength: 8)
                    if let master = masterBinding(for: site) {
                        Toggle(isOn: master) { EmptyView() }
                            .labelsHidden()
                            .toggleStyle(switchStyle)
                            .fixedSize()
                            .accessibilityLabel(site.title)
                            .accessibilityIdentifier("site.\(site.rawValue).toggle")
                    }
                }
                padColumns(rules(for: site).map { AnyView(padRuleCard($0)) }, wide: wide)
                    .opacity(siteOn ? 1 : 0.45)
                    .disabled(!siteOn)
            }
        }

        func padRuleCard(_ rule: SaneBarRule) -> some View {
            ruleRow(rule)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
                .background(SaneBarPalette.canvas)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(SaneBarPalette.border, lineWidth: 1)
                )
        }

        /// Facebook, X, Reddit and LinkedIn: one switch each, so the site and its switch share a card.
        func padSingleSiteCard(_ site: SaneBarSite) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: site.icon)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(SaneBarPalette.navy)
                        .frame(width: 30)
                    Text(site.title)
                        .font(.system(size: 22, weight: .heavy, design: .rounded))
                        .foregroundStyle(SaneBarPalette.navy)
                }
                ruleRow(rules(for: site)[0])
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SaneBarPalette.canvas)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(SaneBarPalette.border, lineWidth: 1)
            )
        }

        /// Status and the parent guide on the left, the PIN pad on the right: no sheet on iPad.
        func padKidsDetail(wide: Bool) -> some View {
            ScrollView {
                padPage {
                    if wide {
                        HStack(alignment: .top, spacing: 24) {
                            VStack(spacing: 18) {
                                kidsStatusCard(showsActions: false)
                                parentGuideCard
                            }
                            padPINPanel
                                .frame(width: 400)
                        }
                    } else {
                        kidsStatusCard(showsActions: false)
                        padPINPanel
                        parentGuideCard
                    }
                }
            }
        }

        var padPINPanel: some View {
            Group {
                if store.isKidsLocked {
                    padPINPad(.unlock)
                } else if !store.hasConfiguredPIN {
                    if isPro {
                        padPINPad(.createNew)
                    } else {
                        kidsActionButton("Upgrade to Pro to Use Kids Lock", id: "kids.setPIN", primary: true) {
                            requirePro(for: .kidsLock) { activePINMode = .createNew }
                        }
                    }
                } else if padRemovingPIN {
                    padPINPad(.removePIN, onClose: { padRemovingPIN = false })
                } else {
                    padPINReadyPanel
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }

        func padPINPad(_ mode: PINPadMode, onClose: (() -> Void)? = nil) -> some View {
            PINPadSheet(
                mode: mode,
                remainingPauseSeconds: { store.remainingPINPauseSeconds(at: $0) },
                embedded: true,
                onClose: onClose
            ) { pin in
                handlePIN(pin, for: mode)
            }
            .frame(minHeight: 620)
            .id(mode.id)
        }

        /// A PIN exists and the switches are unlocked: offer to lock, or to remove the PIN.
        var padPINReadyPanel: some View {
            VStack(spacing: 18) {
                Image(systemName: "lock.open.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(SaneBarPalette.teal)
                Text("Your PIN is set")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white)
                Text("Lock the switches now. Only your PIN unlocks them again.")
                    .font(.system(size: 17))
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                kidsActionButton("Lock Now", id: "kids.lockNow", primary: true) { _ = store.lockWithExistingPIN() }
                kidsActionButton("Remove PIN", id: "kids.removePIN", primary: false) { padRemovingPIN = true }
            }
            .padding(28)
            .frame(maxWidth: .infinity, minHeight: 380)
            .background(SaneBarPalette.navyGradient)
        }

        func padSetupDetail(wide: Bool) -> some View {
            ScrollView {
                padPage {
                    if wide {
                        HStack(alignment: .top, spacing: 24) {
                            safariSetupCard
                            VStack(spacing: 18) {
                                setupGuideCard
                                savedOnDeviceCard
                                privacyAboutCard
                            }
                        }
                    } else {
                        safariSetupCard
                        setupGuideCard
                        savedOnDeviceCard
                        privacyAboutCard
                    }
                }
            }
        }
    }
#endif
