import Foundation
import Observation
#if !SETAPP
import StoreKit
#endif

/// The features that require Pro.
public enum ProFeature: String, CaseIterable, Sendable {
    case focusSchedule
    case kidsLock
    case youtubeHomeFeed
    case youtubeSidebar
    case youtubeEndScreens
    case youtubeComments
    case instagramSuggested
    case redditHomeFeed
    case linkedinHomeFeed
}

/// Why the user has Pro access. The raw value is what the app saves for its next launch and for the Safari extension.
public enum ProEntitlementReason: String, Equatable, Sendable {
    case purchased
    case grandfathered
    case setapp
    case none
}

#if !SETAPP

enum PaidVersion {
    /// Whether someone's first App Store version was a paid one; nil when that cannot be told.
    /// Mac reports a marketing version ("3.0.1"), iPhone and iPad a build number ("3005"), and Apple does not
    /// say which form crosses over. Both name the same last paid release, so either one proves a purchase.
    /// `boughtOnMac` is nil on systems that cannot say where the app was first bought.
    static func includes(_ original: String, boughtOnMac: Bool?, environment: AppStore.Environment) -> Bool? {
        // Outside production the original version is a placeholder ("1.0"), which would hide the paywall from App Review.
        guard environment == .production else { return false }
        let parts = original.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } && Int($0) != nil }),
              let first = parts.first.flatMap({ Int($0) }), first > 0 else { return nil }
        let isBuildNumber = parts.count == 1
        let isPaid = isBuildNumber ? first <= 3005 : original.compare("3.0.1", options: .numeric) != .orderedDescending
        if isPaid { return true }
        // A later version in the other platform's form may be this device's first download, not the purchase.
        if let boughtOnMac, boughtOnMac == isBuildNumber { return nil }
        return false
    }
}

extension ProEntitlementReason {
    /// `savedFor` is the Apple Account `previous` belongs to and `account` the one StoreKit verified now; nil is unknown.
    static func resolve(
        previous: Self, savedFor: String? = nil, account: String? = nil, paid: Bool?, purchased: Bool?
    ) -> Self {
        // An answer saved for another Apple Account says nothing about this one.
        let accountChanged = savedFor != nil && account != nil && savedFor != account
        let previous: Self = accountChanged ? .none : previous
        if paid == true || (paid == nil && previous == .grandfathered) { return .grandfathered }
        if purchased == true || (purchased == nil && previous == .purchased) { return .purchased }
        return .none
    }
}

/// StoreKit 2 product identifiers.
public enum SaneBarProduct: String, CaseIterable {
    case pro = "com.sanebar.app.pro"
}

@MainActor
@Observable
public final class SaneBarEntitlementManager {
    public var isPro: Bool { entitlementReason != .none }
    private var refreshID = 0
    /// Starts from the last saved answer, so a paid user who is offline keeps Pro.
    public private(set) var entitlementReason: ProEntitlementReason =
        SaneBarSharedStorage.savedProReason().flatMap(ProEntitlementReason.init(rawValue:)) ?? ProEntitlementReason.none
    public private(set) var proProduct: Product?
    public private(set) var purchaseInProgress: Bool = false
    public private(set) var errorMessage: String?

    /// Which Apple Account the saved answer is for: Apple's own ID for one account's copy of this app.
    private static let accountKey = "proAppTransactionID"
    @ObservationIgnored private var transactionListener: Task<Void, Never>?

    public init() {
        transactionListener = listenForTransactions()
        Task { await checkEntitlement() }
        Task { await loadProducts() }
    }

    deinit {
        transactionListener?.cancel()
    }

    public func loadProducts() async {
        guard proProduct == nil else { return }
        do {
            let products = try await Product.products(for: SaneBarProduct.allCases.map(\.rawValue))
            proProduct = products.first { $0.id == SaneBarProduct.pro.rawValue }
            errorMessage = proProduct == nil ? "SaneBar Pro is not available right now. Try again later." : nil
        } catch {
            errorMessage = "Failed to load products: \(error.localizedDescription)"
        }
    }

    public func checkEntitlement() async {
        refreshID += 1
        let current = refreshID
        let purchased = await hasPurchasedPro()
        guard current == refreshID else { return }
        if purchased == true, !isPro { settle(.purchased) }
        let receipt = await appReceipt()
        guard current == refreshID else { return }
        settle(.resolve(
            previous: entitlementReason, savedFor: UserDefaults.standard.string(forKey: Self.accountKey),
            account: receipt?.account, paid: receipt?.paid, purchased: purchased
        ))
        // After the answer, so an interrupted save never credits this account with another one's purchase.
        if let receipt { UserDefaults.standard.set(receipt.account, forKey: Self.accountKey) }
    }

    private func settle(_ reason: ProEntitlementReason) {
        entitlementReason = reason
        SaneBarSharedStorage.saveProReason(reason.rawValue)
    }

    public func purchase() async throws -> Bool {
        guard let product = proProduct else {
            errorMessage = "Product not available"
            return false
        }

        purchaseInProgress = true
        defer { purchaseInProgress = false }
        errorMessage = nil

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                guard transaction.productID == SaneBarProduct.pro.rawValue else { return false }
                settle(.purchased)
                await transaction.finish()
                Task { await checkEntitlement() }
                return true
            case .userCancelled:
                return false
            case .pending:
                errorMessage = "Purchase is pending approval"
                return false
            @unknown default:
                return false
            }
        } catch {
            errorMessage = "Purchase failed: \(error.localizedDescription)"
            throw error
        }
    }

    public func restorePurchases() async {
        purchaseInProgress = true
        defer { purchaseInProgress = false }
        errorMessage = nil

        do {
            try await AppStore.sync()
            await checkEntitlement()
            if !isPro {
                errorMessage = "No previous purchases found"
            }
        } catch {
            errorMessage = "Restore failed: \(error.localizedDescription)"
        }
    }

    /// This Apple Account's copy of the app; nil when StoreKit has no verified answer.
    private func appReceipt() async -> (account: String, paid: Bool?)? {
        guard let result = try? await AppTransaction.shared,
              case let .verified(receipt) = result else { return nil }
        var boughtOnMac: Bool?
        if #available(iOS 18.4, macOS 15.4, *) { boughtOnMac = receipt.originalPlatform == .macOS }
        let paid = PaidVersion.includes(
            receipt.originalAppVersion, boughtOnMac: boughtOnMac, environment: receipt.environment
        )
        return (receipt.appTransactionID, paid)
    }

    /// nil when StoreKit has no verified answer, so the saved one stands. A refund is a verified answer:
    /// the purchase leaves the current entitlements, and its latest transaction carries a revocation date.
    private func hasPurchasedPro() async -> Bool? {
        var result = await Transaction.currentEntitlement(for: SaneBarProduct.pro.rawValue)
        if result == nil { result = await Transaction.latest(for: SaneBarProduct.pro.rawValue) }
        guard case let .verified(transaction)? = result else { return nil }
        return transaction.revocationDate == nil
    }

    private func listenForTransactions() -> Task<Void, Never> {
        Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result,
                   transaction.productID == SaneBarProduct.pro.rawValue, let self {
                    await self.checkEntitlement()
                    await transaction.finish()
                }
            }
        }
    }

    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified(_, let error):
            throw error
        case .verified(let safe):
            return safe
        }
    }
}

#else

@MainActor
@Observable
public final class SaneBarEntitlementManager {
    public private(set) var isPro: Bool = true
    public private(set) var entitlementReason: ProEntitlementReason = .setapp
    public private(set) var purchaseInProgress: Bool = false
    public private(set) var errorMessage: String?

    public init() {}

    public func checkEntitlement() async {
        isPro = true
        entitlementReason = .setapp
    }

    public func restorePurchases() async {}
}

#endif

public extension SaneBarEntitlementManager {
    func canUseFeature(_ feature: ProFeature) -> Bool {
        isPro
    }

    static let proFeatures: Set<ProFeature> = Set(ProFeature.allCases)

    static let freeFeatures: [String] = [
        "Hide YouTube Shorts",
        "Redirect /shorts links",
        "Hide Instagram Reels",
        "Hide Instagram Explore",
        "Hide Facebook Reels",
        "Hide X \"For You\" timeline",
        "Site-level enable/disable"
    ]

    static let proOnlyFeatures: [String] = [
        "Focus Schedule (daily, weekdays, weekends)",
        "Kids Lock with PIN protection",
        "Hide YouTube Home Feed",
        "Hide YouTube Sidebar",
        "Hide YouTube End Screens",
        "Hide YouTube Comments",
        "Hide Instagram Suggested Posts",
        "Hide Reddit Home Feed",
        "Hide LinkedIn Home Feed"
    ]
}
