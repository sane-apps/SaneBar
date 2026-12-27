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

/// Why the user has Pro access.
public enum ProEntitlementReason: Equatable, Sendable {
    case purchased
    case grandfathered
    case setapp
    case none
}

#if !SETAPP

/// The version string of the last paid-upfront build. Users who originally purchased the app
/// at or before this version are grandfathered into Pro for free.
/// Version 3.0.1 (build 3005) is the last paid version; 3.1.0 (build 3100) is the first freemium version.
private let lastPaidAppVersion = "3005"

/// StoreKit 2 product identifiers.
public enum SaneBarProduct: String, CaseIterable {
    case pro = "com.sanebar.app.pro"
}

@MainActor
@Observable
public final class SaneBarEntitlementManager {
    public private(set) var isPro: Bool = false
    public private(set) var entitlementReason: ProEntitlementReason = .none
    public private(set) var proProduct: Product?
    public private(set) var purchaseInProgress: Bool = false
    public private(set) var errorMessage: String?

    private var transactionListener: Task<Void, Never>?

    public init() {
        transactionListener = listenForTransactions()
        Task {
            await loadProducts()
            await checkEntitlement()
        }
    }

    deinit {
        transactionListener?.cancel()
    }

    public func loadProducts() async {
        do {
            let products = try await Product.products(for: SaneBarProduct.allCases.map(\.rawValue))
            proProduct = products.first { $0.id == SaneBarProduct.pro.rawValue }
        } catch {
            errorMessage = "Failed to load products: \(error.localizedDescription)"
        }
    }

    public func checkEntitlement() async {
        if await isGrandfathered() {
            isPro = true
            entitlementReason = .grandfathered
            return
        }

        if await hasPurchasedPro() {
            isPro = true
            entitlementReason = .purchased
            return
        }

        isPro = false
        entitlementReason = .none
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
                await transaction.finish()
                await checkEntitlement()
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

    private func isGrandfathered() async -> Bool {
        do {
            let verification = try await AppTransaction.shared
            let appTransaction = try checkVerified(verification)
            let originalVersion = appTransaction.originalAppVersion
            if let originalBuild = Int(originalVersion), let lastPaidBuild = Int(lastPaidAppVersion) {
                return originalBuild <= lastPaidBuild
            }
            return false
        } catch {
            return false
        }
    }

    private func hasPurchasedPro() async -> Bool {
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == SaneBarProduct.pro.rawValue {
                return true
            }
        }
        return false
    }

    private func listenForTransactions() -> Task<Void, Never> {
        Task.detached { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                    await self?.checkEntitlement()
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
