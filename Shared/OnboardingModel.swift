import Foundation

/// The screens of the first-run setup guide, in the order people see them.
public enum OnboardingStep: Int, CaseIterable, Sendable {
    case welcome
    case sites
    case turnOn
    case privacy
    case allSet

    public var next: OnboardingStep? { OnboardingStep(rawValue: rawValue + 1) }
    public var previous: OnboardingStep? { OnboardingStep(rawValue: rawValue - 1) }
    public var isLast: Bool { next == nil }
}

/// One of the six sites SaneBar works on and what it hides there.
public struct OnboardingSite: Equatable, Sendable {
    public let name: String
    public let hides: String
    public let symbol: String

    public static let all: [OnboardingSite] = [
        .init(name: "YouTube", hides: "Shorts", symbol: "play.rectangle.fill"),
        .init(name: "Instagram", hides: "Reels", symbol: "camera.fill"),
        .init(name: "Facebook", hides: "Facebook Reels", symbol: "person.2.fill"),
        .init(name: "X", hides: "The For You tab", symbol: "bubble.left.fill"),
        .init(name: "Reddit", hides: "The home feed", symbol: "text.bubble.fill"),
        .init(name: "LinkedIn", hides: "The home feed", symbol: "briefcase.fill")
    ]
}

/// Launch arguments that let a tester open the guide directly. Read from the raw argument list.
///   -SANEBAR_FORCE_ONBOARDING 1       show the guide even if it was already finished
///   -SANEBAR_ONBOARDING_STEP N        open at step N (0 based)
///   -SANEBAR_FAKE_EXTENSION_ENABLED 1 pretend Safari reports the extension as on
/// Debug builds only: a Release build ignores every one of them, so the shipped app has no hidden switches.
/// `SaneBarStore` reads one more, also debug-only: `-SANEBAR_FAKE_SAFARI_QUERY on|off|none` stands in for
/// Safari's state query itself, so the guide's state logic runs for real (see `FakeSafariQuery`).
public struct OnboardingLaunchOptions: Equatable, Sendable {
    public var forceShow = false
    public var startStep: OnboardingStep = .welcome
    public var fakeExtensionEnabled = false

    public init() {}

    public init(arguments: [String]) {
        #if DEBUG
        func value(_ key: String) -> String? {
            guard let i = arguments.firstIndex(of: key), arguments.indices.contains(i + 1) else { return nil }
            return arguments[i + 1]
        }
        func isOn(_ v: String?) -> Bool { ["1", "true", "yes"].contains((v ?? "").lowercased()) }
        forceShow = isOn(value("-SANEBAR_FORCE_ONBOARDING"))
        fakeExtensionEnabled = isOn(value("-SANEBAR_FAKE_EXTENSION_ENABLED"))
        if let raw = value("-SANEBAR_ONBOARDING_STEP"), let n = Int(raw), let step = OnboardingStep(rawValue: n) {
            startStep = step
            forceShow = true
        }
        #endif
    }
}

/// The show-once flag, kept in the shared app-group defaults.
public enum OnboardingProgress {
    public static let completedKey = "sanebar.onboarding.completed.v1"

    public static func shouldShow(defaults: UserDefaults, options: OnboardingLaunchOptions = .init()) -> Bool {
        options.forceShow || !defaults.bool(forKey: completedKey)
    }

    public static func markCompleted(defaults: UserDefaults) {
        defaults.set(true, forKey: completedKey)
    }
}
