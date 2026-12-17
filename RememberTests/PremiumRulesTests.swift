import XCTest
@testable import Remember

final class PremiumRulesTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testYearlyDiscountIsFlooredAndNilWhenThereIsNoSaving() {
        XCTAssertEqual(PremiumRules.yearlyDiscountPercent(monthly: 5.99, yearly: 39.99), 44)
        XCTAssertEqual(PremiumRules.yearlyDiscountPercent(monthly: 10, yearly: 55.63), 53, "floor of 53.64")
        XCTAssertNil(PremiumRules.yearlyDiscountPercent(monthly: 5, yearly: 60))
        XCTAssertNil(PremiumRules.yearlyDiscountPercent(monthly: 0, yearly: 40))
        XCTAssertNil(PremiumRules.yearlyDiscountPercent(monthly: 10, yearly: 119.5), "under 1 percent")
    }

    func testPerMonthIsAYearlyTwelfth() {
        XCTAssertEqual(PremiumRules.perMonth(yearly: Decimal(string: "39.99")!), Decimal(string: "3.3325"))
    }

    func testTrialDays() {
        XCTAssertEqual(PremiumRules.trialDays(unitIsWeek: true, value: 1), 7)
        XCTAssertEqual(PremiumRules.trialDays(unitIsWeek: false, value: 7), 7)
    }

    func testEntryGateOnlyBlocksAFreeUserWithAnActivePairAndNothingToRestore() {
        XCTAssertTrue(PremiumRules.canOpenAddWorkspace(isPremium: false, activeCount: 0, hasDeletedPairs: false))
        XCTAssertFalse(PremiumRules.canOpenAddWorkspace(isPremium: false, activeCount: 1, hasDeletedPairs: false))
        XCTAssertFalse(PremiumRules.canOpenAddWorkspace(isPremium: false, activeCount: 2, hasDeletedPairs: false))
        XCTAssertTrue(PremiumRules.canOpenAddWorkspace(isPremium: false, activeCount: 1, hasDeletedPairs: true))
        XCTAssertTrue(PremiumRules.canOpenAddWorkspace(isPremium: true, activeCount: 3, hasDeletedPairs: false))
    }

    func testFinishGateOnlyBlocksABrandNewPair() {
        XCTAssertFalse(PremiumRules.canCreateWorkspace(isPremium: false, activeCount: 1, pairStatus: .available))
        XCTAssertTrue(PremiumRules.canCreateWorkspace(isPremium: false, activeCount: 1, pairStatus: .restorable))
        XCTAssertTrue(PremiumRules.canCreateWorkspace(isPremium: false, activeCount: 1, pairStatus: .existing))
        XCTAssertTrue(PremiumRules.canCreateWorkspace(isPremium: false, activeCount: 0, pairStatus: .available))
        XCTAssertTrue(PremiumRules.canCreateWorkspace(isPremium: true, activeCount: 2, pairStatus: .available))
    }

    func testPickEntitlement() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        typealias Candidate = (productID: String, expiresAt: Date?, revoked: Bool)
        XCTAssertNil(PremiumRules.pickEntitlement([]))
        XCTAssertNil(PremiumRules.pickEntitlement([(PremiumProducts.yearly, now, true)]), "revoked")
        XCTAssertNil(PremiumRules.pickEntitlement([("com.other.product", now, false)]), "foreign product")
        let candidates: [Candidate] = [
            (PremiumProducts.monthly, now.addingTimeInterval(100), false),
            (PremiumProducts.yearly, now.addingTimeInterval(900), true),
            (PremiumProducts.yearly, now.addingTimeInterval(500), false),
        ]
        XCTAssertEqual(PremiumRules.pickEntitlement(candidates), 2, "the latest expiry that is not revoked")
        XCTAssertEqual(PremiumRules.pickEntitlement([(PremiumProducts.monthly, now.addingTimeInterval(-86_400), false)]), 0,
                       "a grace-period entry with a past expiry stays")
    }

    func testScanAllowanceCountsDownAndResetsTheNextDay() {
        var allowance = ScanAllowance()
        let evening = date(17, 23, 59)
        XCTAssertEqual(allowance.remaining(now: evening, calendar: calendar), 5)
        for _ in 0..<7 { allowance.record(now: evening, calendar: calendar) }
        XCTAssertEqual(allowance.remaining(now: evening, calendar: calendar), 0, "never negative")
        let after = date(18, 0, 1)
        XCTAssertEqual(allowance.remaining(now: after, calendar: calendar), 5)
        allowance.record(now: after, calendar: calendar)
        XCTAssertEqual(allowance.remaining(now: after, calendar: calendar), 4, "starts at 1 on the new day")
    }
}
