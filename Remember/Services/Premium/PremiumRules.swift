import Foundation

/// StoreKit product IDs (permanent in App Store Connect). Prices are never in code.
enum PremiumProducts {
    static let monthly = "com.kirilltk.remember.premium.monthly"
    static let yearly = "com.kirilltk.remember.premium.yearly"
    static let all = [yearly, monthly]
}

/// The Premium feature a paywall sheet explains.
enum PremiumFeature: Hashable, Identifiable {
    case scan, languages, games

    var id: Self { self }
}

/// Pure Premium rules (no StoreKit): gates, the plan math and the daily scan allowance.
enum PremiumRules {
    static let freeScansPerDay = 5
    /// The scan button shows "N of 5 left" when this many scans or fewer remain.
    static let scanCaptionThreshold = 2

    /// Entry gate ("New language…", "Add language"): a deleted pair can always come back.
    static func canOpenAddWorkspace(isPremium: Bool, activeCount: Int, hasDeletedPairs: Bool) -> Bool {
        isPremium || activeCount == 0 || hasDeletedPairs
    }

    /// Wizard finish gate: only a brand-new pair needs Premium.
    static func canCreateWorkspace(isPremium: Bool, activeCount: Int,
                                   pairStatus: WorkspaceWizardChoices.PairStatus) -> Bool {
        isPremium || activeCount == 0 || pairStatus == .restorable || pairStatus == .existing
    }

    /// Whole percent saved by the yearly plan; floored so the saving is never overstated.
    static func yearlyDiscountPercent(monthly: Decimal, yearly: Decimal) -> Int? {
        guard monthly > 0 else { return nil }
        let saved = (1 - yearly / (monthly * 12)) * 100
        var floored = Decimal()
        var value = saved
        NSDecimalRound(&floored, &value, 0, .down)
        let percent = NSDecimalNumber(decimal: floored).intValue
        return percent >= 1 ? percent : nil
    }

    static func perMonth(yearly: Decimal) -> Decimal { yearly / 12 }

    static func trialDays(unitIsWeek: Bool, value: Int) -> Int { unitIsWeek ? value * 7 : value }

    /// The entitlement to show: not revoked, one of our products, the latest expiry. No expiry-date filter:
    /// StoreKit already drops expired subscriptions and keeps the billing grace period.
    static func pickEntitlement(_ candidates: [(productID: String, expiresAt: Date?, revoked: Bool)]) -> Int? {
        candidates.indices
            .filter { !candidates[$0].revoked && PremiumProducts.all.contains(candidates[$0].productID) }
            .max { (candidates[$0].expiresAt ?? .distantFuture) < (candidates[$1].expiresAt ?? .distantFuture) }
    }
}

/// Free scans used on one calendar day.
struct ScanAllowance: Codable, Equatable {
    var day: Date?
    var used = 0

    func remaining(now: Date, calendar: Calendar) -> Int {
        let usedToday = day == calendar.startOfDay(for: now) ? used : 0
        return max(0, PremiumRules.freeScansPerDay - usedToday)
    }

    mutating func record(now: Date, calendar: Calendar) {
        let today = calendar.startOfDay(for: now)
        if day != today { day = today; used = 0 }
        used += 1
    }
}
