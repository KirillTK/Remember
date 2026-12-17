import Foundation

enum KnowledgeAnswer: Equatable {
    case choice(isCorrect: Bool)
    case typed(expected: String, submitted: String)
}

/// Ring movement of one answer, in quarter tiers (4 = one tier).
struct KnowledgeSteps: Equatable {
    let correct: Int
    /// Wrong typed answer with similarity > `KnowledgeProgressService.nearMissSimilarity`.
    let nearMiss: Int
    let miss: Int
}

/// A practice that grades single answers. Adding one = a case plus its row in `steps`.
enum PracticeExercise: Equatable {
    case quiz, listeningChoice, dictation, typing, letters

    /// The one coefficient table (D2 of knowledge-scoring-service.md), in quarters.
    var steps: KnowledgeSteps {
        switch self {
        case .quiz:            KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2) // +0.5 / -0.5 / -0.5
        case .listeningChoice: KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2) // +0.5 / -0.5 / -0.5
        case .dictation:       KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2) // +0.5 / -0.5 / -0.5
        case .letters:         KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2) // +0.5 / -0.5 / -0.5
        case .typing:          KnowledgeSteps(correct: 4, nearMiss: -1, miss: -2) // +1 / -0.25 / -0.5
        }
    }

    /// Persisted in the review log and logged; only the quiz is `.quiz`. `.letters` logs as listening,
    /// while achievements use `ListeningAnswerMode.achievementMode` (D7).
    var mode: PracticeMode { self == .quiz ? .quiz : .listening }
}

enum KnowledgeProgressService {
    static let minimumTier = 0
    static let maximumTier = 3
    /// FSRS typo tolerance only (`SRSEngine.practiceGrade`/`wouldBeGrade`); the ring uses `nearMissSimilarity`.
    static let softMatchThreshold = 0.7
    /// A wrong typed answer above this, strictly, is a near miss.
    static let nearMissSimilarity = 0.5
    /// Quarters in one tier.
    static let quartersPerTier = 4
    /// One net word-game step, +-0.25 tier.
    static let gameStepQuarters = 1

    struct Assessment: Equatable {
        let isCorrect: Bool
        let similarity: Double?
        let tier: Int
        let tierChanged: Bool
    }

    static func tier(for word: Word) -> Int {
        if let tier = word.knowledgeTier { return clamped(tier) }
        if let rawValue = word.lastReviewGradeRawValue, let grade = ReviewGrade(rawValue: rawValue) {
            return tier(for: grade)
        }
        if word.repetitions == 0 || word.easeFactor < 2.5 { return 0 }
        return word.easeFactor > 2.5 ? 3 : 2
    }

    /// One word-game quarter step (-1 or +1; other values are clamped) through the shared mover.
    @discardableResult
    static func applyGameStep(_ quarters: Int, to word: Word) -> (tier: Int, tierChanged: Bool) {
        move(min(max(quarters, -1), 1) * gameStepQuarters, on: word)
    }

    /// Moves the ring by `quarters` (4 = one tier) on the shared accumulator. A base that no
    /// longer matches the tier is stale and restarts from 0. Whole tiers move the ring, the
    /// signed remainder carries; quarters past 0 or 3 are dropped. Never touches the schedule.
    @discardableResult
    private static func move(_ quarters: Int, on word: Word) -> (tier: Int, tierChanged: Bool) {
        let current = tier(for: word)
        if word.gameTierBase != current {
            word.gameTierQuarters = 0
            word.gameTierBase = current
        }
        let total = word.gameTierQuarters + quarters
        var newTier = current + total / quartersPerTier   // truncates toward zero
        var rest = total % quartersPerTier                // sign of `total`
        newTier = bounded(newTier)
        if newTier == maximumTier { rest = min(rest, 0) }
        if newTier == minimumTier { rest = max(rest, 0) }
        word.knowledgeTier = newTier
        word.gameTierQuarters = rest
        word.gameTierBase = newTier
        return (newTier, newTier != current)
    }

    /// Every practice answer moves the ring by the exercise's row in `PracticeExercise.steps`.
    @discardableResult
    static func apply(_ answer: KnowledgeAnswer, exercise: PracticeExercise, to word: Word) -> Assessment {
        let similarity: Double?
        let correct: Bool
        switch answer {
        case .choice(let isCorrect):
            similarity = nil
            correct = isCorrect
        case .typed(let expected, let submitted):
            let score = Self.similarity(expected: expected, submitted: submitted)
            similarity = score
            correct = score == 1
        }
        let steps = exercise.steps
        let quarters = correct ? steps.correct : ((similarity ?? 0) > nearMissSimilarity ? steps.nearMiss : steps.miss)
        let moved = move(quarters, on: word)
        return Assessment(isCorrect: correct, similarity: similarity, tier: moved.tier,
                          tierChanged: moved.tierChanged)
    }

    static func isCorrect(_ answer: KnowledgeAnswer) -> Bool {
        return switch answer {
        case .choice(let isCorrect): isCorrect
        case .typed(let expected, let submitted):
            similarity(expected: expected, submitted: submitted) == 1
        }
    }

    /// The one "learned" measure: the knowledge ring is at its top tier.
    static func isLearned(_ word: Word) -> Bool {
        tier(for: word) == maximumTier
    }

    /// Catalog "I already know this": straight to the top tier.
    static func markKnown(_ word: Word) {
        word.knowledgeTier = maximumTier
        word.gameTierQuarters = 0
        word.gameTierBase = nil
    }

    static func setTier(from grade: ReviewGrade, on word: Word, now: Date = .now, calendar: Calendar = .current) {
        let previousTier = tier(for: word)
        var target = ringTarget(for: grade, current: previousTier)
        // Re-opening flashcards must not farm the top tier: a same-day repeat climbs no higher than 2.
        if let last = word.fsrsLastReviewedAt, calendar.isDate(last, inSameDayAs: now) {
            target = min(target, max(previousTier, 2))
        }
        word.knowledgeTier = target
        if target != previousTier {
            word.gameTierQuarters = 0
            word.gameTierBase = nil
        }
    }

    /// Flashcards are not in the coefficient table: the grade sets the ring. "Good"/"Easy" climb one step (below 2 -> 2, 2 or 3 -> 3), so tier 3 needs two answers.
    private static func ringTarget(for grade: ReviewGrade, current: Int) -> Int {
        return switch grade {
        case .again: 0
        case .hard: 1
        case .good, .easy: current >= 2 ? 3 : 2
        }
    }

    private static func tier(for grade: ReviewGrade) -> Int {
        return switch grade {
        case .again: 0
        case .hard: 1
        case .good: 2
        case .easy: 3
        }
    }

    static func similarity(expected: String, submitted: String) -> Double {
        // "pić / wypić": any one variant counts; full string (spacing-insensitive) too.
        let variants = expected.split(separator: "/").map(String.init)
            .filter { !normalized($0).isEmpty }
        let whole = variants.map(normalized).joined(separator: "/")
        let submittedWhole = submitted.split(separator: "/").map { normalized(String($0)) }
            .filter { !$0.isEmpty }.joined(separator: "/")
        return ([editSimilarity(whole, submittedWhole)] + variants.map { editSimilarity($0, submitted) })
            .max() ?? 0
    }

    private static func editSimilarity(_ expected: String, _ submitted: String) -> Double {
        let expectedCharacters = normalized(expected).map(String.init)
        let submittedCharacters = normalized(submitted).map(String.init)
        let denominator = max(expectedCharacters.count, submittedCharacters.count)
        guard !expectedCharacters.isEmpty, denominator > 0 else { return 0 }

        var previous = Array(0...submittedCharacters.count)
        for (expectedIndex, expectedCharacter) in expectedCharacters.enumerated() {
            var current = Array(repeating: 0, count: submittedCharacters.count + 1)
            current[0] = expectedIndex + 1
            for (submittedIndex, submittedCharacter) in submittedCharacters.enumerated() {
                let substitutionCost = expectedCharacter == submittedCharacter ? 0 : 1
                current[submittedIndex + 1] = min(
                    min(previous[submittedIndex + 1] + 1, current[submittedIndex] + 1),
                    previous[submittedIndex] + substitutionCost
                )
            }
            previous = current
        }
        return 1 - Double(previous[submittedCharacters.count]) / Double(denominator)
    }

    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
            .lowercased()
    }

    private static func clamped(_ tier: Int) -> Int {
        min(max(tier, minimumTier), maximumTier)
    }

    private static func bounded(_ tier: Int) -> Int {
        min(max(tier, minimumTier), maximumTier)
    }
}
