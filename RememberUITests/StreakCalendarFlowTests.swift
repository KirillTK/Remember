import XCTest

/// Account streak section: cards and the month calendar on the `streakHistory` fixture (today plan done; the
/// previous month has days 3, 4, 5, 10 plan done and 6, 12, 20 studied) and the empty history. The suite runs in
/// Russian, so label checks use the Russian copy. Swipe and accessibility-size layouts are covered by unit tests
/// and manual screenshots.
final class StreakCalendarFlowTests: E2ETestCase {
    @MainActor
    func testAccountShowsStreakCardsAndMarkedMonth() {
        launch(.streakHistory)
        waitForToday()
        waitForLabel(element("todayStreak"), equals: "Серия: 1 дн.")
        openAccount()

        let current = element("streakCurrentCard")
        scrollTo(current)
        waitForLabel(current, equals: "Текущая серия: \(1) день")
        waitForLabel(element("streakBestCard"), equals: "Лучшая серия: \(5) дней")

        let today = element("streakToday")
        scrollTo(today)
        XCTAssertTrue(today.label.contains("план выполнен"), "today's cell is plan done: \(today.label)")
        XCTAssertTrue(today.label.contains("сегодня"), "today's cell says today: \(today.label)")
        XCTAssertFalse(element("streakNextMonth").isEnabled, "no month after the current one")
        XCTAssertTrue(element("streakPrevMonth").isEnabled, "the previous month has data")
        XCTAssertFalse(element("streakEmptyHint").exists)
    }

    @MainActor
    func testPreviousMonthShowsSummaryAndStopsAtFirstMonth() {
        launch(.streakHistory)
        openAccount()

        let previous = element("streakPrevMonth")
        scrollTo(previous)
        previous.tap()

        let summary = element("streakMonthSummary")
        XCTAssertTrue(summary.wait(for: \.exists, toEqual: true, timeout: E2ETestCase.defaultTimeout),
                      "past month summary")
        XCTAssertTrue(summary.label.contains("\(UITestFixtureStatics.previousPlanDoneCount)"), summary.label)
        for id in UITestFixtureStatics.previousPlanDoneCells {
            XCTAssertTrue(element(id).label.contains("план выполнен"), "\(id): \(element(id).label)")
        }
        for id in UITestFixtureStatics.previousStudiedCells {
            XCTAssertTrue(element(id).label.contains("были занятия"), "\(id): \(element(id).label)")
        }
        XCTAssertTrue(element("streakPrevMonth").wait(for: \.isEnabled, toEqual: false,
                                                       timeout: E2ETestCase.defaultTimeout),
                      "the first month with data has no earlier month")
        XCTAssertTrue(element("streakNextMonth").isEnabled, "back to the current month is possible")
    }

    @MainActor
    func testEmptyHistoryShowsHint() {
        launch(.empty)
        openAccount()

        let hint = element("streakEmptyHint")
        scrollTo(hint)
        XCTAssertFalse(element("streakPrevMonth").isEnabled)
        XCTAssertFalse(element("streakNextMonth").isEnabled)
        waitForLabel(element("streakCurrentCard"), equals: "Текущая серия: \(0) дней")
        XCTAssertTrue(element("streakToday").exists, "today is outlined in the empty grid")
    }
}

/// Mirrors the app-side `UITestFixture.streakPrevious*` constants (the UI-test target cannot import the app).
private enum UITestFixtureStatics {
    static let previousPlanDoneCells = ["streakDay-3", "streakDay-4", "streakDay-5", "streakDay-10"]
    static let previousStudiedCells = ["streakDay-6", "streakDay-12", "streakDay-20"]
    static let previousPlanDoneCount = 4
}
