import Foundation
import StoreKit

/// The real App Store: StoreKit 2 products, verified entitlements and transaction updates.
@MainActor
final class StoreKitSubscriptionBackend: SubscriptionBackend {
    struct UnverifiedPurchase: Error {}
    struct UnknownPlan: Error {}

    private var products: [String: Product] = [:]

    func loadPlans() async throws -> [PlanOffer] {
        let loaded = try await Product.products(for: PremiumProducts.all)
        var offers: [PlanOffer] = []
        for product in loaded {
            guard let subscription = product.subscription else { continue }
            products[product.id] = product
            var trialDays: Int?
            if let intro = subscription.introductoryOffer, intro.paymentMode == .freeTrial,
               await subscription.isEligibleForIntroOffer {
                trialDays = PremiumRules.trialDays(unitIsWeek: intro.period.unit == .week, value: intro.period.value)
            }
            offers.append(PlanOffer(id: product.id, period: subscription.subscriptionPeriod.unit == .year ? .year : .month,
                                    displayPrice: product.displayPrice, price: product.price,
                                    priceFormat: product.priceFormatStyle, trialDays: trialDays))
        }
        return offers
    }

    func currentStatus() async -> PremiumStatus? {
        var transactions: [Transaction] = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result { transactions.append(transaction) }
        }
        let candidates = transactions.map { (productID: $0.productID, expiresAt: $0.expirationDate, revoked: $0.revocationDate != nil) }
        guard let index = PremiumRules.pickEntitlement(candidates) else { return nil }
        let transaction = transactions[index]
        var willRenew = true
        if let renewal = await transaction.subscriptionStatus?.renewalInfo, case .verified(let info) = renewal {
            willRenew = info.willAutoRenew
        }
        return PremiumStatus(period: transaction.productID == PremiumProducts.yearly ? .year : .month,
                             expiresAt: transaction.expirationDate, willRenew: willRenew,
                             isTrial: transaction.offer?.type == .introductory && transaction.offer?.paymentMode == .freeTrial)
    }

    func purchase(planID: String) async throws -> PurchaseOutcome {
        guard let product = products[planID] else { throw UnknownPlan() }
        switch try await product.purchase() {
        case .success(.verified(let transaction)):
            await transaction.finish()
            return .purchased
        case .success(.unverified):
            throw UnverifiedPurchase()
        case .pending:
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            return .cancelled
        }
    }

    func restore() async throws -> Bool {
        do {
            try await AppStore.sync()
            return true
        } catch StoreKitError.userCancelled {
            return false
        }
    }

    func transactionUpdates() -> AsyncStream<Void> {
        AsyncStream { continuation in
            let task = Task {
                for await result in Transaction.updates {
                    if case .verified(let transaction) = result { await transaction.finish() }
                    continuation.yield(())
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
