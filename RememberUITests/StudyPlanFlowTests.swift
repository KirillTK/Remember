import XCTest

/// The study plan: the Today plan-driven day card, the Account "Per day" row and the plan-driven hero.
final class StudyPlanFlowTests: E2ETestCase {
    @MainActor
    private func tapRow(_ id: String) {
        let row = element(id)
        scrollTo(row)
        row.tap()
    }

    @MainActor
    func testWorkspaceWithoutStoredPlanUsesTheTenMinuteDefault() {
        launch(.basicVocabulary, auth: .signedOut)
        openTab("Сегодня")
        XCTAssertTrue(element("practiceStartButton").waitForExistence(timeout: 10))
        XCTAssertFalse(element("planCard").exists, "there is no plan card any more")
        openAccount()
        waitForValue(element("studyPlanPerDay"), equals: "10 мин · 10 слов")
        tapRow("studyPlanPerDay")
        let typical = element("dailyLoad-10")
        waitForHittable(typical)
        XCTAssertTrue(typical.isSelected, "10 minutes is the effective plan")
        tapRow("dailyLoad-5")
        XCTAssertTrue(element("dailyLoad-5").isSelected)
        let back = app.navigationBars.buttons.firstMatch
        waitForHittable(back)
        back.tap()
        waitForValue(element("studyPlanPerDay"), equals: "5 мин · 5 слов")
    }

    @MainActor
    func testAccountPerDayRowSignedIn() {
        launch(.basicVocabulary, auth: .signedIn)
        waitForDictionary()
        openAccount()
        let card = element("accountCard")
        let row = element("studyPlanPerDay")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertLessThan(card.frame.maxY, row.frame.minY, "the plan sits after the account card")
        if element("syncStatus").exists {
            XCTAssertLessThan(row.frame.maxY, element("syncStatus").frame.minY, "and before the sync card")
        }
        tapRow("studyPlanPerDay")
        tapRow("dailyLoad-10")
        let back = app.navigationBars.buttons.firstMatch
        waitForHittable(back)
        back.tap()
        waitForValue(element("studyPlanPerDay"), equals: "10 мин · 10 слов")
    }

    @MainActor
    func testDailyPlanBatchAndLearnMore() {
        launch(.dailyPlan)
        openTab("Сегодня")
        let progress = element("todayProgress")
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        XCTAssertTrue(((progress.value as? String) ?? "").hasPrefix("0 из 5"), "\(progress.value ?? "nil")")
        tapRow("practiceStartButton")
        for _ in 1...5 {
            let cards = app.descendants(matching: .any).matching(identifier: "flashcard")
            let single = NSPredicate { object, _ in (object as? XCUIElementQuery)?.count == 1 }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: single, object: cards)], timeout: 10),
                           .completed)
            waitForHittable(cards.firstMatch)
            cards.firstMatch.tap()
            let good = element("gradeButton-good")
            XCTAssertTrue(good.waitForExistence(timeout: 10))
            good.tap()
        }
        waitForLabel(element("guidedStepHeader"), equals: "Шаг 2 из 4 · Викторина")
        goBack()
        waitForLabel(element("todayStatus"), equals: "Выполнен")
        waitForLabel(element("todaySplitReviews"), equals: "1 повторение")
        waitForLabel(element("todaySplitNew"), equals: "4 новых")
        waitForLabel(element("practiceStartButton"), equals: "Учить ещё")
        tapRow("practiceStartButton")
        waitForValue(element("sessionProgress"), equals: "Ответов: 0 из 2")
        // Off-plan words never move the bar: after grading the extra cards it stays full.
        for _ in 1...2 {
            let card = element("flashcard")
            waitForHittable(card)
            card.tap()
            let good = element("gradeButton-good")
            XCTAssertTrue(good.waitForExistence(timeout: 10))
            good.tap()
        }
        XCTAssertTrue(element("guidedStepHeader").waitForExistence(timeout: 10))
        goBack()
        waitForValue(element("todayProgress"), equals: "5 из 5. Осталось: 0")
        waitForLabel(element("todayStatus"), equals: "Выполнен")
    }

    /// One hero tap serves at most ten words: 2 reviews + the 8 planned new words (day 0 of 10).
    /// The tab bar is hidden on the practice screen and comes back after Back.
    @MainActor
    func testTodaySessionServesTenWords() {
        launch(.todayBatches)
        waitForToday()
        waitForValue(element("todayProgress"), equals: "0 из 10. Осталось: 10")
        let start = element("practiceStartButton")
        waitForLabel(start, equals: "Начать")
        waitForHittable(todayTab)
        waitForHittable(start)
        start.tap()
        waitForValue(element("sessionProgress"), equals: "Ответов: 0 из 10")
        waitForTabBarHidden()
        goBack()
        waitForHittable(todayTab)
        waitForValue(element("todayProgress"), equals: "0 из 10. Осталось: 10")
    }

    /// The workspace plan is done elsewhere: a folder shows the same numbers and the Completed status, and
    /// "Learn more" serves only the folder's never-reviewed words, with no catalog intro.
    @MainActor
    func testFolderWithPlanDoneShowsCompletedAndLearnsFolderWordsOnly() {
        launch(.folderPlanDone, catalog: .sample)
        waitForToday()
        selectFolder("Урок 4")
        waitForValue(element("todayProgress"), equals: "5 из 5. Осталось: 0")
        waitForLabel(element("todayStatus"), equals: "Выполнен")
        let start = element("practiceStartButton")
        waitForLabel(start, equals: "Учить ещё")
        start.tap()
        waitForValue(element("sessionProgress"), equals: "Ответов: 0 из 3")
        waitForHittable(element("flashcard"))
        XCTAssertFalse(element("catalogIntroCard").exists, "no catalog intro in a folder")
    }
}
