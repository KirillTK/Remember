import Foundation

enum KnowledgeAnswer {
    case choice(isCorrect: Bool)
    case typed(expected: String, submitted: String)
}

enum KnowledgeProgressService {
    static let minimumTier = 0
    static let maximumTier = 3
    static let softMatchThreshold = 0.7
    static let softMissesBeforeDrop = 2
    /// Word games move the tier in quarters: this many same-direction steps make one tier.
    static let gameStepsPerTier = 4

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

    /// One word-game quarter step (-1 or +1; other values are clamped). The quarters accumulate in
    /// `gameTierQuarters` on top of `gameTierBase`; a base that no longer matches the tier is stale
    /// and restarts from 0. A step past a bound is dropped. Four quarters in one direction change the
    /// tier by one and reset the accumulator. Never touches the schedule.
    @discardableResult
    static func applyGameStep(_ quarters: Int, to word: Word) -> (tier: Int, tierChanged: Bool) {
        let step = min(max(quarters, -1), 1)
        let current = tier(for: word)
        if word.gameTierBase != current {
            word.gameTierQuarters = 0
            word.gameTierBase = current
        }
        guard step != 0, !(step > 0 && current == maximumTier), !(step < 0 && current == minimumTier) else {
            return (current, false)
        }
        word.gameTierQuarters += step
        if abs(word.gameTierQuarters) >= gameStepsPerTier {
            let newTier = bounded(current + step)
            word.knowledgeTier = newTier
            word.gameTierQuarters = 0
            word.gameTierBase = newTier
            word.consecutiveSoftMisses = 0
            return (newTier, newTier != current)
        }
        if word.knowledgeTier == nil { word.knowledgeTier = current }
        return (current, false)
    }

    @discardableResult
    static func apply(_ answer: KnowledgeAnswer, to word: Word) -> Assessment {
        let previousTier = tier(for: word)
        word.knowledgeTier = previousTier
        defer {
            if tier(for: word) != previousTier {
                word.gameTierQuarters = 0
                word.gameTierBase = nil
            }
        }

        switch answer {
        case .choice(let isCorrect):
            word.consecutiveSoftMisses = 0
            let newTier = bounded(previousTier + (isCorrect ? 1 : -1))
            word.knowledgeTier = newTier
            return Assessment(isCorrect: isCorrect, similarity: nil, tier: newTier,
                             tierChanged: newTier != previousTier)

        case .typed(let expected, let submitted):
            let score = similarity(expected: expected, submitted: submitted)
            if score == 1 {
                word.consecutiveSoftMisses = 0
                let newTier = bounded(previousTier + 1)
                word.knowledgeTier = newTier
                return Assessment(isCorrect: true, similarity: score, tier: newTier,
                                 tierChanged: newTier != previousTier)
            }

            var newTier = previousTier
            if score >= softMatchThreshold {
                word.consecutiveSoftMisses += 1
                if word.consecutiveSoftMisses >= softMissesBeforeDrop {
                    newTier = bounded(previousTier - 1)
                    word.consecutiveSoftMisses = 0
                }
            } else {
                newTier = bounded(previousTier - 1)
                word.consecutiveSoftMisses = 0
            }
            word.knowledgeTier = newTier
            return Assessment(isCorrect: false, similarity: score, tier: newTier,
                             tierChanged: newTier != previousTier)
        }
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
        word.consecutiveSoftMisses = 0
        word.gameTierQuarters = 0
        word.gameTierBase = nil
    }

    static func setTier(from grade: ReviewGrade, on word: Word) {
        let previousTier = tier(for: word)
        let target = ringTarget(for: grade, current: previousTier)
        word.knowledgeTier = target
        word.consecutiveSoftMisses = 0
        if target != previousTier {
            word.gameTierQuarters = 0
            word.gameTierBase = nil
        }
    }

    /// Flashcards: "Good"/"Easy" climb one step (below 2 -> 2, 2 or 3 -> 3), so tier 3 needs two answers.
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
