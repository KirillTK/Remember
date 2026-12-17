import Foundation

enum PlanPeriod: String { case month, year }

/// One purchasable plan. `trialDays` is non-nil only for an eligible free-trial introductory offer.
struct PlanOffer: Identifiable, Equatable {
    let id: String
    let period: PlanPeriod
    let displayPrice: String
    let price: Decimal
    let priceFormat: Decimal.FormatStyle.Currency
    let trialDays: Int?

    func format(_ amount: Decimal) -> String { amount.formatted(priceFormat) }
}

struct PremiumStatus: Equatable {
    let period: PlanPeriod
    let expiresAt: Date?
    let willRenew: Bool
    let isTrial: Bool
}

enum PurchaseOutcome { case purchased, pending, cancelled }

/// The App Store behind `PremiumStore`; StoreKit lives in `StoreKitSubscriptionBackend` only.
@MainActor
protocol SubscriptionBackend: AnyObject {
    func loadPlans() async throws -> [PlanOffer]
    func currentStatus() async -> PremiumStatus?
    func purchase(planID: String) async throws -> PurchaseOutcome
    /// False when the user cancelled the Apple ID prompt.
    func restore() async throws -> Bool
    func transactionUpdates() -> AsyncStream<Void>
}

/// In-memory backend without the App Store: previews, the unit-test host and DEBUG UI tests.
@MainActor
final class StaticSubscriptionBackend: SubscriptionBackend {
    struct LoadFailure: Error {}

    nonisolated static let samplePlans: [PlanOffer] = [
        PlanOffer(id: PremiumProducts.yearly, period: .year, displayPrice: "$39.99", price: 39.99,
                  priceFormat: .currency(code: "USD"), trialDays: 7),
        PlanOffer(id: PremiumProducts.monthly, period: .month, displayPrice: "$5.99", price: 5.99,
                  priceFormat: .currency(code: "USD"), trialDays: nil),
    ]

    private var status: PremiumStatus?
    private let plans: [PlanOffer]
    private let failsLoad: Bool

    init(status: PremiumStatus? = nil, plans: [PlanOffer] = StaticSubscriptionBackend.samplePlans,
         failsLoad: Bool = false) {
        self.status = status
        self.plans = plans
        self.failsLoad = failsLoad
    }

    func loadPlans() async throws -> [PlanOffer] {
        if failsLoad { throw LoadFailure() }
        return plans
    }

    func currentStatus() async -> PremiumStatus? { status }

    func purchase(planID: String) async throws -> PurchaseOutcome {
        let plan = plans.first { $0.id == planID }
        let isTrial = plan?.trialDays != nil
        status = PremiumStatus(period: plan?.period ?? .year,
                               expiresAt: .now.addingTimeInterval(Double(plan?.trialDays ?? 30) * 86_400),
                               willRenew: true, isTrial: isTrial)
        return .purchased
    }

    func restore() async throws -> Bool { true }

    func transactionUpdates() -> AsyncStream<Void> { AsyncStream { _ in } }
}

extension PremiumStatus {
    /// "17 December 2026" in the app language.
    var expiresText: String? {
        expiresAt?.formatted(.dateTime.day().month(.wide).year().locale(AppLocale.current))
    }
}
