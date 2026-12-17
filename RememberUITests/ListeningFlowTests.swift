import XCTest

/// Regular Listening mode (not the guided session).
final class ListeningFlowTests: E2ETestCase {
    /// A wrong answer shows the word with its translation, and at the largest text size the Next button is
    /// scrolled into view by itself. The tab bar is hidden on the practice screen. Two checks share
    /// one flow to stay inside the step budget.
    @MainActor
    func testWrongAnswerShowsTranslationAndNextIsReachableAtLargestText() {
        launch(.basicVocabulary, contentSize: .accessibility5)
        waitForToday()
        waitForHittable(todayTab)
        let row = element("listeningModeRow")
        scrollTo(row)
        row.tap()
        waitForTabBarHidden()

        let prompt = element("listeningPrompt")
        XCTAssertTrue(prompt.waitForExistence(timeout: Self.defaultTimeout), "The translation prompt is missing")
        let translation = prompt.label
        let field = element("listeningAnswer")
        scrollTo(field)
        XCTAssertTrue(app.keyboards.firstMatch.wait(for: \.exists, toEqual: true, timeout: Self.defaultTimeout),
                      "The spelling field is not focused on the first question")
        field.tap()
        // Return submits the answer: at AX5 the open keyboard covers the Check button.
        field.typeText("x\n")

        let feedback = element("listeningFeedback")
        XCTAssertTrue(feedback.waitForExistence(timeout: Self.defaultTimeout), "The feedback is missing")
        waitFor(feedback, "label BEGINSWITH 'Правильный ответ: ' AND label CONTAINS ' — \(translation)'",
                "The feedback is '\(feedback.label)', expected the word and '\(translation)'")
        let next = element("listeningNextButton")
        waitForHittable(next)
        next.tap()
        XCTAssertTrue(app.keyboards.firstMatch.wait(for: \.exists, toEqual: true, timeout: Self.defaultTimeout),
                      "The spelling field is not focused on the next question")
        waitForValue(element("sessionProgress"), equals: "Ответов: 1 из 5")
    }

    /// The Spelling row (Other practice) asks the typed task and grades the word. One-word fixture;
    /// the correct answer moves on to the result by itself.
    @MainActor
    func testSpellingRowGradesTheTypedWord() {
        launch(.buildWord)
        waitForToday()
        waitForHittable(todayTab)
        let row = element("spellingModeRow")
        scrollTo(row)
        row.tap()
        waitForTabBarHidden()

        let field = element("listeningAnswer")
        waitForHittable(field)
        field.tap()
        field.typeText("kot")
        let check = element("listeningCheckButton")
        waitForEnabled(check)
        check.tap()
        waitForLabel(element("listeningResultScore"), equals: "1 из 1")
    }

    /// The Build the word row: tiles fill the cells in order, Check grades the built word and the
    /// result screen follows the auto-advance (no Next tap, so no race with the timer).
    @MainActor
    func testBuildTheWordRowSolvesAndShowsTheResult() {
        launch(.buildWord)
        waitForToday()
        waitForHittable(todayTab)
        let row = element("lettersModeRow")
        scrollTo(row)
        row.tap()
        waitForTabBarHidden()

        for letter in ["k", "o", "t"] {
            let tile = element("letterTile-\(letter)-0")
            waitForHittable(tile)
            tile.tap()
        }
        let check = element("listeningCheckButton")
        waitForEnabled(check)
        check.tap()
        waitForLabel(element("listeningResultScore"), equals: "1 из 1")
    }
}
