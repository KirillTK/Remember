import Foundation
import Observation

/// Premium entitlement (from the App Store, nothing stored or synced here), the plans on offer, and the gates.
/// The daily free-scan count is per device in `UserDefaults`.
@MainActor
@Observable
final class PremiumStore {
    nonisolated static let allowanceKey = "premium.scanAllowance"

    enum Notice { case plansUnavailable, pendingApproval, purchaseFailed, restoreFailed, nothingToRestore }

    private(set) var status: PremiumStatus?
    /// True after the first `refresh()`; until then a subscriber must not be treated as free.
    private(set) var statusLoaded = false
    private(set) var plans: [PlanOffer] = []
    private(set) var isPurchasing = false
    private(set) var isRestoring = false
    private(set) var notice: Notice?
    private var allowance: ScanAllowance

    @ObservationIgnored private let backend: any SubscriptionBackend
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private var updatesTask: Task<Void, Never>?

    init(backend: any SubscriptionBackend, defaults: UserDefaults, calendar: Calendar = .autoupdatingCurrent) {
        self.backend = backend
        self.defaults = defaults
        self.calendar = calendar
        allowance = defaults.data(forKey: Self.allowanceKey)
            .flatMap { try? JSONDecoder().decode(ScanAllowance.self, from: $0) } ?? ScanAllowance()
    }

    var isPremium: Bool { status != nil }
    /// Known to be free: gates, pills and upsells apply only then.
    var isFree: Bool { statusLoaded && status == nil }
    var hasPlans: Bool { !plans.isEmpty }
    var yearly: PlanOffer? { plans.first { $0.period == .year } }
    var monthly: PlanOffer? { plans.first { $0.period == .month } }
    var trialDays: Int? { yearly?.trialDays }

    var yearlyDiscountPercent: Int? {
        guard let yearly, let monthly else { return nil }
        return PremiumRules.yearlyDiscountPercent(monthly: monthly.price, yearly: yearly.price)
    }

    /// "$3.33" for the yearly plan.
    var perMonthText: String? {
        yearly.map { $0.format(PremiumRules.perMonth(yearly: $0.price)) }
    }

    /// Idempotent. The updates listener lives as long as the store; status and plans load independently.
    func start() {
        guard updatesTask == nil else { return }
        let updates = backend.transactionUpdates()
        updatesTask = Task { [weak self] in
            for await _ in updates {
                await self?.refresh()
                await self?.loadPlans()
            }
        }
        Task { await refresh() }
        Task { await loadPlans() }
    }

    func refresh() async {
        status = await backend.currentStatus()
        statusLoaded = true
        if status != nil { notice = nil }
    }

    func loadPlans() async {
        do {
            let loaded = try await backend.loadPlans()
            plans = loaded.sorted { $0.period == .year && $1.period != .year }
            if plans.isEmpty { notice = .plansUnavailable } else if notice == .plansUnavailable { notice = nil }
        } catch {
            notice = .plansUnavailable
        }
    }

    func purchase(_ plan: PlanOffer) async -> Bool {
        guard !isPurchasing else { return false }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            switch try await backend.purchase(planID: plan.id) {
            case .purchased:
                await refresh()
                await loadPlans()
                return true
            case .pending:
                notice = .pendingApproval
            case .cancelled:
                break
            }
        } catch {
            notice = .purchaseFailed
        }
        return false
    }

    func restore() async {
        guard !isRestoring else { return }
        isRestoring = true
        defer { isRestoring = false }
        do {
            guard try await backend.restore() else { return }
            await refresh()
            await loadPlans()
            if !isPremium { notice = .nothingToRestore }
        } catch {
            notice = .restoreFailed
        }
    }

    /// The notice Account shows; a plans-loading failure belongs to the paywall (it has "Try again").
    var accountNotice: Notice? { notice == .plansUnavailable ? nil : notice }

    func dismissNotice() { notice = nil }

    // MARK: Gates

    func canStartScan(now: Date) -> Bool {
        !isFree || allowance.remaining(now: now, calendar: calendar) > 0
    }

    /// One scan = one recognized text handed to the result sheet. Premium never records.
    func recordScan(now: Date) {
        guard isFree else { return }
        allowance.record(now: now, calendar: calendar)
        defaults.set(try? JSONEncoder().encode(allowance), forKey: Self.allowanceKey)
    }

    /// Scans left today once few remain; nil for Premium.
    func scanCaption(now: Date) -> (left: Int, total: Int)? {
        let left = allowance.remaining(now: now, calendar: calendar)
        guard isFree, left <= PremiumRules.scanCaptionThreshold else { return nil }
        return (left, PremiumRules.freeScansPerDay)
    }

    func canOpenAddWorkspace(activeCount: Int, hasDeletedPairs: Bool) -> Bool {
        PremiumRules.canOpenAddWorkspace(isPremium: !isFree, activeCount: activeCount, hasDeletedPairs: hasDeletedPairs)
    }

    func canCreateWorkspace(activeCount: Int, pairStatus: WorkspaceWizardChoices.PairStatus) -> Bool {
        PremiumRules.canCreateWorkspace(isPremium: !isFree, activeCount: activeCount, pairStatus: pairStatus)
    }

    var canPlayGames: Bool { !isFree }
}
