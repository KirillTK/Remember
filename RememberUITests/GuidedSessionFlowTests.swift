import XCTest

/// The guided Today session: flashcards, then a quiz, listening and spelling with the same words.
final class GuidedSessionFlowTests: E2ETestCase {
    @MainActor
    private func startFromToday() {
        waitForToday()
        let start = element("practiceStartButton")
        waitForEnabled(start)
        start.tap()
    }

    /// Flips the card and grades it Good.
    @MainActor
    private func gradeCurrentCardGood() {
        let card = element("flashcard")
        waitForHittable(card)
        card.tap()
        let good = element("gradeButton-good")
        waitForHittable(good)
        good.tap()
    }

    @MainActor
    private func waitForStep(_ text: String) {
        waitForLabel(element("guidedStepHeader"), equals: text)
    }

    @MainActor
    private func type(_ text: String) {
        let field = element("listeningAnswer")
        waitForHittable(field)
        field.tap()
        field.typeText(text)
    }

    /// Taps the tiles `letters` in order (the one-letter tiles of the word, first occurrence each).
    @MainActor
    private func buildWord(_ letters: [Character]) {
        for letter in letters {
            let tile = element("letterTile-\(letter)-0")
            waitForHittable(tile)
            tile.tap()
        }
    }

    /// One workout through all five stages and the summary (about 16 taps; typing is covered here
    /// rather than in a separate test to stay inside the step budget, hence the runtime above 30 s).
    /// The correct dictation and spelling answers move on by themselves after their feedback (no Next
    /// tap). Good on the card (2), a correct quiz answer (+0.5), a correct build the word (+0.5) and a
    /// correct dictation (+0.5) take the word to tier 3, which the Progress card shows after the session.
    @MainActor
    func testGuidedAnswersMakeTheWordLearnedAndKeepTodayDone() {
        launch(.guidedSession)
        waitForToday()
        waitForHittable(todayTab)
        startFromToday()
        waitForStep("Шаг 1 из 5 · Карточки")
        waitForTabBarHidden()
        gradeCurrentCardGood()

        waitForStep("Шаг 2 из 5 · Викторина")
        let prompt = element("quizPrompt")
        waitForHittable(prompt)
        XCTAssertTrue(["kot", "кот"].contains(prompt.label), "The quiz asks about the graded word: '\(prompt.label)'")
        let translation = prompt.label == "kot" ? "кот" : "kot"
        let option = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'quizOption-' AND label BEGINSWITH %@", translation)).firstMatch
        waitForHittable(option)
        option.tap()

        waitForStep("Шаг 3 из 5 · Соберите слово")
        buildWord(["k", "o", "t"])
        let build = element("listeningCheckButton")
        waitForEnabled(build)
        build.tap()

        waitForStep("Шаг 4 из 5 · На слух")
        type("kot")
        let check = element("listeningCheckButton")
        waitForEnabled(check)
        check.tap()

        waitForStep("Шаг 5 из 5 · Написание")
        type("kot")
        let checkAgain = element("listeningCheckButton")
        waitForEnabled(checkAgain)
        checkAgain.tap()

        XCTAssertTrue(element("guidedDone").waitForExistence(timeout: Self.defaultTimeout), "The summary is missing")
        // The day card: the plan 0 -> 1 of 1 completed in this session.
        waitForValue(element("guidedDayProgress"), equals: "1 из 1. Осталось: 0")
        waitForLabel(element("guidedDayCount"), equals: "1 из 1 слова")
        waitForLabel(element("guidedDayStatus"), equals: "Дневная цель выполнена")
        let back = element("backToPracticeButton")
        waitForHittable(back)
        back.tap()
        waitForHittable(todayTab)

        waitForValue(element("todayProgress"), equals: "1 из 1. Осталось: 0")
        waitForLabel(element("todayStatus"), equals: "Выполнен")
        scrollTo(element("studyProgressSummary"))
        waitForValue(element("studyProgressSummary"), equals: "выучено 1, учу 3, новые 0 из 4")
    }

    /// A catalog word learned during the cards is practised in the quiz although the screen's own
    /// word list may lag behind: the pool is 3 before the cards and 4 after "Learn".
    @MainActor
    func testLearnedCatalogWordIsPractisedInTheQuiz() {
        launch(.guidedCatalog, catalog: .sample)
        startFromToday()
        let intro = element("catalogIntroCard")
        XCTAssertTrue(intro.waitForExistence(timeout: Self.defaultTimeout), "The intro card did not appear")
        waitFor(intro, "label CONTAINS 'woda'", "Intro card label is '\(intro.label)', expected 'woda'")
        let learn = element("catalogLearnButton")
        waitForHittable(learn)
        learn.tap()
        gradeCurrentCardGood()

        waitForStep("Шаг 2 из 5 · Викторина")
        let prompt = element("quizPrompt")
        waitForHittable(prompt)
        XCTAssertTrue(["woda", "вода"].contains(prompt.label), "The quiz asks about the learned word: '\(prompt.label)'")
    }

    /// The plan is done and a due review is left beyond it: the hero says "Continue" (the Russian label is asserted below), and the done
    /// card reports the words as beyond the plan while the bar stays full. The quiz pool is 3, so the
    /// session is cards, build the word, listening and spelling (the quiz step is skipped). Build the word
    /// is answered wrong on purpose: a filled cell is emptied and refilled first, and a wrong answer
    /// shows the built word without auto-advancing.
    @MainActor
    func testSessionAfterThePlanReportsWordsBeyondThePlan() {
        launch(.offPlanDue)
        waitForToday()
        waitForValue(element("todayProgress"), equals: "1 из 1. Осталось: 0")
        waitForLabel(element("practiceStartButton"), equals: "Продолжить")
        startFromToday()
        waitForStep("Шаг 1 из 4 · Карточки")
        gradeCurrentCardGood()

        waitForStep("Шаг 2 из 4 · Соберите слово")
        buildWord(["t", "o", "k"])
        let slot = element("letterSlot-1")
        waitForHittable(slot)
        slot.tap()
        let buildCheck = element("listeningCheckButton")
        XCTAssertTrue(buildCheck.wait(for: \.isEnabled, toEqual: false, timeout: Self.defaultTimeout),
                      "Check stays disabled while a cell is empty")
        buildWord(["t"])
        waitForEnabled(buildCheck)
        buildCheck.tap()
        waitFor(element("listeningFeedback"), "label CONTAINS 'Ваш ответ: tok'",
                "The feedback does not show the built word 'tok'")
        let buildNext = element("listeningNextButton")
        waitForHittable(buildNext)
        buildNext.tap()

        waitForStep("Шаг 3 из 4 · На слух")
        type("x")
        let check = element("listeningCheckButton")
        waitForEnabled(check)
        check.tap()
        let next = element("listeningNextButton")
        waitForHittable(next)
        next.tap()

        waitForStep("Шаг 4 из 4 · Написание")
        type("kot")
        let checkAgain = element("listeningCheckButton")
        waitForEnabled(checkAgain)
        checkAgain.tap()

        XCTAssertTrue(element("guidedDone").waitForExistence(timeout: Self.defaultTimeout), "The summary is missing")
        waitForValue(element("guidedDayProgress"), equals: "1 из 1. Осталось: 0")
        waitForLabel(element("guidedDayStatus"), equals: "+1 сверх плана")
    }
}
