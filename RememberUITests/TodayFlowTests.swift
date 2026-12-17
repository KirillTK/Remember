import XCTest

/// The Today tab: day card with the reviews/new split, camera card, mode list, the empty states
/// and the Dictionary empty state that points back to Today.
final class TodayFlowTests: E2ETestCase {
    @MainActor
    func testAppOpensOnTodayWithDueReviews() throws {
        launch(.dueForReview)
        waitForToday()
        XCTAssertTrue(app.tabBars.buttons["Сегодня"].isSelected)
        XCTAssertFalse(app.tabBars.buttons["Практика"].exists, "the Practice tab is gone")

        waitForLabel(element("todayStatus"), equals: "Осталось: 2")
        waitForLabel(element("todaySplitReviews"), equals: "2 повторения")
        XCTAssertFalse(element("todaySplitNew").exists)
        XCTAssertFalse(element("answerTotal").exists)
        let start = element("practiceStartButton")
        waitForLabel(start, equals: "Начать")
        waitForHittable(element("todayCameraCard"))
        let scan = element("todayScanButton")
        waitForHittable(scan)
        XCTAssertEqual(scan.label, "Сканировать текст")
        waitForHittable(element("todayAddWordButton"))

        for id in ["flashcardsModeRow", "quizModeRow", "lettersModeRow", "listeningModeRow", "spellingModeRow", "achievementsRow"] {
            scrollTo(element(id))
        }
        app.swipeDown()
        app.swipeDown()
        waitForHittable(start)
        start.tap()
        XCTAssertTrue(element("flashcard").waitForExistence(timeout: Self.defaultTimeout))
    }




    @MainActor
    func testEmptyDictionaryShowsTodayEmptyStateAndDictionaryPointsBack() throws {
        launch(.empty)
        waitForToday()
        waitForLabel(element("todayEmptyTitle"), equals: "Начнём с первых слов")
        waitForLabel(element("todayEmptyScanButton"), equals: "Сканировать текст")
        XCTAssertTrue(element("todayAddManuallyRow").exists)
        XCTAssertTrue(element("achievementsRow").exists)
        for id in ["todayCameraCard", "flashcardsModeRow", "studyProgressSummary", "folderPickerButton"] {
            XCTAssertFalse(element(id).exists, "\(id) must not show on an empty dictionary")
        }

        let manual = element("todayAddManuallyRow")
        waitForHittable(manual)
        manual.tap()
        XCTAssertTrue(element("sourceField").waitForExistence(timeout: Self.defaultTimeout))
        let cancel = app.navigationBars.buttons["Отмена"]
        waitForHittable(cancel)
        cancel.tap()

        let scan = element("todayEmptyScanButton")
        waitForHittable(scan)
        scan.tap()
        let close = element("closeScannerButton")
        XCTAssertTrue(close.waitForExistence(timeout: Self.defaultTimeout))
        close.tap()

        waitForDictionary()
        XCTAssertTrue(app.staticTexts["Здесь будут ваши слова"].waitForExistence(timeout: Self.defaultTimeout))
        waitForHittable(element("scanButton"))
        waitForHittable(element("addWordButton"))
        let openToday = element("openTodayButton")
        waitForHittable(openToday)
        openToday.tap()
        XCTAssertTrue(element("todayEmptyTitle").waitForExistence(timeout: Self.defaultTimeout))
        XCTAssertTrue(app.tabBars.buttons["Сегодня"].isSelected)
    }
}
