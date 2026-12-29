import SwiftUI
#if !SETAPP
import StoreKit

struct PaywallView: View {
    @Bindable var entitlementManager: SaneBarEntitlementManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 24) {
                    freeSection
                    proSection
                    purchaseSection
                }
                .padding(24)
            }
            .background(SaneBarPalette.surface)
        }
        #if os(macOS)
        .frame(minWidth: 480, maxWidth: 560, minHeight: 560, maxHeight: 720)
        #endif
        // The load at launch fails when the app starts offline.
        .task { await entitlementManager.loadProducts() }
    }

    private var header: some View {
        VStack(spacing: 12) {
            HStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(Color.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("paywall.close")
                .padding(16)
            }

            SaneBarLogoMark(size: 56)

            Text("Upgrade to SaneBar Pro")
                .font(.system(size: 24, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.white)

            Text("One-time purchase for Mac, iPhone & iPad")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.8))

            Spacer().frame(height: 8)
        }
        .frame(maxWidth: .infinity)
        .background(SaneBarPalette.navyGradient)
    }

    private var freeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Free Forever", systemImage: "checkmark.seal.fill")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(SaneBarPalette.navy)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(SaneBarEntitlementManager.freeFeatures, id: \.self) { feature in
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(SaneBarPalette.tealLink)
                        Text(feature)
                            .font(.system(size: 14))
                            .foregroundStyle(SaneBarPalette.inkMuted)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(SaneBarPalette.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(SaneBarPalette.border, lineWidth: 1)
        )
    }

    private var proSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("SaneBar Pro", systemImage: "star.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(SaneBarPalette.teal)
                Spacer()
                if let product = entitlementManager.proProduct {
                    Text(product.displayPrice)
                        .font(.system(size: 17, weight: .heavy))
                        .foregroundStyle(SaneBarPalette.teal)
                }
            }

            Text("Everything in Free, plus:")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.7))

            VStack(alignment: .leading, spacing: 8) {
                ForEach(SaneBarEntitlementManager.proOnlyFeatures, id: \.self) { feature in
                    HStack(spacing: 10) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(SaneBarPalette.teal)
                        Text(feature)
                            .font(.system(size: 14))
                            .foregroundStyle(Color.white)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(SaneBarPalette.navyGradient)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var purchaseSection: some View {
        VStack(spacing: 16) {
            if let errorMessage = entitlementManager.errorMessage {
                Text(errorMessage)
                    .font(.system(size: 13))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Button {
                Task {
                    do {
                        let purchased = try await entitlementManager.purchase()
                        if purchased {
                            dismiss()
                        }
                    } catch {
                        // Error is already set in entitlementManager
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if entitlementManager.purchaseInProgress {
                        ProgressView()
                            .controlSize(.small)
                            #if os(macOS)
                            .scaleEffect(0.7)
                            #endif
                    }
                    if let product = entitlementManager.proProduct {
                        Text("Upgrade for \(product.displayPrice)")
                    } else {
                        Text("Loading...")
                    }
                }
                .font(.system(size: 17, weight: .bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(SaneBarPalette.teal)
                .foregroundStyle(SaneBarPalette.navyDeep)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(entitlementManager.proProduct == nil || entitlementManager.purchaseInProgress)

            Button {
                Task {
                    await entitlementManager.restorePurchases()
                    if entitlementManager.isPro {
                        dismiss()
                    }
                }
            } label: {
                Text("Restore Purchases")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SaneBarPalette.tealLink)
            }
            .buttonStyle(.plain)
            .disabled(entitlementManager.purchaseInProgress)

            Text("One-time purchase. No subscription. Family Sharing included.")
                .font(.system(size: 13))
                .foregroundStyle(SaneBarPalette.inkMuted)
                .multilineTextAlignment(.center)
        }
    }
}

#Preview {
    PaywallView(entitlementManager: SaneBarEntitlementManager())
}

#endif
