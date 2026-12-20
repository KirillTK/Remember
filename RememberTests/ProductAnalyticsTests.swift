import XCTest
@testable import Remember

final class ProductAnalyticsTests: XCTestCase {
    func testEventNamesAreSnakeCase() {
        XCTAssertEqual(ProductAnalytics.eventName(for: .studyDayPlanDone), "today_plan_completed")
        XCTAssertEqual(ProductAnalytics.eventName(for: .scanOpened), "scan_opened")
        XCTAssertEqual(ProductAnalytics.eventName(for: .wordAdded), "word_added")
        XCTAssertEqual(ProductAnalytics.eventName(for: .practiceSessionFinished), "practice_session_finished")
    }

    func testEveryEventMatchesTheServerPattern() {
        for event in LogEvent.allCases {
            XCTAssertNotNil(event.rawValue.range(of: LogEvent.serverPattern, options: .regularExpression), event.rawValue)
        }
    }

    func testRenamedEventNames() {
        let expected: [LogEvent: String] = [
            .wordRemoved: "word.unsaved", .wordCategoryChanged: "word.topic_changed",
            .wordFoldersChanged: "word.folder_membership_changed",
            .translationPackDownload: "translation.pack_download_finished", .syncLinked: "sync.account_linked",
            .studyPlanChanged: "study_plan.daily_minutes_changed", .studyDayPlanDone: "today.plan_completed",
            .remindersPermission: "reminders.permission_answered", .workspaceCreated: "language.added",
            .workspaceSwitched: "language.switched", .workspaceDeleted: "language.deleted",
            .workspaceRestored: "language.restored", .translationCompleted: "translation.completed",
            .scanOpened: "scan.opened", .scanTextSelected: "scan.text_selected",
            .practiceSessionStarted: "practice.session_started", .remindersToggled: "reminders.toggled",
        ]
        for (event, raw) in expected { XCTAssertEqual(event.rawValue, raw) }
    }

    func testNavigationEventsAreAnalyticsOnly() {
        XCTAssertEqual(ProductAnalytics.analyticsOnly, [
            .screenViewed, .wordPronounced, .translationCompleted, .scanOpened, .scanTextSelected,
            .practiceSessionStarted,
        ])
    }

    func testFolderSharingEventsAreForwarded() {
        XCTAssertEqual(ProductAnalytics.eventName(for: .folderShared), "folder_shared")
        XCTAssertEqual(ProductAnalytics.eventName(for: .folderImported), "folder_imported")
    }

    func testAnalyticsOnlyEventsAreForwarded() {
        XCTAssertTrue(ProductAnalytics.analyticsOnly.isSubset(of: ProductAnalytics.events))
    }

    /// Fails when an event is added without a decision about forwarding it.
    func testForwardedEventsAreExactlyTheAllowlist() {
        let forwarded = Set(LogEvent.allCases.filter { ProductAnalytics.eventName(for: $0) != nil })
        XCTAssertEqual(forwarded, ProductAnalytics.events)
        let stayInAppLogs: Set<LogEvent> = [
            .appLaunched, .practiceAnswered, .authSignInCancelled, .authFailed, .storageFailed,
            .translationFailed, .syncCompleted, .syncFailed, .syncRowsSkipped, .syncLinkChoice, .syncReplaced,
            .feedbackFailed, .studyHistoryBackfilled, .remindersRescheduled,
        ]
        XCTAssertEqual(Set(LogEvent.allCases).subtracting(forwarded), stayInAppLogs)
    }
}
