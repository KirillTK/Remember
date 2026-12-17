import XCTest
@testable import Remember

final class ProductAnalyticsTests: XCTestCase {
    func testEventNamesAreSnakeCase() {
        XCTAssertEqual(ProductAnalytics.eventName(for: .studyDayPlanDone), "study_day_plan_done")
        XCTAssertEqual(ProductAnalytics.eventName(for: .wordAdded), "word_added")
        XCTAssertEqual(ProductAnalytics.eventName(for: .practiceSessionFinished), "practice_session_finished")
    }

    func testAnalyticsOnlyEventsAreForwarded() {
        XCTAssertTrue(ProductAnalytics.analyticsOnly.isSubset(of: ProductAnalytics.events))
    }

    /// Fails when an event is added without a decision about forwarding it.
    func testForwardedEventsAreExactlyTheAllowlist() {
        let forwarded = Set(LogEvent.allCases.filter { ProductAnalytics.eventName(for: $0) != nil })
        XCTAssertEqual(forwarded, ProductAnalytics.events)
        let stayInAppLogs: Set<LogEvent> = [
            .appLaunched, .wordRemoved, .practiceAnswered, .authSignInCancelled, .authFailed, .storageFailed,
            .translationFailed, .syncCompleted, .syncFailed, .syncRowsSkipped, .syncLinkChoice, .syncReplaced,
            .feedbackFailed, .studyHistoryBackfilled, .remindersRescheduled,
        ]
        XCTAssertEqual(Set(LogEvent.allCases).subtracting(forwarded), stayInAppLogs)
    }
}
