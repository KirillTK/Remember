import Foundation
import SwiftData

/// The guided Today session: flashcards, then a quiz, word building, listening and spelling with the same words.
/// Pure rules; the view owns the state. IDs are compared with Array methods, never hashed
/// (see the PersistentIdentifier note in docs/architecture.md).
enum GuidedSession {
    /// Most words the reinforcement stages practise. Matches `DailyPlan.sessionSize`.
    static let reinforcementLimit = 10
    /// Words a quiz needs (one correct answer plus three distractors).
    static let quizPoolMinimum = 4

    enum Stage: Equatable { case cards, quiz, letters, typing, listening, done }

    struct CardResult: Equatable {
        let wordID: PersistentIdentifier
        let grade: ReviewGrade
        let wasNew: Bool
    }

    /// Distinct graded words, at most `limit`. `wasNew` is true when any result of the word was new.
    /// Order: new words first, then by the worst grade of the session (Again before Easy), then in
    /// first-graded order.
    static func reinforcementWords(_ results: [CardResult], limit: Int = reinforcementLimit) -> [PersistentIdentifier] {
        struct Entry {
            let id: PersistentIdentifier
            var isNew: Bool
            var worstRank: Int
            let order: Int
        }
        var entries: [Entry] = []
        for result in results {
            let rank = ReviewGrade.allCases.firstIndex(of: result.grade) ?? 0
            if let index = entries.firstIndex(where: { $0.id == result.wordID }) {
                entries[index].isNew = entries[index].isNew || result.wasNew
                entries[index].worstRank = min(entries[index].worstRank, rank)
            } else {
                entries.append(Entry(id: result.wordID, isNew: result.wasNew, worstRank: rank, order: entries.count))
            }
        }
        let sorted = entries.sorted {
            if $0.isNew != $1.isNew { return $0.isNew }
            if $0.worstRank != $1.worstRank { return $0.worstRank < $1.worstRank }
            return $0.order < $1.order
        }
        return sorted.prefix(max(0, limit)).map(\.id)
    }

    /// Distinct scope-word ids plus the graded ids. Catalog words created during the cards may be
    /// missing from the `@Query` snapshot, so the graded ids are added.
    static func quizPoolCount(scopeWordIDs: [PersistentIdentifier], gradedIDs: [PersistentIdentifier]) -> Int {
        var distinct: [PersistentIdentifier] = []
        for id in scopeWordIDs + gradedIDs where !distinct.contains(id) { distinct.append(id) }
        return distinct.count
    }

    static func isQuizAvailable(poolCount: Int) -> Bool { poolCount >= quizPoolMinimum }

    /// The estimate shown while the cards run: scope words plus the intros the plan will create.
    static func estimatedQuizAvailable(scopeWordCount: Int, plannedIntros: Int) -> Bool {
        isQuizAvailable(poolCount: max(0, scopeWordCount) + max(0, plannedIntros))
    }

    /// The cards stage may hand over: started, no card left, no undo banner, not handed over yet.
    static func canFinishCards(sessionStarted: Bool, hasCurrentCard: Bool,
                               isUndoBannerVisible: Bool, didFinish: Bool) -> Bool {
        sessionStarted && !hasCurrentCard && !isUndoBannerVisible && !didFinish
    }

    /// No words: straight to done. Otherwise quiz (if available), letters, listening, spelling, done.
    static func stagesAfterCards(wordCount: Int, quizAvailable: Bool) -> [Stage] {
        guard wordCount > 0 else { return [.done] }
        return (quizAvailable ? [.quiz] : []) + [.letters, .listening, .typing, .done]
    }

    /// The header steps; the step number is the index plus one.
    static func steps(quizAvailable: Bool) -> [Stage] {
        [.cards] + (quizAvailable ? [.quiz] : []) + [.letters, .listening, .typing]
    }
}

/// A guided run handed to `QuizView` / `ListeningPracticeView`: the words to practise, how to ask
/// (`format` is ignored by the quiz) and where to report the score once the last question is done.
struct PracticeRun {
    let wordIDs: [PersistentIdentifier]
    let format: ListeningFormat
    let finish: (_ correct: Int, _ total: Int) -> Void
}
