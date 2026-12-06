import Foundation

/// How far the user is with one catalog entry of a set. Follows `StudyProgress.stage`.
enum CatalogSetStatus: Equatable {
    /// Not met yet (no active word).
    case new
    /// Met and not yet learned (also a word met through "Learn" but not graded yet).
    case learning
    /// Learned (knowledge ring at tier 3, including "I already know this").
    case known
}

/// One entry of a set with the workspace word it maps to, if any.
struct CatalogSetItem: Identifiable, Equatable {
    let entry: CatalogEntry
    let word: Word?
    let status: CatalogSetStatus
    /// What the row shows: the met word's stored term and translation, else the catalog's. Copied
    /// when the item is built, so a view never reads the `Word` model while rendering.
    let term: String
    let translation: String

    var id: String { entry.id }
}

/// Counts of one set for rows, tiles and the Set screen header.
struct CatalogSetSummary: Identifiable, Hashable {
    let set: CatalogSetKey
    let total: Int
    let met: Int
    let known: Int
    let learning: Int

    var id: String { self.set.rawValue }
    /// Entries not met yet.
    var new: Int { max(0, total - known - learning) }
}

/// What the Set screen's primary action offers.
enum CatalogSetAction: Equatable {
    /// Intro cards of the set's available entries (then its due words).
    case learn
    /// Only due words of the set (their count).
    case review(Int)
    /// Nothing to introduce or review.
    case done
}

/// Pure rules for the virtual "Sets" of a pair's catalog. Sets are never stored: they come from
/// the catalog, and word status comes from the workspace's words (no folder membership involved).
enum CatalogSetProgress {
    /// Every (level, topic) with entries, `.other` last within its level.
    static func sets(_ catalog: PairCatalog) -> [CatalogSetKey] {
        Array(Set(catalog.entries.map(\.set))).sorted(by: CatalogSetKey.isOrderedBefore)
    }

    /// Entries of `set` in rank order, each with the workspace word it maps to (S-4): the word that
    /// carries the entry id, else the oldest active word whose term matches. `workspaceWords` are the
    /// rows of one workspace in any state; soft-deleted rows do not count.
    static func items(_ catalog: PairCatalog, set: CatalogSetKey, workspaceWords: [Word]) -> [CatalogSetItem] {
        let lookup = WordLookup(workspaceWords, termCode: catalog.termCode)
        return items(catalog, set: set, lookup: lookup)
    }

    static func summary(_ set: CatalogSetKey, items: [CatalogSetItem]) -> CatalogSetSummary {
        CatalogSetSummary(set: set, total: items.count,
                          met: items.filter { $0.word != nil }.count,
                          known: items.filter { $0.status == .known }.count,
                          learning: items.filter { $0.status == .learning }.count)
    }

    /// Summaries of every set, in `sets` order. The word lookups are built once.
    static func summaries(_ catalog: PairCatalog, workspaceWords: [Word]) -> [CatalogSetSummary] {
        let lookup = WordLookup(workspaceWords, termCode: catalog.termCode)
        return sets(catalog).map {
            summary($0, items: items(catalog, set: $0, lookup: lookup))
        }
    }

    /// Selected topics first, then started sets (met > 0), then the rest; each group keeps the input
    /// order, and `.other` is always last.
    static func carouselOrder(_ summaries: [CatalogSetSummary], selected: Set<WordCategory>) -> [CatalogSetSummary] {
        func group(_ summary: CatalogSetSummary) -> Int {
            if selected.contains(summary.set.topic) { return 0 }
            return summary.met > 0 ? 1 : 2
        }
        let regular = summaries.filter { $0.set.topic != .other }
        let other = summaries.filter { $0.set.topic == .other }
        let ordered = [0, 1, 2].flatMap { rank in regular.filter { group($0) == rank } }
        return ordered + other
    }

    static func action(availableEntries: Int, dueWords: Int) -> CatalogSetAction {
        if availableEntries > 0 { return .learn }
        return dueWords > 0 ? .review(dueWords) : .done
    }

    // MARK: Matching

    /// Active words by entry id and by term key, built in one pass over the words.
    private struct WordLookup {
        var byEntryID: [String: Word] = [:]
        var byTermKey: [String: Word] = [:]

        init(_ words: [Word], termCode: String) {
            for word in DailyPlan.oldestFirst(words.filter(\.isActive)) {
                if let id = word.catalogEntryID, byEntryID[id] == nil { byEntryID[id] = word }
                for key in CatalogPlanner.termKeys(word.term, termCode: termCode) where byTermKey[key] == nil {
                    byTermKey[key] = word
                }
            }
        }

        func word(for entry: CatalogEntry, termCode: String) -> Word? {
            if let word = byEntryID[entry.id] { return word }
            let matches = CatalogPlanner.termKeys(entry.term, termCode: termCode).compactMap { byTermKey[$0] }
            return DailyPlan.oldestFirst(matches).first
        }
    }

    private static func items(_ catalog: PairCatalog, set: CatalogSetKey, lookup: WordLookup) -> [CatalogSetItem] {
        CatalogPlanner.ordered(catalog, topics: []).filter { $0.set == set }.map { entry in
            let word = lookup.word(for: entry, termCode: catalog.termCode)
            return CatalogSetItem(entry: entry, word: word, status: word.map(status) ?? .new,
                                  term: word?.term ?? entry.term, translation: word?.translation ?? entry.gloss)
        }
    }

    private static func status(of word: Word) -> CatalogSetStatus {
        KnowledgeProgressService.isLearned(word) ? .known : .learning
    }
}
