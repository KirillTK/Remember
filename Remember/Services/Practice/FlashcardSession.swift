import Foundation

/// What a flashcard session draws from.
enum FlashcardSession: Equatable {
    /// Today's due words (or ten random words when nothing is due).
    case review
    /// The guided Today batch: at most `DailyPlan.sessionSize` words of today's plan, or, once the
    /// scope's plan part is empty, of further new words.
    case today
    /// Only the scope's hard words (forgotten many times, not yet learned).
    case hardWords
    /// One catalog set: its intro cards, then its due words.
    case set(CatalogSetKey)

    /// The mode of the `practice.session_finished` event for a standalone session.
    var practiceMode: PracticeSessionMode {
        switch self {
        case .review, .today: .flashcards
        case .hardWords: .hardWords
        case .set: .catalogSet
        }
    }

    /// The set a replacement intro ("I already know this") comes from; nil = the whole catalog.
    var replacementSet: CatalogSetKey? {
        if case .set(let key) = self { return key }
        return nil
    }
}
