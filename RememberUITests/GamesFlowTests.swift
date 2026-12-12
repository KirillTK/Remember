import XCTest

/// The word games: Today warm-up card → picker → a game → the result. `launch(.wordGames, games: .quick)` gives
/// a frozen clock, a stable word order and short rounds (3 answers, 2 matches, 2 pairs), so every step is
/// deterministic. Before each tap that needs new content the test waits for that content to appear.
final class GamesFlowTests: E2ETestCase {
    @MainActor
    private func openPicker() {
        waitForToday()
        let card = element("todayGamesCard")
        scrollTo(card)
        card.tap()
        // Right after the scroll settles the first tap can be swallowed on a slow simulator; tap once more.
        let first = element("gameCard-true_false")
        if !first.waitForExistence(timeout: Self.firstTapRetryDelay), card.isHittable { card.tap() }
        waitForHittable(first)
    }

    @MainActor
    private func openGame(_ id: String) {
        openPicker()
        let card = element(id)
        waitForHittable(card)
        card.tap()
    }

    /// The result screen: the banner of the first finished game (the warm-up one) can cover the toolbar.
    @MainActor
    private func waitForResult() {
        XCTAssertTrue(element("gameResultCard").waitForExistence(timeout: Self.defaultTimeout), "The result did not appear")
        dismissAchievementBannerIfPresent()
    }

    /// The whole hybrid path in one run (about 12 steps, hence the length): the knowledge step turns ryba
    /// green, the green credit moves the day plan, and the miss comes back first in Today's next batch.
    @MainActor
    func testTrueFalseGreenCountsAndMissComesBack() {
        launch(.wordGames, games: .quick)
        waitForToday()
        waitForValue(element("todayProgress"), equals: "0 из 1. Осталось: 1")
        waitForLabel(element("practiceStartButton"), equals: "Начать")
        openGame("gameCard-true_false")

        let card = element("trueFalseCard")
        waitForLabel(card, equals: "ryba = рыба")
        element("trueFalseYesButton").tap()
        waitForLabel(card, equals: "ser = молоко")
        element("trueFalseYesButton").tap()
        waitForLabel(card, equals: "mleko = молоко")
        element("trueFalseYesButton").tap()

        waitForResult()
        waitForValue(element("gameResultScore"), equals: "20")
        waitForLabel(element("gameResultPreviousBest"), equals: "Первый результат")
        XCTAssertFalse(element("gameResultRecord").exists, "a first result is not a record")
        waitForLabel(element("gameResultMissedWord-0"), equals: "ser — сыр")
        waitForLabel(element("gameResultKnowledge"), equals: "Изучили 1 слово")
        waitForLabel(element("gameResultPlanCredit"), equals: "+1 к плану дня")

        goBack()
        goBack()
        waitForToday()
        waitForValue(element("todayProgress"), equals: "1 из 1. Осталось: 0")
        waitForLabel(element("todayStatus"), equals: "Выполнен")
        let start = element("practiceStartButton")
        waitForLabel(start, equals: "Продолжить")
        start.tap()
        let flashcard = element("flashcard")
        waitForHittable(flashcard)
        XCTAssertTrue(["ser", "сыр"].contains(flashcard.label), "The miss leads the batch: '\(flashcard.label)'")
    }

    /// A 2-word folder still opens games: its words are the targets, the other words only fill in.
    @MainActor
    func testSmallFolderGamesMixInOtherWords() {
        launch(.wordGames, games: .quick)
        waitForToday()
        selectFolder("Урок 1")
        openGame("gameCard-true_false")

        let card = element("trueFalseCard")
        waitForLabel(card, equals: "dom = дом")
        // Taps during the answer feedback are ignored, so keep answering until the 3-answer round ends.
        let result = element("gameResultCard")
        for _ in 0..<12 where !result.waitForExistence(timeout: Self.firstTapRetryDelay) {
            element("trueFalseYesButton").tap()
        }

        waitForResult()
        for index in 0..<3 where element("gameResultMissedWord-\(index)").exists {
            let label = element("gameResultMissedWord-\(index)").label
            XCTAssertTrue(label.hasPrefix("kot") || label.hasPrefix("dom"), "A mixed-in word was scored: '\(label)'")
        }
    }

    @MainActor
    func testTimedPairsRoundShowsResultAndPlaysAgain() {
        launch(.wordGames, games: .quick)
        openGame("gameCard-timed_pairs")

        let term = element("pairsTerm-0")
        waitForLabel(term, equals: "ryba")
        term.tap()
        element("pairsTranslation-0").tap()
        // The new pair lands at random slots, so find both tiles by label.
        let woda = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'pairsTerm-' AND label == 'woda'")).firstMatch
        waitForHittable(woda)
        woda.tap()
        let water = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'pairsTranslation-' AND label == 'вода'")).firstMatch
        waitForHittable(water)
        water.tap()

        waitForResult()
        waitForValue(element("gameResultScore"), equals: "200")
        let again = element("gamePlayAgainButton")
        waitForHittable(again)
        again.tap()
        XCTAssertTrue(element("gameTimer").waitForExistence(timeout: Self.defaultTimeout), "A new round did not start")
    }

    @MainActor
    func testMemoryRoundRecordsBestMovesAndClosingMidRoundRecordsNothing() {
        launch(.wordGames, games: .quick)
        openGame("gameCard-memory")

        for pair in 0..<2 {
            let first = element("memoryCard-\(pair * 2)")
            waitForHittable(first)
            first.tap()
            let second = element("memoryCard-\(pair * 2 + 1)")
            waitForHittable(second)
            second.tap()
            if pair == 0 { waitForValue(first, equals: "Пара найдена") }
        }

        waitForResult()
        XCTAssertTrue(element("gameResultScore").label.contains("2"), "Two moves: '\(element("gameResultScore").label)'")
        let other = element("gameOtherGameButton")
        waitForHittable(other)
        other.tap()
        waitForValue(element("gameCard-memory"), equals: "Рекорд: 2 хода")

        // Closing a round midway records nothing.
        let trueFalse = element("gameCard-true_false")
        waitForHittable(trueFalse)
        trueFalse.tap()
        let card = element("trueFalseCard")
        waitForLabel(card, equals: "ryba = рыба")
        element("trueFalseYesButton").tap()
        waitForLabel(card, equals: "ser = молоко")
        let close = element("gameCloseButton")
        waitForHittable(close)
        close.tap()
        waitForValue(element("gameCard-true_false"), equals: "Ещё не играли")
    }


    @MainActor
    func testFewWordsShowEmptyState() {
        launch(.basicVocabulary)
        waitForToday()
        let card = element("todayGamesCard")
        scrollTo(card)
        waitForValue(card, equals: "Нужно минимум 6 слов · сейчас 5")
        card.tap()
        XCTAssertTrue(element("gamesEmptyState").waitForExistence(timeout: Self.defaultTimeout),
                      "The empty state did not appear")
        XCTAssertFalse(element("gamesOpenSetsButton").exists, "no catalog, no sets link")
    }
}
