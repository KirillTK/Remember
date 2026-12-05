import XCTest

/// The word catalog: Today's day-1 plan, intro cards, Learn, "I already know this" with undo, the
/// Sets folders and the topics (Account row and wizard step). Runs on the deterministic `sample`
/// catalog (seven pl ← ru concepts); every other E2E class keeps the default `none`.
final class CatalogFlowTests: E2ETestCase {
    @MainActor
    private func tap(_ id: String) {
        let row = element(id)
        waitForHittable(row)
        row.tap()
    }

    /// The intro card announces its term in its label.
    @MainActor
    private func waitForIntro(containing term: String, file: StaticString = #filePath, line: UInt = #line) {
        let card = element("catalogIntroCard")
        XCTAssertTrue(card.waitForExistence(timeout: Self.defaultTimeout), "Intro card did not appear",
                      file: file, line: line)
        waitFor(card, "label CONTAINS '\(term)'", "Intro card label is '\(card.label)', expected '\(term)'",
                file: file, line: line)
    }

    @MainActor
    func testDayOneWithCatalogShowsNewWordsPlan() {
        launch(.catalogStart, catalog: .sample)
        waitForToday()
        waitForLabel(element("todaySplitNew"), equals: "5 новых")
        XCTAssertFalse(element("todayEmptyTitle").exists, "a pair with a catalog has a plan on day 1")
        let start = element("practiceStartButton")
        waitForEnabled(start)
        XCTAssertEqual(start.label, "Начать")
    }

    /// Sets are virtual rows: every topic is listed (empty ones too), a row opens the Set screen and
    /// never filters the Dictionary.
    @MainActor
    func testFolderSheetListsEverySetAndOpensSetScreen() {
        launch(.catalogStart, catalog: .sample)
        waitForToday()
        waitForDictionary()
        tap("folderPickerButton")
        waitForHittable(element("folderOption-set-a1.home"))
        tap("folderOption-set-a1.food")
        waitForLabel(element("catalogSetTitle"), equals: "Еда и напитки")
        waitForValue(element("catalogSetWord-water.noun"), equals: "новое")
        goBack()
        waitForLabel(element("folderPickerButton"), equals: "Папка: Все папки")
    }

    /// "Learn set" shows the intro cards of that topic only (chleb, not the higher-ranked dom).
    @MainActor
    func testLearnSetIntroducesOnlyItsTopic() {
        launch(.catalogStart, catalog: .sample)
        waitForToday()
        tap("todaySetTile-a1.food")
        tap("catalogSetLearnButton")
        waitForIntro(containing: "woda")
        tap("catalogLearnButton")
        waitForIntro(containing: "chleb")
        goBack()
        waitForValue(element("catalogSetWord-water.noun"), equals: "учу")
    }

    @MainActor
    func testSetScreenShowsStatusesAndPreview() {
        launch(.catalogSets, catalog: .sample)
        waitForToday()
        tap("folderPickerButton")
        tap("folderOption-set-a1.food")
        waitForLabel(element("catalogSetTitle"), equals: "Еда и напитки")
        waitForValue(element("catalogSetWord-water.noun"), equals: "знаю")
        waitForValue(element("catalogSetWord-bread.noun"), equals: "учу")
        waitForValue(element("catalogSetWord-apple.noun"), equals: "новое")
        tap("catalogSetWord-apple.noun")
        waitFor(element("catalogWordPreview"), "label CONTAINS 'яблоко'", "the preview shows the translation")
        tap("catalogWordPreviewClose")
        XCTAssertTrue(element("catalogWordPreview").waitForNonExistence(timeout: Self.defaultTimeout),
                      "the preview closes")
    }

    @MainActor
    func testAllSetsListAndDoneState() {
        launch(.catalogSets, catalog: .sample)
        waitForToday()
        tap("todaySetsAllButton")
        XCTAssertTrue(element("setListRow-a1.travel").waitForExistence(timeout: Self.defaultTimeout),
                      "the list shows every set")
        tap("setListRow-a1.nature")
        XCTAssertTrue(element("catalogSetDoneLine").waitForExistence(timeout: Self.defaultTimeout),
                      "a set with nothing to learn or review shows the done line")
        XCTAssertFalse(element("catalogSetLearnButton").exists, "and no button")
    }

    /// 50/50 plan: the selected topic's intro comes first, then an own word follows.
    @MainActor
    func testPlanSplitInterleavesIntroWithOwnWord() {
        launch(.catalogSets, catalog: .sample)
        waitForToday()
        waitForLabel(element("todaySplitNew"), equals: "5 новых")
        tap("practiceStartButton")
        waitForIntro(containing: "pociąg")
        tap("catalogLearnButton")
        XCTAssertTrue(element("flashcard").waitForExistence(timeout: Self.defaultTimeout),
                      "an own word follows the intro")
    }

    @MainActor
    func testIKnowItUndoRestoresTheCard() {
        launch(.catalogStart, catalog: .sample, undoSeconds: Self.catalogUndoSeconds)
        waitForToday()
        tap("practiceStartButton")
        waitForIntro(containing: "woda")
        tap("catalogKnownButton")
        XCTAssertTrue(element("catalogUndoBanner").waitForExistence(timeout: Self.defaultTimeout),
                      "the undo banner appears")
        waitForIntro(containing: "dom")
        tap("catalogUndoButton")
        XCTAssertTrue(element("catalogUndoBanner").wait(for: \.exists, toEqual: false, timeout: Self.defaultTimeout),
                      "the banner disappears after Undo")
        waitForIntro(containing: "woda")
    }

    /// Known on the very last card: the guided session waits for the undo banner instead of moving
    /// on, and Undo brings the card back.
    @MainActor
    func testIKnowItOnTheLastCardStaysUndoable() {
        launch(.guidedCatalog, catalog: .sample, undoSeconds: Self.catalogUndoSeconds)
        waitForToday()
        tap("practiceStartButton")
        waitForIntro(containing: "woda")
        tap("catalogKnownButton")
        XCTAssertTrue(element("catalogUndoBanner").waitForExistence(timeout: Self.defaultTimeout),
                      "the undo banner appears")
        XCTAssertFalse(element("quizPrompt").exists, "the session did not move on while the banner is up")
        XCTAssertFalse(element("guidedDone").exists, "the session did not finish while the banner is up")
        tap("catalogUndoButton")
        waitForIntro(containing: "woda")
    }

    @MainActor
    func testIKnowItCommitsWhenLeavingTheSession() {
        launch(.catalogStart, catalog: .sample, undoSeconds: Self.catalogUndoSeconds)
        waitForToday()
        tap("practiceStartButton")
        waitForIntro(containing: "woda")
        tap("catalogKnownButton")
        XCTAssertTrue(element("catalogUndoBanner").waitForExistence(timeout: Self.defaultTimeout),
                      "the undo banner appears")
        goBack()
        waitForDictionary()
        XCTAssertTrue(app.staticTexts["woda"].waitForExistence(timeout: Self.defaultTimeout),
                      "leaving the session commits the known word")
    }

    @MainActor
    func testAccountTopicsRowSavesSelection() {
        launch(.catalogStart, catalog: .sample)
        waitForToday()
        openAccount()
        waitForValue(element("studyPlanTopics"), equals: "Все темы")
        scrollTo(element("studyPlanTopics"))  // the Streak section pushes it below the fold
        tap("studyPlanTopics")
        tap("catalogTopic-home")
        waitForHittable(element("catalogTopic-home"))
        XCTAssertTrue(element("catalogTopic-home").wait(for: \.isSelected, toEqual: true,
                                                        timeout: Self.defaultTimeout),
                      "the tapped topic is selected")
        goBack()
        waitForValue(element("studyPlanTopics"), equals: "Дом")
    }

    @MainActor
    func testWizardShowsTopicsStepForPairWithCatalog() {
        launch(.freshInstall, catalog: .sample)
        tap("wizardContinueWithoutAccount")
        tap("wizardNextButton")
        tap("wizardTranslationNextButton")
        XCTAssertTrue(kicker("Шаг 4 из 5").waitForExistence(timeout: Self.defaultTimeout), "topics is step 4 of 5")
        tap("catalogTopic-food")
        tap("wizardTopicsNextButton")
        XCTAssertTrue(kicker("Шаг 5 из 5").waitForExistence(timeout: Self.defaultTimeout), "daily load is step 5 of 5")
        tap("wizardStartButton")
        waitForToday()
        openAccount()
        waitForValue(element("studyPlanTopics"), equals: "Еда и напитки")
    }
}
