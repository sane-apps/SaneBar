import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// First-run setup guide: one idea per screen, big symbols, Back/Next, progress dots, Skip.
struct OnboardingView: View {
    @Bindable var store: SaneBarStore
    var options: OnboardingLaunchOptions
    var onFinish: () -> Void

    @State private var step: OnboardingStep
    @State private var iosConfirmed = false
    @State private var celebrate = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// iPhone, or an iPad in a narrow Split View: the buttons span the screen so a thumb reaches them.
    private var isCompact: Bool {
        #if os(iOS)
        return horizontalSizeClass == .compact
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
            VStack(spacing: 18) {
                topBar
                ScrollView {
                    VStack(spacing: 20) { content }
                        .frame(maxWidth: 560)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 12)
                        .frame(maxWidth: .infinity)
                }
                dots
                bottomBar
            }
            .padding(.vertical, 20)
        }
        .onReceive(poll) { _ in
            // On iPhone and iPad this reports something only on iOS 26.2 and later; earlier it stays unknown.
            if step == .allSet { store.refreshSafariExtensionState() }
        }
        .onAppear { if step == .allSet { store.refreshSafariExtensionState() } }
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack {
            SaneBarLogoMark(size: 34)
            Spacer()
            if !step.isLast {
                Button("Skip") { finish() }
                    .buttonStyle(.plain)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(SaneBarPalette.teal)
                    .accessibilityIdentifier("onboarding.skip")
                    .accessibilityHint("Closes the setup guide. You can open it again from the Setup tab.")
            }
        }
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
                    .buttonStyle(OnboardingButtonStyle(filled: false, fullWidth: isCompact))
                    .accessibilityIdentifier("onboarding.back")
            }
            if step.isLast {
                Button("Done") { finish() }
                    .buttonStyle(OnboardingButtonStyle(filled: true, fullWidth: isCompact))
                    .accessibilityIdentifier("onboarding.done")
            } else {
                Button(step == .welcome ? "Let's go" : "Next") { go(step.next) }
                    .buttonStyle(OnboardingButtonStyle(filled: true, fullWidth: isCompact))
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

    private func hero(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 76, weight: .semibold))
            .foregroundStyle(SaneBarPalette.teal)
            .shadow(color: SaneBarPalette.teal.opacity(0.5), radius: 14)
            .padding(.top, 12)
            .accessibilityHidden(true)
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.largeTitle.weight(.bold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .accessibilityAddTraits(.isHeader)
    }

    private func body(_ text: String) -> some View {
        Text(text)
            .font(.title3)
            .foregroundStyle(Color.white.opacity(0.92))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            hero("sparkles")
            title("Hello! Let's bring some sanity to Safari.")
            body("SaneBar hides the endless scroll: Shorts, Reels, and home feeds on the six sites that pull you in.")
        }
    }

    private var sites: some View {
        VStack(spacing: 16) {
            title("Six sites. Calmer.")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                ForEach(OnboardingSite.all, id: \.name) { site in
                    VStack(spacing: 8) {
                        Image(systemName: site.symbol)
                            .font(.title)
                            .foregroundStyle(SaneBarPalette.teal)
                        Text(site.name).font(.headline).foregroundStyle(.white)
                        Text("Hides: \(site.hides)").font(.subheadline)
                            .foregroundStyle(Color.white.opacity(0.88))
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 112)
                    .padding(12)
                    .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func numbered(_ n: Int, _ symbol: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(SaneBarPalette.teal).frame(width: 36, height: 36)
                Text("\(n)").font(.headline).foregroundStyle(SaneBarPalette.navyDeep)
            }
            .accessibilityHidden(true)
            Image(systemName: symbol).font(.title2).foregroundStyle(SaneBarPalette.teal).frame(width: 30)
                .accessibilityHidden(true)
            Text(text).font(.body).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(n): \(text)")
    }

    private var turnOn: some View {
        VStack(spacing: 14) {
            hero("switch.2")
            title("Turn it on")
            #if os(macOS)
            numbered(1, "safari", "Open Safari, then choose Safari > Settings > Extensions.")
            numbered(2, "checkmark.square.fill", "Tick SaneBar.")
            numbered(3, "globe", "Allow it on the six sites, or pick Always Allow on Every Website.")
            Button("Open Safari Settings") { store.openSafariExtensionPreferences() }
                .buttonStyle(OnboardingButtonStyle(filled: true))
                .accessibilityIdentifier("onboarding.openSettings")
            #else
            numbered(1, "gearshape.fill", "Open Settings > Apps > Safari > Extensions > SaneBar.")
            numbered(2, "togglepower", "Switch on Allow Extension.")
            numbered(3, "globe", "Set each of the six sites to Allow.")
            numbered(4, "textformat.size", "Or in Safari, tap the aA menu > Manage Extensions > SaneBar.")
            Button("Open Settings") { SaneBarSafariSettings.open() }
                .buttonStyle(OnboardingButtonStyle(filled: true, fullWidth: isCompact))
                .accessibilityIdentifier("onboarding.openSettings")
            #endif
        }
    }

    private var privacy: some View {
        VStack(spacing: 16) {
            hero("lock.shield.fill")
            title("About Safari's warning")
            body("Safari says SaneBar can \"read and alter webpages and see browsing history\". That is Safari's standard wording for any extension that works on websites.")
            body("SaneBar never sends anything off your device. No servers, no analytics, no account. It only hides parts of pages.")
            Link("Read our privacy promise", destination: URL(string: "https://sanebar.com/privacy")!)
                .font(.body.weight(.semibold))
                .foregroundStyle(SaneBarPalette.teal)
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
        VStack(spacing: 18) {
            ZStack {
                ForEach(0..<14, id: \.self) { i in
                    Circle()
                        .fill([SaneBarPalette.teal, Color.white, Color.yellow, Color.pink][i % 4])
                        .frame(width: 10, height: 10)
                        .offset(x: celebrate ? CGFloat(cos(Double(i) * 0.45) * 130) : 0,
                                y: celebrate ? CGFloat(sin(Double(i) * 0.9) * 90 - 20) : 0)
                        .opacity(celebrate ? 0.9 : 0)
                }
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 96))
                    .foregroundStyle(SaneBarPalette.teal)
                    .scaleEffect(celebrate ? 1 : 0.4)
            }
            .frame(height: 190)
            .accessibilityHidden(true)
            .onAppear { withAnimation(.spring(response: 0.6, dampingFraction: 0.6)) { celebrate = true } }
            title("You're all set. Go open YouTube.")
            #if os(macOS)
            Button("Open Safari") { openSafari() }
                .buttonStyle(OnboardingButtonStyle(filled: false))
                .accessibilityIdentifier("onboarding.openSafari")
            #endif
        }
    }

    #if os(macOS)
    private var waiting: some View {
        VStack(spacing: 16) {
            hero("hourglass")
            title("Waiting for Safari…")
            body("Once you tick SaneBar in Safari's Extensions settings, this screen notices on its own.")
            Button("Open Safari Settings") { store.openSafariExtensionPreferences() }
                .buttonStyle(OnboardingButtonStyle(filled: true))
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
        VStack(spacing: 16) {
            hero("hourglass")
            title("Waiting for Safari…")
            body("Once you switch SaneBar on in Settings, this screen notices on its own.")
            Button("Open Settings") { SaneBarSafariSettings.open() }
                .buttonStyle(OnboardingButtonStyle(filled: true, fullWidth: isCompact))
                .accessibilityIdentifier("onboarding.openSettings")
        }
    }

    private var iosCheck: some View {
        VStack(spacing: 16) {
            hero("questionmark.circle.fill")
            title("Did it work?")
            body("I can't see Safari's switch from here. Tell me when you've turned SaneBar on.")
            Button("I turned it on") { withAnimation { iosConfirmed = true } }
                .buttonStyle(OnboardingButtonStyle(filled: true, fullWidth: isCompact))
                .accessibilityIdentifier("onboarding.confirm")
            Button("Show me again") { go(.turnOn) }
                .buttonStyle(OnboardingButtonStyle(filled: false, fullWidth: isCompact))
                .accessibilityIdentifier("onboarding.showAgain")
        }
    }
    #endif
}

private struct OnboardingButtonStyle: ButtonStyle {
    var filled: Bool
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: fullWidth ? 50 : 44)
            .background(filled ? SaneBarPalette.teal : Color.white.opacity(0.14), in: Capsule())
            .foregroundStyle(filled ? SaneBarPalette.navyDeep : Color.white)
            .overlay(Capsule().stroke(SaneBarPalette.teal.opacity(filled ? 0 : 0.6), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}
