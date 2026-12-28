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

enum PaidVersion {
    case mac, iOS

    func includes(_ original: String) -> Bool? {
        let parts = original.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } && Int($0) != nil }),
              let first = parts.first.flatMap({ Int($0) }), first > 0 else { return nil }
        switch self {
        case .mac:
            guard (2...3).contains(parts.count) else { return nil }
            return original.compare("3.0.1", options: .numeric) != .orderedDescending
        case .iOS:
            return parts.count == 1 ? first <= 3005 : nil
        }
    }
}

extension ProEntitlementReason {
    static func resolve(previous: Self, paid: Bool?, purchased: Bool?) -> Self {
        if paid == true || (paid == nil && previous == .grandfathered) { return .grandfathered }
        if purchased == true || (purchased == nil && previous == .purchased) { return .purchased }
        return .none
    }
}

/// StoreKit 2 product identifiers.
public enum SaneBarProduct: String, CaseIterable {
    case pro = "com.sanebar.app.pro.unlock"
}

@MainActor
@Observable
public final class SaneBarEntitlementManager {
    public var isPro: Bool { entitlementReason != .none }
    private var refreshID = 0
    public private(set) var entitlementReason: ProEntitlementReason = .none
    public private(set) var proProduct: Product?
    public private(set) var purchaseInProgress: Bool = false
    public private(set) var errorMessage: String?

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
        do {
            let products = try await Product.products(for: SaneBarProduct.allCases.map(\.rawValue))
            proProduct = products.first { $0.id == SaneBarProduct.pro.rawValue }
        } catch {
            errorMessage = "Failed to load products: \(error.localizedDescription)"
        }
    }

    public func checkEntitlement() async {
        refreshID += 1
        let current = refreshID
        let purchased = await hasPurchasedPro()
        guard current == refreshID else { return }
        if purchased == true { entitlementReason = .purchased }
        let paid = await isGrandfathered()
        guard current == refreshID else { return }
        entitlementReason = .resolve(previous: entitlementReason, paid: paid, purchased: purchased)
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
                await checkEntitlement()
                await transaction.finish()
                return isPro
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

    private func isGrandfathered() async -> Bool? {
        guard let result = try? await AppTransaction.shared,
              case let .verified(receipt) = result else { return nil }
        #if os(macOS)
        return PaidVersion.mac.includes(receipt.originalAppVersion)
        #else
        return PaidVersion.iOS.includes(receipt.originalAppVersion)
        #endif
    }

    private func hasPurchasedPro() async -> Bool? {
        guard let result = await Transaction.currentEntitlement(for: SaneBarProduct.pro.rawValue) else { return false }
        guard case let .verified(transaction) = result else { return nil }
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
