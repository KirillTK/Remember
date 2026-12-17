import XCTest
@testable import Remember

@MainActor
private final class FakeSubscriptionBackend: SubscriptionBackend {
    var status: PremiumStatus?
    var plans = StaticSubscriptionBackend.samplePlans
    var loadError: Error?
    var loadSuspends = false
    var purchaseResult: Result<PurchaseOutcome, Error> = .success(.purchased)
    var purchaseGrantsPremium = true
    var restoreResult: Result<Bool, Error> = .success(true)
    private(set) var updatesCalls = 0
    private(set) var statusCalls = 0
    private(set) var loadCalls = 0
    private var continuation: AsyncStream<Void>.Continuation?
    var purchaseGate: CheckedContinuation<Void, Never>?
    var holdsPurchase = false

    struct Failure: Error {}

    static let premium = PremiumStatus(period: .year, expiresAt: .distantFuture, willRenew: true, isTrial: false)

    func loadPlans() async throws -> [PlanOffer] {
        loadCalls += 1
        if loadSuspends { await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in } }
        if let loadError { throw loadError }
        return plans
    }

    func currentStatus() async -> PremiumStatus? {
        statusCalls += 1
        return status
    }

    func purchase(planID: String) async throws -> PurchaseOutcome {
        if holdsPurchase { await withCheckedContinuation { purchaseGate = $0 } }
        let outcome = try purchaseResult.get()
        if outcome == .purchased, purchaseGrantsPremium {
            status = Self.premium
            // Eligibility for the trial is used up by the purchase.
            plans = plans.map { PlanOffer(id: $0.id, period: $0.period, displayPrice: $0.displayPrice, price: $0.price,
                                          priceFormat: $0.priceFormat, trialDays: nil) }
        }
        return outcome
    }

    var holdsRestore = false
    var restoreGate: CheckedContinuation<Void, Never>?
    private(set) var restoreCalls = 0

    func restore() async throws -> Bool {
        restoreCalls += 1
        if holdsRestore { await withCheckedContinuation { restoreGate = $0 } }
        return try restoreResult.get()
    }

    func transactionUpdates() -> AsyncStream<Void> {
        updatesCalls += 1
        return AsyncStream { continuation = $0 }
    }

    func emitUpdate() { continuation?.yield(()) }
}

@MainActor
final class PremiumStoreTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var suites: [String] = []

    override func tearDown() {
        suites.forEach { UserDefaults().removePersistentDomain(forName: $0) }
        super.tearDown()
    }

    private func defaults() -> UserDefaults {
        let name = "PremiumStoreTests.\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    private func store(_ backend: FakeSubscriptionBackend, defaults: UserDefaults? = nil) -> PremiumStore {
        PremiumStore(backend: backend, defaults: defaults ?? self.defaults(), calendar: calendar)
    }

    /// Lets the tasks `start()` spawns run.
    private func settle(until condition: @MainActor () -> Bool) async {
        for _ in 0..<200 where !condition() { await Task.yield() }
    }

    func testStartLoadsPlansYearlyFirstAndTheStatus() async {
        let backend = FakeSubscriptionBackend()
        backend.plans = Array(StaticSubscriptionBackend.samplePlans.reversed())
        backend.status = FakeSubscriptionBackend.premium
        let store = store(backend)
        store.start()
        await settle { store.isPremium && store.hasPlans }
        XCTAssertEqual(store.plans.map(\.period), [.year, .month])
        XCTAssertTrue(store.isPremium)
        XCTAssertEqual(store.trialDays, 7)
        XCTAssertEqual(store.yearlyDiscountPercent, 44)
        XCTAssertEqual(store.perMonthText, "$3.33")
    }

    func testStatusLoadsEvenWhenPlansNeverReturnOrThrow() async {
        let hanging = FakeSubscriptionBackend()
        hanging.status = FakeSubscriptionBackend.premium
        hanging.loadSuspends = true
        let first = store(hanging)
        first.start()
        await settle { first.isPremium }
        XCTAssertTrue(first.isPremium)

        let failing = FakeSubscriptionBackend()
        failing.status = FakeSubscriptionBackend.premium
        failing.loadError = FakeSubscriptionBackend.Failure()
        let second = store(failing)
        second.start()
        await settle { second.isPremium && second.notice != nil }
        XCTAssertTrue(second.isPremium)
        XCTAssertEqual(second.notice, .plansUnavailable)
    }

    func testSecondStartAddsNoSecondListener() async {
        let backend = FakeSubscriptionBackend()
        let store = store(backend)
        store.start()
        store.start()
        XCTAssertEqual(backend.updatesCalls, 1)
    }

    func testEmptyOrFailedLoadGivesPlansUnavailableAndALaterLoadClearsIt() async {
        let backend = FakeSubscriptionBackend()
        backend.plans = []
        let store = store(backend)
        await store.loadPlans()
        XCTAssertEqual(store.notice, .plansUnavailable)
        XCTAssertFalse(store.hasPlans)
        backend.plans = StaticSubscriptionBackend.samplePlans
        await store.loadPlans()
        XCTAssertNil(store.notice)
        backend.loadError = FakeSubscriptionBackend.Failure()
        await store.loadPlans()
        XCTAssertEqual(store.notice, .plansUnavailable)
    }

    func testPurchaseOutcomes() async throws {
        let backend = FakeSubscriptionBackend()
        let store = store(backend)
        await store.loadPlans()
        let plan = try XCTUnwrap(store.yearly)

        backend.purchaseResult = .success(.cancelled)
        var bought = await store.purchase(plan)
        XCTAssertFalse(bought)
        XCTAssertNil(store.notice)
        XCTAssertFalse(store.isPremium)

        backend.purchaseResult = .success(.pending)
        bought = await store.purchase(plan)
        XCTAssertFalse(bought)
        XCTAssertEqual(store.notice, .pendingApproval)

        backend.purchaseResult = .failure(FakeSubscriptionBackend.Failure())
        bought = await store.purchase(plan)
        XCTAssertFalse(bought)
        XCTAssertEqual(store.notice, .purchaseFailed)

        backend.purchaseResult = .success(.purchased)
        bought = await store.purchase(plan)
        XCTAssertTrue(bought)
        XCTAssertTrue(store.isPremium)
        XCTAssertNil(store.trialDays, "the purchase reloads the plans, so the trial eligibility is re-read")
    }

    func testASecondConcurrentPurchaseIsIgnored() async throws {
        let backend = FakeSubscriptionBackend()
        backend.holdsPurchase = true
        let store = store(backend)
        await store.loadPlans()
        let plan = try XCTUnwrap(store.yearly)
        let first = Task { await store.purchase(plan) }
        await settle { store.isPurchasing && backend.purchaseGate != nil }
        let second = await store.purchase(plan)
        XCTAssertFalse(second)
        backend.holdsPurchase = false
        backend.purchaseGate?.resume()
        let firstResult = await first.value
        XCTAssertTrue(firstResult)
    }

    func testRestoreWithoutAnEntitlementShowsTheNote() async {
        let backend = FakeSubscriptionBackend()
        let store = store(backend)
        await store.restore()
        XCTAssertEqual(store.notice, .nothingToRestore)
        backend.status = FakeSubscriptionBackend.premium
        store.dismissNotice()
        await store.restore()
        XCTAssertTrue(store.isPremium)
        XCTAssertNil(store.notice)
    }

    func testCancelledRestoreShowsNothingAndDoesNotRefresh() async {
        let backend = FakeSubscriptionBackend()
        backend.restoreResult = .success(false)
        let store = store(backend)
        await store.restore()
        XCTAssertNil(store.notice)
        XCTAssertEqual(backend.statusCalls, 0)
        XCTAssertEqual(backend.loadCalls, 0)
    }

    func testAFailedRestoreShowsThePurchaseFailedNote() async {
        let backend = FakeSubscriptionBackend()
        backend.restoreResult = .failure(FakeSubscriptionBackend.Failure())
        let store = store(backend)
        await store.restore()
        XCTAssertEqual(store.notice, .restoreFailed)
    }

    func testBecomingPremiumClearsAStaleNoticeAndAccountHidesPlansFailure() async {
        let backend = FakeSubscriptionBackend()
        let store = store(backend)
        await store.restore()
        XCTAssertEqual(store.notice, .nothingToRestore)
        backend.status = FakeSubscriptionBackend.premium
        await store.refresh()
        XCTAssertNil(store.notice)
        backend.loadError = FakeSubscriptionBackend.Failure()
        await store.loadPlans()
        XCTAssertEqual(store.notice, .plansUnavailable)
        XCTAssertNil(store.accountNotice)
    }

    func testASecondConcurrentRestoreIsIgnored() async {
        let backend = FakeSubscriptionBackend()
        backend.holdsRestore = true
        let store = store(backend)
        let first = Task { await store.restore() }
        await settle { store.isRestoring && backend.restoreGate != nil }
        await store.restore()
        XCTAssertEqual(backend.restoreCalls, 1)
        backend.restoreGate?.resume()
        await first.value
        XCTAssertFalse(store.isRestoring)
    }

    func testAnUpdateRefreshesTheStatusAndReloadsThePlans() async {
        let backend = FakeSubscriptionBackend()
        let store = store(backend)
        store.start()
        await settle { store.hasPlans }
        XCTAssertEqual(store.trialDays, 7)
        backend.status = FakeSubscriptionBackend.premium
        backend.plans = backend.plans.map { PlanOffer(id: $0.id, period: $0.period, displayPrice: $0.displayPrice,
                                                      price: $0.price, priceFormat: $0.priceFormat, trialDays: nil) }
        backend.emitUpdate()
        await settle { store.isPremium && store.trialDays == nil }
        XCTAssertTrue(store.isPremium)
        XCTAssertNil(store.trialDays)
    }

    // MARK: Scans

    func testFreeScansRunOutAfterFiveAndTheCountSurvivesARelaunch() async {
        let defaults = defaults()
        let first = store(FakeSubscriptionBackend(), defaults: defaults)
        await first.refresh()
        for _ in 0..<4 { first.recordScan(now: now) }
        XCTAssertTrue(first.canStartScan(now: now))
        let second = store(FakeSubscriptionBackend(), defaults: defaults)
        await second.refresh()
        XCTAssertEqual(second.scanCaption(now: now)?.left, 1)
        second.recordScan(now: now)
        XCTAssertFalse(second.canStartScan(now: now))
        XCTAssertTrue(second.canStartScan(now: now.addingTimeInterval(86_400)), "the next day resets")
    }

    func testPremiumNeverRecordsScansAndAlwaysMayScan() async {
        let backend = FakeSubscriptionBackend()
        backend.status = FakeSubscriptionBackend.premium
        let store = store(backend)
        await store.refresh()
        for _ in 0..<8 { store.recordScan(now: now) }
        XCTAssertTrue(store.canStartScan(now: now))
        XCTAssertNil(store.scanCaption(now: now))
    }

    func testScanCaptionAppearsAtTwoLeft() async {
        let store = store(FakeSubscriptionBackend())
        await store.refresh()
        for _ in 0..<2 { store.recordScan(now: now) }
        XCTAssertNil(store.scanCaption(now: now), "3 left")
        store.recordScan(now: now)
        XCTAssertEqual(store.scanCaption(now: now)?.left, 2)
        XCTAssertEqual(store.scanCaption(now: now)?.total, 5)
        store.recordScan(now: now)
        store.recordScan(now: now)
        XCTAssertEqual(store.scanCaption(now: now)?.left, 0)
    }

    func testCorruptDefaultsMeanFiveScansLeft() {
        let defaults = defaults()
        defaults.set(Data("not json".utf8), forKey: PremiumStore.allowanceKey)
        let store = store(FakeSubscriptionBackend(), defaults: defaults)
        XCTAssertTrue(store.canStartScan(now: now))
        XCTAssertNil(store.scanCaption(now: now))
    }

    func testNothingIsGatedOrCountedBeforeTheFirstStatusLoad() {
        let store = store(FakeSubscriptionBackend())
        XCTAssertFalse(store.statusLoaded)
        for _ in 0..<8 { store.recordScan(now: now) }
        XCTAssertTrue(store.canStartScan(now: now), "a subscriber is not spent a scan at cold start")
        XCTAssertNil(store.scanCaption(now: now))
        XCTAssertTrue(store.canPlayGames)
        XCTAssertTrue(store.canOpenAddWorkspace(activeCount: 1, hasDeletedPairs: false))
        XCTAssertFalse(store.isFree)
    }

    func testGatesFollowPremium() async {
        let backend = FakeSubscriptionBackend()
        let store = store(backend)
        await store.refresh()
        XCTAssertFalse(store.canPlayGames)
        XCTAssertFalse(store.canOpenAddWorkspace(activeCount: 1, hasDeletedPairs: false))
        XCTAssertFalse(store.canCreateWorkspace(activeCount: 1, pairStatus: .available))
        backend.status = FakeSubscriptionBackend.premium
        await store.refresh()
        XCTAssertTrue(store.canPlayGames)
        XCTAssertTrue(store.canOpenAddWorkspace(activeCount: 1, hasDeletedPairs: false))
        XCTAssertTrue(store.canCreateWorkspace(activeCount: 1, pairStatus: .available))
    }
}
