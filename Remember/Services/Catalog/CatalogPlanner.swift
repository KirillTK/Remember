import Foundation

/// Picks the catalog entries a user meets next. Pure: callers pass the already scoped inputs.
enum CatalogPlanner {
    /// What the workspace already holds. Built from every word row of the workspace.
    struct Presence: Equatable {
        /// `catalogEntryID` of every row, active or soft-deleted (a deleted catalog word never returns).
        var blockedIDs: Set<String> = []
        /// `catalogEntryID` of active rows only.
        var activeIDs: Set<String> = []
        /// Comparison keys of the terms of active rows (manual words included).
        var activeTermKeys: Set<String> = []
    }

    /// `workspaceWords` are all rows of one workspace in any state.
    static func presence(workspaceWords: [Word], termCode: String) -> Presence {
        var result = Presence()
        for word in workspaceWords {
            if let id = word.catalogEntryID {
                result.blockedIDs.insert(id)
                if word.isActive { result.activeIDs.insert(id) }
            }
            if word.isActive { result.activeTermKeys.formUnion(termKeys(word.term, termCode: termCode)) }
        }
        return result
    }

    /// Normalized term, plus the form without a leading German or Spanish definite article.
    static func termKeys(_ term: String, termCode: String) -> Set<String> {
        let normalized = Word.normalizedText(term)
        var keys: Set<String> = [normalized]
        let articles: [String]
        switch termCode {
        case "de": articles = ["der ", "die ", "das "]
        case "es": articles = ["el ", "la ", "los ", "las "]
        default: articles = []
        }
        for article in articles where normalized.hasPrefix(article) {
            let stripped = normalized.dropFirst(article.count).trimmingCharacters(in: .whitespaces)
            if !stripped.isEmpty { keys.insert(stripped) }
        }
        return keys
    }

    private static func matchesActiveTerm(_ entry: CatalogEntry, _ presence: Presence, termCode: String) -> Bool {
        !termKeys(entry.term, termCode: termCode).isDisjoint(with: presence.activeTermKeys)
    }

    static func isAvailable(_ entry: CatalogEntry, presence: Presence, termCode: String) -> Bool {
        !presence.blockedIDs.contains(entry.id) && !matchesActiveTerm(entry, presence, termCode: termCode)
    }

    /// By level, then the selected topics before the rest (an empty selection ranks all equally),
    /// then rank, then id.
    static func ordered(_ catalog: PairCatalog, topics: Set<WordCategory>) -> [CatalogEntry] {
        catalog.entries.sorted { lhs, rhs in
            if lhs.level != rhs.level { return lhs.level < rhs.level }
            if !topics.isEmpty {
                let left = topics.contains(lhs.topic), right = topics.contains(rhs.topic)
                if left != right { return left }
            }
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.id < rhs.id
        }
    }

    /// The next `limit` available entries in planner order, skipping the ids in `excluding`.
    /// With `set`, only entries of that set are considered (rank order within it).
    static func next(_ catalog: PairCatalog, presence: Presence, topics: Set<WordCategory>,
                     excluding: Set<String> = [], set: CatalogSetKey? = nil, limit: Int) -> [CatalogEntry] {
        guard limit > 0 else { return [] }
        let available = ordered(catalog, topics: topics).filter {
            (set == nil || $0.set == set) && !excluding.contains($0.id)
                && isAvailable($0, presence: presence, termCode: catalog.termCode)
        }
        return Array(available.prefix(limit))
    }

    /// Entries of the topic the user already has as an active word (by id or term).
    static func metCount(_ catalog: PairCatalog, topic: WordCategory, presence: Presence) -> Int {
        catalog.entries.filter { entry in
            entry.topic == topic
                && (presence.activeIDs.contains(entry.id)
                    || matchesActiveTerm(entry, presence, termCode: catalog.termCode))
        }.count
    }

    /// Known topic ids, excluding `.other` (never selectable).
    static func topics(from ids: [String]) -> Set<WordCategory> {
        Set(ids.compactMap(WordCategory.init(stableID:)).filter { $0 != .other })
    }

    /// Topic ids in `WordCategory.allCases` order, the stored form.
    static func normalizedIDs(_ topics: Set<WordCategory>) -> [String] {
        WordCategory.allCases.filter { topics.contains($0) && $0 != .other }.map(\.stableID)
    }
}
