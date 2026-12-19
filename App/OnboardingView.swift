import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// First-run setup guide: one idea per screen, Back/Next, progress dots, Skip.
/// Dave (and his cat), the SaneBar mascot, walks the person through it: he stands at the top of
/// each screen and what he says sits in a white speech bubble below him.
struct OnboardingView: View {
    @Bindable var store: SaneBarStore
    var options: OnboardingLaunchOptions
    var onFinish: () -> Void

    @State private var step: OnboardingStep
    @State private var iosConfirmed = false
    @State private var celebrate = false
    /// A small window or a short iPhone: Dave shrinks on the screens with a list so the list fits.
    @State private var isShort = false
    /// An iPad on its side: the longest list tightens up so its button stays on screen.
    @State private var isPadShort = false
    /// Headline size in the speech bubble on iPhone and Mac; follows the person's text size setting.
    @ScaledMetric(relativeTo: .title) private var compactTitleSize: CGFloat = 27
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// iPhone, or an iPad in a narrow Split View: the buttons span the screen so a thumb reaches them.
    private var isCompact: Bool {
        #if os(iOS)
        return horizontalSizeClass == .compact
        #else
        return false
        #endif
    }

    /// An iPhone on its side: too short for Dave above his words, so he stands beside them.
    private var isSideways: Bool {
        #if os(iOS)
        return verticalSizeClass == .compact
        #else
        return false
        #endif
    }

    /// Buttons span an upright iPhone; everywhere else a full-width pill is an oversized bar.
    private var spansButtons: Bool { isCompact && !isSideways }

    /// iPad at full width: the guide uses the larger screen with iPad-sized type and buttons
    /// instead of an iPhone-sized column in the middle.
    private var isPadWide: Bool {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
        #else
        return false
        #endif
    }

    private let poll = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    init(store: SaneBarStore, options: OnboardingLaunchOptions, onFinish: @escaping () -> Void) {
        self.store = store
        self.options = options
        self.onFinish = onFinish
        _step = State(initialValue: options.startStep)
    }

    private var extensionIsOn: Bool {
        options.fakeExtensionEnabled || store.safariExtensionState == .enabled
    }

    var body: some View {
        ZStack {
            SaneBarPalette.navyGradient.ignoresSafeArea()
            VStack(spacing: isSideways ? 8 : (isShort ? 14 : 18)) {
                topBar
                GeometryReader { geo in
                    ScrollView {
                        VStack(spacing: isPadWide ? 28 : 20) { content }
                            .frame(maxWidth: isPadWide ? 820 : (isSideways ? 840 : 512))
                            .padding(.horizontal, 24)
                            .padding(.top, scrollFade)
                            .padding(.bottom, max(scrollFade, 12))
                            // On iPad the content sits in the middle of the screen, not under the top bar.
                            .frame(maxWidth: .infinity, minHeight: isPadWide ? geo.size.height : nil)
                    }
                    .mask { scrollMask }
                    .onChange(of: geo.size.height, initial: true) { _, height in
                        isShort = !isPadWide && height < 470
                        isPadShort = isPadWide && height < 850
                    }
                }
                dots
                bottomBar
            }
            .padding(.vertical, isSideways ? 10 : 20)
        }
        .onReceive(poll) { _ in
            // On iPhone and iPad this reports something only on iOS 26.2 and later; earlier it stays unknown.
            if step == .allSet { store.refreshSafariExtensionState() }
        }
        .onAppear { if step == .allSet { store.refreshSafariExtensionState() } }
    }

    // MARK: Chrome

    /// On iPhone and iPad a page that scrolls fades out at its edges instead of being cut off square.
    private var scrollFade: CGFloat {
        #if os(iOS)
        return 14
        #else
        return 0
        #endif
    }

    private var scrollMask: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: scrollFade)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: scrollFade)
        }
    }

    private var topBar: some View {
        HStack(spacing: isPadWide ? 14 : 10) {
            SaneBarLogoMark(size: isPadWide ? 46 : 34)
            SaneBarWordmark(size: isPadWide ? 28 : 21)
            Spacer()
            if !step.isLast {
                Button("Skip") { finish() }
                    .buttonStyle(.plain)
                    .font(isPadWide ? .system(size: 22, weight: .semibold) : .body.weight(.semibold))
                    .foregroundStyle(SaneBarPalette.teal)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("onboarding.skip")
                    .accessibilityHint("Closes the setup guide. You can open it again from the Setup tab.")
            }
        }
        // The last screen has no Skip; keep the bar the same height so the logo does not jump.
        .frame(minHeight: 44)
        .padding(.horizontal, 24)
    }

    private var dots: some View {
        HStack(spacing: 8) {
            ForEach(OnboardingStep.allCases, id: \.rawValue) { s in
                Capsule()
                    .fill(s == step ? SaneBarPalette.teal : Color.white.opacity(0.35))
                    .frame(width: s == step ? 26 : 9, height: 9)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step.rawValue + 1) of \(OnboardingStep.allCases.count)")
    }

    private var bottomBar: some View {
        HStack(spacing: 14) {
            if step.previous != nil {
                Button("Back") { go(step.previous) }
                    .buttonStyle(OnboardingButtonStyle(filled: false, fullWidth: spansButtons, large: isPadWide))
                    .accessibilityIdentifier("onboarding.back")
            }
            if step.isLast {
                Button("Done") { finish() }
                    .buttonStyle(OnboardingButtonStyle(filled: true, fullWidth: spansButtons, large: isPadWide))
                    .accessibilityIdentifier("onboarding.done")
            } else {
                Button(step == .welcome ? "Let's go" : "Next") { go(step.next) }
                    .buttonStyle(OnboardingButtonStyle(filled: true, fullWidth: spansButtons, large: isPadWide))
                    .accessibilityIdentifier("onboarding.next")
            }
        }
        .padding(.horizontal, 24)
    }

    private func go(_ target: OnboardingStep?) {
        guard let target else { return }
        withAnimation(.easeInOut(duration: 0.25)) { step = target }
        if target == .allSet { store.refreshSafariExtensionState() }
    }

    private func finish() {
        OnboardingProgress.markCompleted(defaults: SaneBarSharedStorage.defaults())
        onFinish()
    }

    // MARK: Screens

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome: welcome
        case .sites: sites
        case .turnOn: turnOn
        case .privacy: privacy
        case .allSet: allSet
        }
    }

    // MARK: Dave and his speech bubble

    private enum Pose: String {
        case wave = "DaveWave"
        case present = "DavePresent"
        case phone = "DavePhone"
        case reassure = "DaveReassure"
        case celebrate = "DaveCelebrate"
    }

    /// Dave is smaller on the screens that carry a list, so the list fits without scrolling.
    private func mascotHeight(small: Bool, tight: Bool = false) -> CGFloat {
        if isPadWide {
            if tight && isPadShort { return 150 }
            return small ? 250 : 320
        }
        if isSideways { return 140 }
        // `tight` is for the one screen with the longest list, so its button stays on screen on an iPhone.
        if tight && isCompact { return 100 }
        if small && isShort { return 100 }
        return small ? 140 : 200
    }

    private func mascot(_ pose: Pose, small: Bool = false, tight: Bool = false) -> some View {
        let height = mascotHeight(small: small, tight: tight)
        return Image(pose.rawValue)
            .resizable()
            .scaledToFit()
            .frame(height: height)
            // A hairline of light so the navy hoodie stands off the navy background.
            .shadow(color: Color.white.opacity(0.85), radius: 1)
            .background {
                Circle()
                    .fill(RadialGradient(
                        colors: [SaneBarPalette.teal.opacity(0.42), SaneBarPalette.teal.opacity(0.14), SaneBarPalette.teal.opacity(0)],
                        center: .center, startRadius: 0, endRadius: height * 0.5
                    ))
                    .frame(width: height, height: height)
            }
            .accessibilityHidden(true)
    }

    private func bubble<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: isPadWide ? (isPadShort ? 14 : 18) : 12) { content() }
            .padding(.horizontal, isPadWide ? 30 : 18)
            .padding(.vertical, isPadWide ? 28 : 18)
            .frame(maxWidth: .infinity)
            .background(Color.white, in: RoundedRectangle(cornerRadius: isPadWide ? 30 : 24, style: .continuous))
            .overlay(alignment: isSideways ? .topLeading : .top) {
                // Points up at Dave, or left at him when he stands beside the bubble.
                BubbleTail()
                    .fill(Color.white)
                    .frame(width: 30, height: 15)
                    .rotationEffect(.degrees(isSideways ? -90 : 0))
                    .offset(x: isSideways ? -21.5 : 0, y: isSideways ? 50 : -14)
                    .accessibilityHidden(true)
            }
            .compositingGroup()
            .shadow(color: Color.black.opacity(0.35), radius: 16, y: 10)
            .padding(isSideways ? .leading : .top, 14)
    }

    /// One guide screen: Dave on top, what he says in the bubble under him.
    private func scene<Content: View>(_ pose: Pose, small: Bool = false, tight: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
        sceneLayout {
            mascot(pose, small: small, tight: tight)
            bubble(content)
        }
    }

    private var sceneLayout: AnyLayout {
        isSideways ? AnyLayout(HStackLayout(alignment: .top, spacing: 6)) : AnyLayout(VStackLayout(spacing: 0))
    }

    /// A headline in the bubble. `chip` is the one word drawn as a tilted navy block in a serif italic,
    /// the way "Sanity" is drawn on sanebar.com; `tail` is any text after it.
    private func title(_ lead: String, chip: String? = nil, _ tail: String = "") -> some View {
        let size: CGFloat = isPadWide ? 40 : compactTitleSize
        let leadWords = lead.split(separator: " ").map(String.init)
        let tailWords = tail.split(separator: " ").map(String.init)
        let spoken = ([lead] + [chip].compactMap { $0 } + (tail.isEmpty ? [] : [tail])).joined(separator: " ")
        return CenteredFlow(spacing: size * 0.24, lineSpacing: size * 0.14) {
            ForEach(Array(leadWords.enumerated()), id: \.offset) { _, word in titleWord(word, size) }
            if let chip { chipWord(chip, size) }
            ForEach(Array(tailWords.enumerated()), id: \.offset) { _, word in titleWord(word, size) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits([.isHeader, .isStaticText])
    }

    private func titleWord(_ word: String, _ size: CGFloat) -> some View {
        Text(word)
            .font(.system(size: size, weight: .heavy))
            .foregroundStyle(SaneBarPalette.navy)
            .lineLimit(1)
            .fixedSize()
    }

    private func chipWord(_ word: String, _ size: CGFloat) -> some View {
        Text(word)
            .font(.system(size: size * 1.04, weight: .bold, design: .serif))
            .italic()
            .foregroundStyle(SaneBarPalette.teal)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, size * 0.26)
            .padding(.bottom, size * 0.05)
            .background(SaneBarPalette.navyGradient, in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .rotationEffect(.degrees(-1.5))
    }

    private func body(_ text: String) -> some View {
        Text(text)
            .font(isPadWide ? .system(size: 25, weight: .medium) : .title3.weight(.medium))
            .foregroundStyle(SaneBarPalette.navy)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var tile: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    private var welcome: some View {
        scene(.wave) {
            title("Hi, I'm Dave. Let's bring some", chip: "sanity", "to\u{00A0}Safari.")
            body("I opened YouTube for one video. It was 2 AM when I looked up. My cat, Mr.\u{00A0}Sane, was not impressed. SaneBar hides Shorts, Reels, and home feeds on the six sites that pull you in.")
        }
    }

    /// Six tiles make even rows of two or three; an iPhone on its side is wide enough for four, which left two over.
    private var siteColumns: [GridItem] {
        let gap: CGFloat = isPadWide ? 14 : 10
        if isSideways { return Array(repeating: GridItem(.flexible(), spacing: gap), count: 3) }
        return [GridItem(.adaptive(minimum: isPadWide ? 210 : 128), spacing: gap)]
    }

    /// Upright on an iPhone, every tile is as tall as one with two lines, so all three rows match.
    private var tileMinHeight: CGFloat {
        if isPadWide { return 126 }
        #if os(iOS)
        return isSideways ? 84 : 94
        #else
        return 84
        #endif
    }

    private var sites: some View {
        scene(.present, small: true) {
            title("Six sites.", chip: "Calmer.")
            LazyVGrid(columns: siteColumns, spacing: isPadWide ? 14 : 10) {
                ForEach(OnboardingSite.all, id: \.name) { site in
                    VStack(spacing: 5) {
                        Image(systemName: site.symbol)
                            .font(isPadWide ? .system(size: 34) : .title2)
                            .foregroundStyle(SaneBarPalette.navy)
                            // One height for every symbol, so the names line up across a row.
                            .frame(height: isPadWide ? 40 : 24)
                        Text(site.name).font(isPadWide ? .system(size: 24, weight: .bold) : .headline).foregroundStyle(SaneBarPalette.navy)
                        Text("Hides: \(site.hides)").font(isPadWide ? .system(size: 20) : tileDetailFont)
                            .foregroundStyle(SaneBarPalette.navy)
                            .multilineTextAlignment(.center)
                    }
                    // Filling the row keeps the tiles beside each other the same height when one of them wraps.
                    .frame(maxWidth: .infinity, minHeight: tileMinHeight, maxHeight: .infinity)
                    .padding(.horizontal, isPadWide ? 14 : 4)
                    .padding(.vertical, isPadWide ? 14 : 8)
                    .background(SaneBarPalette.surface, in: tile)
                    .overlay(tile.stroke(SaneBarPalette.border, lineWidth: 1))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// The Mac's subheadline is 11 points, too small to read comfortably.
    private var tileDetailFont: Font {
        #if os(macOS)
        return .body
        #else
        return .subheadline
        #endif
    }

    private func numbered(_ n: Int, _ symbol: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(SaneBarPalette.navy).frame(width: isPadWide ? 46 : 32, height: isPadWide ? 46 : 32)
                Text("\(n)").font(isPadWide ? .system(size: 23, weight: .bold) : .headline).foregroundStyle(SaneBarPalette.teal)
            }
            .accessibilityHidden(true)
            // The symbol is decoration; on a narrow iPhone the words need its room.
            if !isCompact {
                Image(systemName: symbol).font(isPadWide ? .system(size: 28) : .title3).foregroundStyle(SaneBarPalette.navy)
                    .frame(width: isPadWide ? 40 : 28)
                    .accessibilityHidden(true)
            }
            Text(text).font(isPadWide ? .system(size: 24, weight: .medium) : .body.weight(.medium)).foregroundStyle(SaneBarPalette.navy)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(isPadWide ? (isPadShort ? 14 : 18) : (isCompact ? 10 : (isShort ? 8 : 12)))
        .background(SaneBarPalette.surface, in: tile)
        .overlay(tile.stroke(SaneBarPalette.border, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(n): \(text)")
    }

    private var turnOn: some View {
        scene(.phone, small: true, tight: true) {
            title("Turn it", chip: "on")
            #if os(macOS)
            numbered(1, "safari", "Open Safari, then choose Safari\u{00A0}> Settings\u{00A0}> Extensions.")
            numbered(2, "checkmark.square.fill", "Tick SaneBar.")
            numbered(3, "globe", "Allow it on the six sites, or pick Always Allow on Every Website.")
            Button("Open Safari Settings") { store.openSafariExtensionPreferences() }
                .buttonStyle(OnboardingButtonStyle(filled: true, onLight: true))
                .accessibilityIdentifier("onboarding.openSettings")
            #else
            numbered(1, "gearshape.fill", "Open Settings\u{00A0}> Apps\u{00A0}> Safari\u{00A0}> Extensions\u{00A0}> SaneBar.")
            numbered(2, "togglepower", "Switch on Allow Extension.")
            numbered(3, "globe", "Set each of the six sites to Allow.")
            numbered(4, "textformat.size", "Or in Safari, tap the aA menu\u{00A0}> Manage Extensions\u{00A0}> SaneBar.")
            Button("Open Settings") { SaneBarSafariSettings.open() }
                .buttonStyle(OnboardingButtonStyle(filled: true, fullWidth: spansButtons, large: isPadWide, onLight: true))
                .accessibilityIdentifier("onboarding.openSettings")
            #endif
        }
    }

    private var privacy: some View {
        scene(.reassure, small: true) {
            title("About that scary", chip: "warning.")
            body("Safari says SaneBar can \"read and alter webpages and see browsing history\". That is Safari's standard wording for any extension that works on websites.")
            #if SETAPP
            body("SaneBar never sends the pages you visit or your settings off your device. It only tells Setapp that the app is being used.")
            #else
            body("SaneBar never sends anything off your device. No servers, no analytics, no account. It only hides parts of pages.")
            #endif
            Link("Read our privacy promise", destination: URL(string: "https://sanebar.com/privacy")!)
                .font(isPadWide ? .system(size: 24, weight: .semibold) : .body.weight(.semibold))
                .foregroundStyle(SaneBarPalette.tealLink)
                .frame(minHeight: 44)
        }
    }

    private var allSet: some View {
        VStack(spacing: 18) {
            #if os(macOS)
            if extensionIsOn { celebration } else { waiting }
            #else
            // iOS 26.2 and later report the switch, so the screen can notice on its own.
            // Earlier systems cannot, so there the person tells us.
            if extensionIsOn || iosConfirmed {
                celebration
            } else if store.safariExtensionState == .disabled {
                iosWaiting
            } else {
                iosCheck
            }
            #endif
        }
    }

    private var celebration: some View {
        sceneLayout {
            ZStack {
                ForEach(0..<14, id: \.self) { i in
                    Circle()
                        .fill([SaneBarPalette.teal, Color.white, Color.yellow, Color.pink][i % 4])
                        .frame(width: 10, height: 10)
                        .offset(x: celebrate ? CGFloat(cos(Double(i) * 0.45) * (isSideways ? 70 : 150)) : 0,
                                y: celebrate ? CGFloat(sin(Double(i) * 0.9) * (isSideways ? 60 : 88) - 4) : 0)
                        .opacity(celebrate ? 0.9 : 0)
                }
                .accessibilityHidden(true)
                mascot(.celebrate)
                    .scaleEffect(celebrate ? 1 : 0.6)
            }
            .onAppear { withAnimation(.spring(response: 0.6, dampingFraction: 0.6)) { celebrate = true } }
            bubble {
                title("You're all set. Go open", chip: "YouTube.")
                body("Watch your one video. Then go to bed. Mr.\u{00A0}Sane insists.")
                #if os(macOS)
                Button("Open Safari") { openSafari() }
                    .buttonStyle(OnboardingButtonStyle(filled: false, onLight: true))
                    .accessibilityIdentifier("onboarding.openSafari")
                #endif
            }
        }
    }

    #if os(macOS)
    private var waiting: some View {
        scene(.phone) {
            title("Waiting for", chip: "Safari…")
            body("Once you tick SaneBar in Safari's Extensions settings, this screen notices on\u{00A0}its\u{00A0}own.")
            Button("Open Safari Settings") { store.openSafariExtensionPreferences() }
                .buttonStyle(OnboardingButtonStyle(filled: true, onLight: true))
                .accessibilityIdentifier("onboarding.openSettings")
        }
    }

    private func openSafari() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
    #else
    private var iosWaiting: some View {
        scene(.phone) {
            title("Waiting for", chip: "Safari…")
            body("Once you switch SaneBar on in Settings, this screen notices on\u{00A0}its\u{00A0}own.")
            Button("Open Settings") { SaneBarSafariSettings.open() }
                .buttonStyle(OnboardingButtonStyle(filled: true, fullWidth: spansButtons, large: isPadWide, onLight: true))
                .accessibilityIdentifier("onboarding.openSettings")
        }
    }

    private var iosCheck: some View {
        scene(.phone) {
            title("Did it", chip: "work?")
            body("I can't see Safari's switch from here. Tell me when you've turned SaneBar\u{00A0}on.")
            // Stacked buttons share one width: the wider of the two, or the whole bubble on an upright iPhone.
            VStack(spacing: 12) {
                Button("I turned it on") { withAnimation { iosConfirmed = true } }
                    .buttonStyle(OnboardingButtonStyle(filled: true, fullWidth: true, large: isPadWide, onLight: true))
                    .accessibilityIdentifier("onboarding.confirm")
                Button("Show me again") { go(.turnOn) }
                    .buttonStyle(OnboardingButtonStyle(filled: false, fullWidth: true, large: isPadWide, onLight: true))
                    .accessibilityIdentifier("onboarding.showAgain")
            }
            .fixedSize(horizontal: !spansButtons, vertical: false)
        }
    }
    #endif
}

/// The little pointer on top of the speech bubble, aimed at Dave.
private struct BubbleTail: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Lays words out in centred lines that wrap, sharing a text baseline, so one word of a headline can
/// be a view of its own (the tilted block) instead of plain text.
private struct CenteredFlow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let d = subviews[index].dimensions(in: .unspecified)
            if !row.items.isEmpty, row.width + spacing + d.width > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.items.isEmpty ? d.width : row.width + spacing + d.width
            row.items.append(index)
            let baseline = d[.firstTextBaseline]
            row.ascent = max(row.ascent, baseline)
            row.descent = max(row.descent, d.height - baseline)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.ascent + $1.descent } + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        // A hair of slack so rounding never wraps a line that sizeThatFits kept whole.
        for row in rows(width: bounds.width + 0.5, subviews: subviews) {
            var x = bounds.minX + (bounds.width - row.width) / 2
            for index in row.items {
                let d = subviews[index].dimensions(in: .unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + row.ascent - d[.firstTextBaseline]),
                    anchor: .topLeading,
                    proposal: .unspecified
                )
                x += d.width + spacing
            }
            y += row.ascent + row.descent + lineSpacing
        }
    }
}

private struct OnboardingButtonStyle: ButtonStyle {
    var filled: Bool
    var fullWidth = false
    /// iPad-sized: bigger type and a taller, wider pill.
    var large = false
    /// Inside the white speech bubble: navy pill with teal text instead of teal on navy.
    var onLight = false

    private var fill: Color {
        if onLight { return filled ? SaneBarPalette.navy : Color.white }
        return filled ? SaneBarPalette.teal : Color.white.opacity(0.14)
    }

    private var text: Color {
        if onLight { return filled ? SaneBarPalette.teal : SaneBarPalette.navy }
        return filled ? SaneBarPalette.navyDeep : Color.white
    }

    private var stroke: Color {
        if onLight { return filled ? Color.clear : SaneBarPalette.navy }
        return SaneBarPalette.teal.opacity(filled ? 0 : 0.6)
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(large ? .system(size: 23, weight: .semibold) : .headline)
            .padding(.horizontal, large ? 40 : 22)
            .padding(.vertical, large ? 16 : 12)
            .frame(minWidth: large ? 180 : nil, maxWidth: fullWidth ? .infinity : nil, minHeight: large ? 60 : (fullWidth ? 50 : 44))
            .background(fill, in: Capsule())
            .foregroundStyle(text)
            .overlay(Capsule().stroke(stroke, lineWidth: onLight ? 1.5 : 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}
