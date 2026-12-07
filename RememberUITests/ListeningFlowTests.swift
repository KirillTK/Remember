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
}
