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
    let onComplete: (String) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var entry: String = ""
    @State private var firstEntry: String?
    @State private var errorMessage: String?

    private let rows: [[String]] = [
        ["1", "2", "3"],
        ["4", "5", "6"],
        ["7", "8", "9"],
        ["", "0", "⌫"]
    ]

    var body: some View {
        ZStack {
            SaneBarPalette.navyGradient.ignoresSafeArea()

            VStack(spacing: 22) {
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(SaneBarPalette.teal)
                        .font(.system(size: 15, weight: .semibold))
                        .buttonStyle(.plain)
                }

                VStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(SaneBarPalette.teal)

                    Text(firstEntry == nil ? mode.title : "Confirm Your 4-Digit PIN")
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white)
                        .multilineTextAlignment(.center)

                    Text(firstEntry == nil ? mode.subtitle : "Enter the same 4 digits one more time.")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.white)
                        .multilineTextAlignment(.center)
                }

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

                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SaneBarPalette.teal)
                        .transition(.opacity)
                } else {
                    Text(" ").font(.system(size: 13))
                }

                VStack(spacing: 12) {
                    ForEach(rows, id: \.self) { row in
                        HStack(spacing: 18) {
                            ForEach(row, id: \.self) { key in
                                keyButton(key)
                            }
                        }
                    }
                }
                Spacer(minLength: 8)
            }
            .padding(24)
        }
        .frame(minWidth: 340, minHeight: 470)
    }

    @ViewBuilder
    private func keyButton(_ key: String) -> some View {
        if key.isEmpty {
            Color.clear.frame(width: 68, height: 68)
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
                .frame(width: 68, height: 68)
            }
            .buttonStyle(.plain)
        }
    }

    private func handleTap(_ key: String) {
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
                    if onComplete(entry) {
                        dismiss()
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
            if onComplete(entry) {
                dismiss()
            } else {
                errorMessage = "Incorrect PIN. Try again."
                entry = ""
            }
        }
    }
}
