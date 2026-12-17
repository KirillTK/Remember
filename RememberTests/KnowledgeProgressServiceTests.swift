import XCTest
@testable import Remember

final class KnowledgeProgressServiceTests: XCTestCase {
    func testTypingExactAnswerRaisesTierAndLeavesSoftMisses() {
        let word = makeWord(tier: 2, softMisses: 1)

        let result = KnowledgeProgressService.apply(.typed(expected: "łódź", submitted: " ŁÓDŹ "),
                                                    exercise: .typing, to: word)

        XCTAssertTrue(result.isCorrect)
        XCTAssertEqual(result.tier, 3)
        XCTAssertEqual(word.consecutiveSoftMisses, 1)
    }

    func testCoefficientTableMatchesTheSpec() {
        XCTAssertEqual(PracticeExercise.quiz.steps, KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2))
        XCTAssertEqual(PracticeExercise.listeningChoice.steps, KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2))
        XCTAssertEqual(PracticeExercise.dictation.steps, KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2))
        XCTAssertEqual(PracticeExercise.letters.steps, KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2))
        XCTAssertEqual(PracticeExercise.typing.steps, KnowledgeSteps(correct: 4, nearMiss: -1, miss: -2))
    }

    private let expected = "abcdefghij"
    private let near = "abcdefXXXX"      // 0.6
    private let boundary = "abcdeXXXXX"  // 0.5
    private let far = "aXXXXXXXXX"       // 0.1

    func testEveryTableRow() {
        let typed = { (submitted: String) in KnowledgeAnswer.typed(expected: self.expected, submitted: submitted) }
        let rows: [(PracticeExercise, KnowledgeAnswer, Bool, Double?, Int, Int, Bool)] = [
            (.quiz, .choice(isCorrect: true), true, nil, 1, 2, false),
            (.quiz, .choice(isCorrect: false), false, nil, 1, -2, false),
            (.listeningChoice, .choice(isCorrect: true), true, nil, 1, 2, false),
            (.listeningChoice, .choice(isCorrect: false), false, nil, 1, -2, false),
            (.dictation, typed(expected), true, 1, 1, 2, false),
            (.dictation, typed(near), false, 0.6, 1, -2, false),
            (.dictation, typed(boundary), false, 0.5, 1, -2, false),
            (.dictation, typed(far), false, 0.1, 1, -2, false),
            (.letters, .choice(isCorrect: true), true, nil, 1, 2, false),
            (.letters, .choice(isCorrect: false), false, nil, 1, -2, false),
            (.typing, typed(expected), true, 1, 2, 0, true),
            (.typing, typed(near), false, 0.6, 1, -1, false),
            (.typing, typed(boundary), false, 0.5, 1, -2, false),
            (.typing, typed(far), false, 0.1, 1, -2, false),
        ]
        for (exercise, answer, isCorrect, similarity, tier, quarters, changed) in rows {
            let word = gameWord(tier: 1, quarters: 0, base: 1)
            let result = KnowledgeProgressService.apply(answer, exercise: exercise, to: word)
            let label = "\(exercise) \(answer)"
            XCTAssertEqual(result.isCorrect, isCorrect, label)
            XCTAssertEqual(result.similarity ?? -1, similarity ?? -1, accuracy: 0.0001, label)
            XCTAssertEqual(result.tier, tier, label)
            XCTAssertEqual(word.gameTierQuarters, quarters, label)
            XCTAssertEqual(result.tierChanged, changed, label)
        }
    }

    func testSimilarityExactlyHalfIsAMissNotANearMiss() {
        for (exercise, miss, nearMiss) in [(PracticeExercise.dictation, -2, -2), (.typing, -2, -1)] {
            let half = gameWord(tier: 2, quarters: 0, base: 2)
            KnowledgeProgressService.apply(.typed(expected: expected, submitted: boundary), exercise: exercise, to: half)
            let sixty = gameWord(tier: 2, quarters: 0, base: 2)
            KnowledgeProgressService.apply(.typed(expected: expected, submitted: near), exercise: exercise, to: sixty)
            XCTAssertEqual(half.gameTierQuarters, miss)
            XCTAssertEqual(sixty.gameTierQuarters, nearMiss)
        }
    }

    func testBoundsAtZeroAndThree() {
        func run(_ tier: Int, _ quarters: Int, _ exercise: PracticeExercise, _ answer: KnowledgeAnswer)
            -> (Int, Int, Bool) {
            let word = gameWord(tier: tier, quarters: quarters, base: tier)
            let result = KnowledgeProgressService.apply(answer, exercise: exercise, to: word)
            return (word.knowledgeTier ?? -1, word.gameTierQuarters, result.tierChanged)
        }
        let exact = KnowledgeAnswer.typed(expected: expected, submitted: expected)
        let wrong = KnowledgeAnswer.typed(expected: expected, submitted: far)
        XCTAssertTrue(run(3, 0, .dictation, exact) == (3, 0, false))
        XCTAssertTrue(run(3, -1, .quiz, .choice(isCorrect: true)) == (3, 0, false))
        XCTAssertTrue(run(2, 3, .typing, exact) == (3, 0, true))
        XCTAssertTrue(run(0, 0, .dictation, wrong) == (0, 0, false))
        XCTAssertTrue(run(0, 1, .dictation, wrong) == (0, 0, false))
        XCTAssertTrue(run(1, -3, .dictation, wrong) == (0, 0, true))
    }

    func testQuartersCarryAcrossPracticeKindsAndGames() {
        let word = gameWord(tier: 1, quarters: 3, base: 1)
        KnowledgeProgressService.apply(.choice(isCorrect: true), exercise: .quiz, to: word)
        XCTAssertEqual([word.knowledgeTier, word.gameTierQuarters, word.gameTierBase], [2, 1, 2])
        for _ in 0..<3 { KnowledgeProgressService.applyGameStep(1, to: word) }
        XCTAssertEqual([word.knowledgeTier, word.gameTierQuarters], [3, 0])
        KnowledgeProgressService.apply(.typed(expected: expected, submitted: near), exercise: .typing, to: word)
        XCTAssertEqual([word.knowledgeTier, word.gameTierQuarters], [3, -1])
        for _ in 0..<3 { KnowledgeProgressService.applyGameStep(-1, to: word) }
        XCTAssertEqual([word.knowledgeTier, word.gameTierQuarters], [2, 0])
        let low = gameWord(tier: 2, quarters: -3, base: 2)
        KnowledgeProgressService.apply(.typed(expected: expected, submitted: far), exercise: .typing, to: low)
        XCTAssertEqual([low.knowledgeTier, low.gameTierQuarters], [1, -1])
    }

    func testOneDayToTierThreeWithoutCap() {
        let word = gameWord(tier: 0)
        let choice = KnowledgeAnswer.choice(isCorrect: true)
        KnowledgeProgressService.apply(choice, exercise: .listeningChoice, to: word)
        KnowledgeProgressService.apply(choice, exercise: .listeningChoice, to: word)
        XCTAssertEqual([word.knowledgeTier, word.gameTierQuarters], [1, 0])
        let exact = KnowledgeAnswer.typed(expected: "kot", submitted: "kot")
        KnowledgeProgressService.apply(exact, exercise: .typing, to: word)
        XCTAssertEqual(word.knowledgeTier, 2)
        KnowledgeProgressService.apply(.choice(isCorrect: true), exercise: .letters, to: word)
        KnowledgeProgressService.apply(exact, exercise: .dictation, to: word)
        XCTAssertEqual([word.knowledgeTier, word.gameTierQuarters], [3, 0])
    }

    func testPracticeAnswersNeverTouchSoftMisses() {
        let word = gameWord(tier: 2)
        word.consecutiveSoftMisses = 1
        for exercise in [PracticeExercise.quiz, .listeningChoice, .dictation, .typing, .letters] {
            KnowledgeProgressService.apply(.choice(isCorrect: false), exercise: exercise, to: word)
            KnowledgeProgressService.apply(.typed(expected: expected, submitted: near), exercise: exercise, to: word)
            KnowledgeProgressService.apply(.typed(expected: expected, submitted: expected), exercise: exercise, to: word)
        }
        XCTAssertEqual(word.consecutiveSoftMisses, 1)
    }

    func testFlashcardGradeSetsTierDirectlyAndLeavesSoftMisses() {
        let word = makeWord(tier: 3, softMisses: 1)

        KnowledgeProgressService.setTier(from: .hard, on: word)

        XCTAssertEqual(word.knowledgeTier, 1)
        XCTAssertEqual(word.consecutiveSoftMisses, 1)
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

        let result = KnowledgeProgressService.apply(.typed(expected: "pić / wypić", submitted: "pić"),
                                                    exercise: .typing, to: word)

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
        XCTAssertEqual(word.consecutiveSoftMisses, 1)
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

    func testSameDayRepeatDoesNotClimbToTheTopTier() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let word = makeWord(tier: 2)
        word.fsrsLastReviewedAt = now.addingTimeInterval(-60)
        KnowledgeProgressService.setTier(from: .easy, on: word, now: now)
        XCTAssertEqual(word.knowledgeTier, 2, "same-day repeat is capped")
        KnowledgeProgressService.setTier(from: .again, on: word, now: now)
        KnowledgeProgressService.setTier(from: .good, on: word, now: now)
        XCTAssertEqual(word.knowledgeTier, 2, "a same-day recovery still reaches 2")
        let top = makeWord(tier: 3)
        top.fsrsLastReviewedAt = now
        KnowledgeProgressService.setTier(from: .good, on: top, now: now)
        XCTAssertEqual(top.knowledgeTier, 3, "the cap never lowers a tier")
        word.fsrsLastReviewedAt = now.addingTimeInterval(-2 * 86_400)
        KnowledgeProgressService.setTier(from: .good, on: word, now: now)
        XCTAssertEqual(word.knowledgeTier, 3, "a later day climbs")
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
