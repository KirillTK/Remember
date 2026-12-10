import XCTest
@testable import Remember

final class KnowledgeProgressServiceTests: XCTestCase {
    func testTypedExactAnswerRaisesTierAndClearsSoftMisses() {
        let word = makeWord(tier: 2, softMisses: 1)

        let result = KnowledgeProgressService.apply(.typed(expected: "łódź", submitted: " ŁÓDŹ "), to: word)

        XCTAssertTrue(result.isCorrect)
        XCTAssertEqual(result.tier, 3)
        XCTAssertEqual(word.consecutiveSoftMisses, 0)
    }

    func testSeventyPercentNearMissDropsTierOnlyAfterTwoConsecutiveMisses() {
        let word = makeWord(tier: 3)
        let expected = "abcdefghij"
        let seventyPercentMatch = "abcdeXgXYj"

        let first = KnowledgeProgressService.apply(.typed(expected: expected, submitted: seventyPercentMatch), to: word)
        XCTAssertEqual(first.similarity ?? -1, 0.7, accuracy: 0.0001)
        XCTAssertEqual(first.tier, 3)
        XCTAssertEqual(word.consecutiveSoftMisses, 1)

        let second = KnowledgeProgressService.apply(.typed(expected: expected, submitted: seventyPercentMatch), to: word)
        XCTAssertEqual(second.tier, 2)
        XCTAssertEqual(word.consecutiveSoftMisses, 0)
    }

    func testBelowSeventyPercentDropsTierImmediately() {
        let word = makeWord(tier: 3)

        let result = KnowledgeProgressService.apply(.typed(expected: "abcdefghij", submitted: "abcdXXXXXX"), to: word)

        XCTAssertEqual(result.similarity ?? -1, 0.4, accuracy: 0.0001)
        XCTAssertEqual(result.tier, 2)
        XCTAssertEqual(word.consecutiveSoftMisses, 0)
    }

    func testCorrectTypedAnswerClearsSoftMissStreak() {
        let word = makeWord(tier: 3, softMisses: 1)

        _ = KnowledgeProgressService.apply(.typed(expected: "woda", submitted: "woda"), to: word)

        XCTAssertEqual(word.consecutiveSoftMisses, 0)
        XCTAssertEqual(word.knowledgeTier, 3)
    }

    func testChoiceAnswersMoveOneTierAndStayWithinBounds() {
        let word = makeWord(tier: 0)
        XCTAssertEqual(KnowledgeProgressService.apply(.choice(isCorrect: false), to: word).tier, 0)
        XCTAssertEqual(KnowledgeProgressService.apply(.choice(isCorrect: true), to: word).tier, 1)
        word.knowledgeTier = 3
        XCTAssertEqual(KnowledgeProgressService.apply(.choice(isCorrect: true), to: word).tier, 3)
        XCTAssertEqual(KnowledgeProgressService.apply(.choice(isCorrect: false), to: word).tier, 2)
    }

    func testFlashcardGradeSetsTierDirectlyAndResetsSoftMisses() {
        let word = makeWord(tier: 3, softMisses: 1)

        KnowledgeProgressService.setTier(from: .hard, on: word)

        XCTAssertEqual(word.knowledgeTier, 1)
        XCTAssertEqual(word.consecutiveSoftMisses, 0)
    }

    func testLegacyWordsDeriveTierFromSavedGradeOrExistingSRS() {
        let easyWord = makeWord(tier: nil)
        easyWord.lastReviewGradeRawValue = ReviewGrade.easy.rawValue
        XCTAssertEqual(KnowledgeProgressService.tier(for: easyWord), 3)

        let reviewedWord = makeWord(tier: nil)
        reviewedWord.repetitions = 2
        XCTAssertEqual(KnowledgeProgressService.tier(for: reviewedWord), 2)

        XCTAssertEqual(KnowledgeProgressService.tier(for: makeWord(tier: nil)), 0)
    }

    func testSimilarityNormalizesCaseWhitespaceAndUnicodeButKeepsDiacriticsMeaningful() {
        XCTAssertEqual(KnowledgeProgressService.similarity(expected: " ŁÓDŹ ", submitted: "łódź"), 1)
        XCTAssertEqual(KnowledgeProgressService.similarity(expected: "żółć", submitted: "z\u{0307}ółć"), 1)
        XCTAssertLessThan(KnowledgeProgressService.similarity(expected: "łódź", submitted: "lodz"), 0.7)
        XCTAssertEqual(KnowledgeProgressService.similarity(expected: "", submitted: ""), 0)
        XCTAssertEqual(KnowledgeProgressService.similarity(expected: "woda", submitted: ""), 0)
    }

    func testSimilarityAcceptsAnyOneSlashVariantOrTheWholeString() {
        let expected = "pić / wypić"
        for submitted in ["pić", "wypić", " WYPIĆ ", "pić / wypić", "pić/wypić"] {
            XCTAssertEqual(KnowledgeProgressService.similarity(expected: expected, submitted: submitted), 1, submitted)
        }
        XCTAssertEqual(KnowledgeProgressService.similarity(expected: expected, submitted: "wypic"), 0.8, accuracy: 0.0001)
    }

    func testSimilarityIgnoresEmptySlashSegments() {
        XCTAssertEqual(KnowledgeProgressService.similarity(expected: "pić //", submitted: "pić"), 1)
        XCTAssertEqual(KnowledgeProgressService.similarity(expected: "/ pić", submitted: "pić"), 1)
        XCTAssertEqual(KnowledgeProgressService.similarity(expected: "pić/", submitted: "pić"), 1)
        XCTAssertEqual(KnowledgeProgressService.similarity(expected: "pić / wypić", submitted: ""), 0)
        XCTAssertLessThan(KnowledgeProgressService.similarity(expected: "pić / wypić", submitted: "/"), 1)
        XCTAssertEqual(KnowledgeProgressService.similarity(expected: "/", submitted: "/"), 0)
    }

    func testTypedSlashVariantIsCorrectAndRaisesTier() {
        XCTAssertTrue(KnowledgeProgressService.isCorrect(.typed(expected: "pić / wypić", submitted: "wypić")))
        let word = makeWord(tier: 1)

        let result = KnowledgeProgressService.apply(.typed(expected: "pić / wypić", submitted: "pić"), to: word)

        XCTAssertTrue(result.isCorrect)
        XCTAssertEqual(result.tier, 2)
    }

    private func makeWord(tier: Int?, softMisses: Int = 0) -> Word {
        let word = Word(russian: "вода", polish: "woda", side: .term)
        word.knowledgeTier = tier
        word.consecutiveSoftMisses = softMisses
        return word
    }

    // MARK: Word-game quarter steps

    private func gameWord(tier: Int?, quarters: Int = 0, base: Int? = nil) -> Word {
        let word = makeWord(tier: tier)
        word.gameTierQuarters = quarters
        word.gameTierBase = base
        return word
    }

    func testFourPositiveStepsRaiseTheTierAndResetTheAccumulator() {
        let word = gameWord(tier: 2)
        word.consecutiveSoftMisses = 1
        for _ in 0..<3 { XCTAssertFalse(KnowledgeProgressService.applyGameStep(1, to: word).tierChanged) }
        XCTAssertEqual(word.knowledgeTier, 2)
        XCTAssertEqual(word.gameTierQuarters, 3)
        let outcome = KnowledgeProgressService.applyGameStep(1, to: word)
        XCTAssertEqual(outcome.tier, 3)
        XCTAssertTrue(outcome.tierChanged)
        XCTAssertEqual(word.knowledgeTier, 3)
        XCTAssertEqual(word.gameTierQuarters, 0)
        XCTAssertEqual(word.gameTierBase, 3)
        XCTAssertEqual(word.consecutiveSoftMisses, 0)
    }

    func testOppositeStepsCancelAndFourNegativeStepsLowerTheTier() {
        let word = gameWord(tier: 1)
        for _ in 0..<3 { KnowledgeProgressService.applyGameStep(1, to: word) }
        KnowledgeProgressService.applyGameStep(-1, to: word)
        XCTAssertEqual(word.gameTierQuarters, 2)
        KnowledgeProgressService.applyGameStep(-1, to: word)
        KnowledgeProgressService.applyGameStep(-1, to: word)
        KnowledgeProgressService.applyGameStep(-1, to: word)
        KnowledgeProgressService.applyGameStep(-1, to: word)
        XCTAssertEqual(word.knowledgeTier, 1, "-2 after the cancel is not a full step yet")
        XCTAssertEqual(word.gameTierQuarters, -2)
        KnowledgeProgressService.applyGameStep(-1, to: word)
        let outcome = KnowledgeProgressService.applyGameStep(-1, to: word)
        XCTAssertEqual(outcome.tier, 0)
        XCTAssertEqual(word.gameTierQuarters, 0)
        XCTAssertEqual(word.gameTierBase, 0)
    }

    func testStepsPastABoundAreDroppedWithoutBuildUp() {
        let top = gameWord(tier: 3)
        for _ in 0..<6 { XCTAssertFalse(KnowledgeProgressService.applyGameStep(1, to: top).tierChanged) }
        XCTAssertEqual(top.gameTierQuarters, 0)
        XCTAssertEqual(top.knowledgeTier, 3)
        let bottom = gameWord(tier: 0)
        for _ in 0..<6 { XCTAssertFalse(KnowledgeProgressService.applyGameStep(-1, to: bottom).tierChanged) }
        XCTAssertEqual(bottom.gameTierQuarters, 0)
        XCTAssertEqual(bottom.knowledgeTier, 0)
        // Dropping a step does not stop the opposite direction from working.
        KnowledgeProgressService.applyGameStep(-1, to: top)
        XCTAssertEqual(top.gameTierQuarters, -1)
    }

    func testAStaleBaseRestartsFromZero() {
        let word = gameWord(tier: 2, quarters: 3, base: 1)
        KnowledgeProgressService.applyGameStep(1, to: word)
        XCTAssertEqual(word.gameTierQuarters, 1, "the quiz or sync tier change made the quarters stale")
        XCTAssertEqual(word.gameTierBase, 2)
        XCTAssertEqual(word.knowledgeTier, 2)
    }

    func testANilTierIsMaterializedFromTheDerivedTier() {
        let word = gameWord(tier: nil)
        word.repetitions = 3
        word.easeFactor = 2.5
        KnowledgeProgressService.applyGameStep(1, to: word)
        XCTAssertEqual(word.knowledgeTier, 2)
        XCTAssertEqual(word.gameTierQuarters, 1)
    }

    func testAQuizStepWithPendingQuartersIsExactlyOneTierAndResetsThem() {
        let word = gameWord(tier: 1, quarters: 3, base: 1)
        let result = KnowledgeProgressService.apply(.choice(isCorrect: true), to: word)
        XCTAssertEqual(result.tier, 2)
        XCTAssertEqual(word.gameTierQuarters, 0)
        XCTAssertNil(word.gameTierBase)
        // A typed exact answer resets too.
        let typed = gameWord(tier: 1, quarters: -2, base: 1)
        KnowledgeProgressService.apply(.typed(expected: "a", submitted: "a"), to: typed)
        XCTAssertEqual(typed.gameTierQuarters, 0)
        XCTAssertNil(typed.gameTierBase)
    }

    func testSetTierFromAGradeResetsTheQuartersOnlyWhenTheTierChanges() {
        let word = gameWord(tier: 1, quarters: 3, base: 1)
        KnowledgeProgressService.setTier(from: .good, on: word)
        XCTAssertEqual(word.knowledgeTier, 2)
        XCTAssertEqual(word.gameTierQuarters, 0)
        XCTAssertNil(word.gameTierBase)
        let same = gameWord(tier: 3, quarters: 2, base: 3)
        KnowledgeProgressService.setTier(from: .good, on: same)
        XCTAssertEqual(same.gameTierQuarters, 2, "the same tier keeps the quarters")
    }

    func testFlashcardGoodAndEasyClimbOneStep() {
        for grade in [ReviewGrade.good, .easy] {
            for (from, to) in [(0, 2), (1, 2), (2, 3), (3, 3)] {
                let word = makeWord(tier: from)
                KnowledgeProgressService.setTier(from: grade, on: word)
                XCTAssertEqual(word.knowledgeTier, to, "\(grade) from \(from)")
            }
        }
        let hard = makeWord(tier: 3)
        KnowledgeProgressService.setTier(from: .hard, on: hard)
        XCTAssertEqual(hard.knowledgeTier, 1)
        KnowledgeProgressService.setTier(from: .again, on: hard)
        XCTAssertEqual(hard.knowledgeTier, 0)
        let twice = makeWord(tier: nil)
        twice.repetitions = 0
        KnowledgeProgressService.setTier(from: .easy, on: twice)
        XCTAssertEqual(twice.knowledgeTier, 2)
        KnowledgeProgressService.setTier(from: .easy, on: twice)
        XCTAssertEqual(twice.knowledgeTier, 3)
    }

    func testIsLearnedAndMarkKnown() {
        for tier in 0...3 {
            XCTAssertEqual(KnowledgeProgressService.isLearned(makeWord(tier: tier)), tier == 3)
        }
        let legacy = makeWord(tier: nil)
        legacy.lastReviewGradeRawValue = ReviewGrade.easy.rawValue
        XCTAssertTrue(KnowledgeProgressService.isLearned(legacy))
        let fresh = makeWord(tier: nil)
        KnowledgeProgressService.markKnown(fresh)
        XCTAssertEqual(fresh.knowledgeTier, 3)
        XCTAssertTrue(KnowledgeProgressService.isLearned(fresh))
    }

    func testAnUnchangedTierSoftMissKeepsTheQuarters() {
        let word = gameWord(tier: 3, quarters: 0, base: 3)
        word.gameTierQuarters = -2
        KnowledgeProgressService.apply(.typed(expected: "abcdefghij", submitted: "abcdeXgXYj"), to: word)
        XCTAssertEqual(word.knowledgeTier, 3)
        XCTAssertEqual(word.consecutiveSoftMisses, 1)
        XCTAssertEqual(word.gameTierQuarters, -2)
        XCTAssertEqual(word.gameTierBase, 3)
    }

    func testStepsOutsidePlusMinusOneAreClamped() {
        let word = gameWord(tier: 2)
        KnowledgeProgressService.applyGameStep(7, to: word)
        XCTAssertEqual(word.gameTierQuarters, 1)
        KnowledgeProgressService.applyGameStep(-9, to: word)
        XCTAssertEqual(word.gameTierQuarters, 0)
        KnowledgeProgressService.applyGameStep(0, to: word)
        XCTAssertEqual(word.gameTierQuarters, 0)
    }
}
