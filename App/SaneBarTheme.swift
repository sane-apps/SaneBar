import SwiftUI

enum SaneBarPalette {
    /// Exact Deep Logo Navy (#0F1733 / #0C0D22) sampled from SaneBar branding.png
    static let navy = Color(red: 15 / 255, green: 23 / 255, blue: 51 / 255)
    static let navyDeep = Color(red: 12 / 255, green: 13 / 255, blue: 34 / 255)
    static let navyMid = Color(red: 22 / 255, green: 34 / 255, blue: 72 / 255)

    /// Exact Electric Logo Neon Teal (#62F8FF) sampled from SaneBar branding.png
    static let teal = Color(red: 98 / 255, green: 248 / 255, blue: 255 / 255)
    static let tealLink = Color(red: 13 / 255, green: 75 / 255, blue: 122 / 255)

    /// Sunlit pure bright sanctuary surfaces
    static let canvas = Color(red: 255 / 255, green: 255 / 255, blue: 255 / 255)
    static let surface = Color(red: 244 / 255, green: 248 / 255, blue: 252 / 255)
    static let border = Color(red: 220 / 255, green: 229 / 255, blue: 240 / 255)
    #if os(macOS)
    static let inkMuted = Color(red: 26 / 255, green: 49 / 255, blue: 86 / 255)
    static let activeSurface = Color(red: 230 / 255, green: 253 / 255, blue: 253 / 255)
    static let activeEdge = Color(red: 0, green: 121 / 255, blue: 132 / 255)
    #else
    static let activeSurface = canvas
    static let activeEdge = border
    static let inkMuted = Color(red: 74 / 255, green: 87 / 255, blue: 112 / 255)
    #endif
    static let switchOff = Color(red: 205 / 255, green: 215 / 255, blue: 228 / 255)

    static let navyGradient = LinearGradient(
        colors: [navyDeep, navy, navyMid],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

/// Tactile Deep Logo Navy + glowing #62F8FF thumb switch (echoes the SaneBar logo & web workbench).
struct SaneBarSwitchStyle: ToggleStyle {
    var locked: Bool = false
    /// 1 on Mac and iPhone; larger on iPad so the control matches iPad type.
    var scale: CGFloat = 1

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
            Spacer(minLength: 8)
            Button {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                    configuration.isOn.toggle()
                }
            } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        #if os(macOS)
                        .fill(configuration.isOn ? SaneBarPalette.teal : SaneBarPalette.switchOff)
                        .overlay(Capsule().stroke(configuration.isOn ? SaneBarPalette.activeEdge : SaneBarPalette.inkMuted, lineWidth: 1))
                        .shadow(color: configuration.isOn ? SaneBarPalette.teal.opacity(0.48) : .clear, radius: 5)
                        #else
                        .fill(configuration.isOn ? SaneBarPalette.navy : SaneBarPalette.switchOff)
                        #endif
                        .frame(width: 50 * scale, height: 30 * scale)
                        .overlay(
                            Capsule()
                                .stroke(
                                    configuration.isOn ? SaneBarPalette.teal.opacity(0.45) : Color.clear,
                                    lineWidth: 1
                                )
                        )

                    Circle()
                        #if os(macOS)
                        .fill(configuration.isOn ? SaneBarPalette.navyDeep : Color.white)
                        #else
                        .fill(configuration.isOn ? SaneBarPalette.teal : Color.white)
                        #endif
                        .frame(width: 24 * scale, height: 24 * scale)
                        .shadow(
                            color: configuration.isOn
                                ? SaneBarPalette.teal.opacity(0.55)
                                : Color.black.opacity(0.16),
                            radius: configuration.isOn ? 5 : 2,
                            y: 1
                        )
                        .overlay {
                            if locked {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 10 * scale, weight: .bold))
                                    #if os(macOS)
                                    .foregroundStyle(configuration.isOn ? Color.white : SaneBarPalette.navyDeep)
                                    #else
                                    .foregroundStyle(SaneBarPalette.navyDeep)
                                    #endif
                            }
                        }
                        .padding(3 * scale)
                }
                #if os(iOS)
                // The drawn switch is 30 points tall; a finger needs 44.
                .frame(minWidth: 56, minHeight: 44)
                .contentShape(Rectangle())
                #endif
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(configuration.isOn ? "On" : "Off")
        }
    }
}

/// Clean SaneBar 3-bar emblem matching the original app icon.
struct SaneBarLogoMark: View {
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(SaneBarPalette.navyGradient)
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                        .stroke(SaneBarPalette.teal.opacity(0.32), lineWidth: 1)
                )

            VStack(spacing: size * 0.11) {
                Capsule().fill(SaneBarPalette.teal).frame(width: size * 0.56, height: size * 0.10)
                Capsule().fill(SaneBarPalette.teal).frame(width: size * 0.42, height: size * 0.10)
                Capsule().fill(SaneBarPalette.teal).frame(width: size * 0.28, height: size * 0.10)
            }
            .shadow(color: SaneBarPalette.teal.opacity(0.45), radius: 4)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The SaneBar name as a wordmark for navy backgrounds: "Sane" in a serif italic, "Bar" as a
/// heavy, slightly tilted teal block. Reads to assistive tech as the plain text "SaneBar".
struct SaneBarWordmark: View {
    /// Point size of the word "Bar"; "Sane" is drawn a touch larger so the two words look the same height.
    var size: CGFloat = 21

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: size * 0.12) {
            Text("Sane")
                .font(.system(size: size * 1.14, weight: .bold, design: .serif))
                .italic()
                .foregroundStyle(Color.white)
            Text("Bar")
                .font(.system(size: size, weight: .heavy))
                .tracking(-size * 0.03)
                .foregroundStyle(SaneBarPalette.navyDeep)
                .padding(.horizontal, size * 0.24)
                .padding(.top, size * 0.03)
                .padding(.bottom, size * 0.07)
                .background(SaneBarPalette.teal, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
                .rotationEffect(.degrees(-2))
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("SaneBar")
        .accessibilityAddTraits(.isStaticText)
    }
}
