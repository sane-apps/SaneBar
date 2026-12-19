import SwiftUI

enum PINPadMode: Identifiable {
    case createNew
    case unlock
    case removePIN

    var id: String {
        switch self {
        case .createNew: return "createNew"
        case .unlock: return "unlock"
        case .removePIN: return "removePIN"
        }
    }

    var title: String {
        switch self {
        case .createNew: return "Create 4-Digit Kids Lock PIN"
        case .unlock: return "Enter PIN to Unlock"
        case .removePIN: return "Enter Current PIN to Remove"
        }
    }

    var subtitle: String {
        switch self {
        case .createNew: return "Stored safely in your device Keychain so toggles stay locked."
        case .unlock: return "Unlock SaneBar switches on this device."
        case .removePIN: return "Confirm your current PIN before clearing Kids Lock."
        }
    }
}

struct PINPadSheet: View {
    let mode: PINPadMode
    let remainingPauseSeconds: (Date) -> TimeInterval
    let onComplete: (String) -> PINVerificationResult
    /// Built into a pane (iPad Kids Lock) instead of shown as a sheet: no sheet to close, larger keys.
    var embedded = false
    /// Built-in pad only: called when the pad is cancelled or the PIN is accepted. When set, the pad shows "Cancel".
    var onClose: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var entry: String = ""
    @State private var firstEntry: String?
    @State private var errorMessage: String?

    init(
        mode: PINPadMode,
        remainingPauseSeconds: @escaping (Date) -> TimeInterval = { _ in 0 },
        embedded: Bool = false,
        onClose: (() -> Void)? = nil,
        onComplete: @escaping (String) -> PINVerificationResult
    ) {
        self.mode = mode
        self.remainingPauseSeconds = remainingPauseSeconds
        self.embedded = embedded
        self.onClose = onClose
        self.onComplete = onComplete
    }

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// An iPhone on its side is too short for the words above the keys, so they sit side by side.
    private var isShort: Bool {
        #if os(iOS)
        return verticalSizeClass == .compact
        #else
        return false
        #endif
    }

    private var keySize: CGFloat { embedded ? 80 : (isShort ? 54 : 68) }

    /// A sheet closes itself; a built-in pad stays and the screen around it shows the new state.
    private func close() {
        if embedded {
            entry = ""
            firstEntry = nil
            errorMessage = nil
            onClose?()
        } else {
            dismiss()
        }
    }

    private let rows: [[String]] = [
        ["1", "2", "3"],
        ["4", "5", "6"],
        ["7", "8", "9"],
        ["", "0", "⌫"]
    ]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let currentDate = max(context.date, Date())
            let pauseRemaining = mode == .createNew ? 0 : remainingPauseSeconds(currentDate)
            let isPaused = pauseRemaining > 0

            ZStack {
                if embedded {
                    SaneBarPalette.navyGradient
                } else {
                    SaneBarPalette.navyGradient.ignoresSafeArea()
                }

                VStack(spacing: isShort ? 14 : 22) {
                    if !embedded || onClose != nil {
                        HStack {
                            Spacer()
                            Button("Cancel") { close() }
                                .foregroundStyle(SaneBarPalette.teal)
                                .font(.system(size: embedded ? 17 : 15, weight: .semibold))
                                .frame(minHeight: embedded ? 44 : nil)
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("pin.cancel")
                        }
                    }

                    let layout = isShort ? AnyLayout(HStackLayout(spacing: 32)) : AnyLayout(VStackLayout(spacing: 14))
                    layout {
                        VStack(spacing: 22) {
                            VStack(spacing: 8) {
                                Image(systemName: "lock.shield.fill")
                                    .font(.system(size: 36))
                                    .foregroundStyle(SaneBarPalette.teal)

                                Text(firstEntry == nil ? mode.title : "Confirm Your 4-Digit PIN")
                                    .font(.system(size: 21, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color.white)
                                    .multilineTextAlignment(.center)

                                // The taller of the two lines holds the space, so the keys stay put between the two steps.
                                ZStack(alignment: .top) {
                                    subtitleLine(mode.subtitle).hidden()
                                    subtitleLine(firstEntry == nil ? mode.subtitle : "Enter the same 4 digits one more time.")
                                }
                            }

                            VStack(spacing: 6) {
                                HStack(spacing: 18) {
                                    ForEach(0..<4, id: \.self) { index in
                                        Circle()
                                            .fill(index < entry.count ? SaneBarPalette.teal : Color.white.opacity(0.18))
                                            .frame(width: 16, height: 16)
                                            .overlay(
                                                Circle()
                                                    .stroke(SaneBarPalette.teal.opacity(0.6), lineWidth: 1.5)
                                            )
                                            .scaleEffect(index < entry.count ? 1.12 : 1.0)
                                            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: entry.count)
                                    }
                                }
                                .padding(.vertical, 6)

                                Group {
                                    if isPaused {
                                        Text("Too many wrong PINs. Try again in \(KidsLockPINManager.formatPauseDuration(pauseRemaining)).")
                                    } else {
                                        Text(errorMessage ?? " ")
                                    }
                                }
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(SaneBarPalette.teal)
                                .multilineTextAlignment(.center)
                                .frame(minHeight: 36)
                                .transition(.opacity)
                            }
                        }
                        .frame(maxWidth: .infinity)

                        VStack(spacing: isShort ? 8 : 12) {
                            ForEach(rows, id: \.self) { row in
                                HStack(spacing: 18) {
                                    ForEach(row, id: \.self) { key in
                                        keyButton(key, disabled: isPaused)
                                    }
                                }
                            }
                        }
                    }
                    // Built into a pane, the pad sits in the middle of its card, so the space above and below matches.
                    if !embedded { Spacer(minLength: 8) }
                }
                .padding(isShort ? 16 : 24)
            }
        }
        .frame(minWidth: 340, minHeight: isShort ? nil : 470)
    }

    private func subtitleLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(Color.white)
            .multilineTextAlignment(.center)
            // On a small iPhone the sheet is tight and the line was cut short instead of wrapping.
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func keyButton(_ key: String, disabled: Bool) -> some View {
        if key.isEmpty {
            Color.clear.frame(width: keySize, height: keySize)
        } else {
            Button {
                handleTap(key)
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.10))
                        .overlay(
                            Circle().stroke(SaneBarPalette.teal.opacity(0.32), lineWidth: 1)
                        )
                    if key == "⌫" {
                        Image(systemName: "delete.left.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(SaneBarPalette.teal)
                    } else {
                        Text(key)
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.white)
                    }
                }
                .frame(width: keySize, height: keySize)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(key == "⌫" ? "pin.key.delete" : "pin.key.\(key)")
            .disabled(disabled)
            .opacity(disabled ? 0.35 : 1.0)
        }
    }

    private func handleTap(_ key: String) {
        if mode != .createNew, remainingPauseSeconds(Date()) > 0 {
            return
        }
        errorMessage = nil
        if key == "⌫" {
            if !entry.isEmpty { entry.removeLast() }
            return
        }
        guard entry.count < 4 else { return }
        entry.append(key)
        guard entry.count == 4 else { return }

        switch mode {
        case .createNew:
            if let first = firstEntry {
                if first == entry {
                    if onComplete(entry) == .verified {
                        close()
                    } else {
                        errorMessage = "Could not save PIN in Keychain. Try again."
                        entry = ""
                        firstEntry = nil
                    }
                } else {
                    errorMessage = "PINs did not match. Start again."
                    entry = ""
                    firstEntry = nil
                }
            } else {
                firstEntry = entry
                entry = ""
            }

        case .unlock, .removePIN:
            switch onComplete(entry) {
            case .verified:
                close()
            case .paused:
                errorMessage = nil
                entry = ""
            case .incorrect(let failedAttempts, let pauseSeconds):
                if pauseSeconds != nil {
                    errorMessage = nil
                } else {
                    let remainingTries = max(1, KidsLockPINManager.maxAttemptsBeforePause - failedAttempts)
                    let noun = remainingTries == 1 ? "try" : "tries"
                    errorMessage = "Incorrect PIN. \(remainingTries) \(noun) left before a pause."
                }
                entry = ""
            case .invalidOrNotConfigured:
                errorMessage = "Incorrect PIN. Try again."
                entry = ""
            }
        }
    }
}
