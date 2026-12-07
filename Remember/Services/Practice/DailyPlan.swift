import Foundation
import SwiftData

/// The daily study plan: the load sets the day's slots (N words in total, reviews and new words); sessions
/// are `sessionSize` words. Pure rules; stores supply the counts.
enum DailyPlan {
    static let minuteOptions = [5, 10, 20, 30]
    static let defaultMinutes = 10
    static let typicalMinutes = 10

    enum Tone: Equatable {
        case relaxed, typical, serious, intensive
    }

    static func isAllowed(_ minutes: Int) -> Bool { minuteOptions.contains(minutes) }

    /// New words per day for the chosen minutes (1:1 for now); nil = no plan or an unknown value.
    static func newWordGoal(minutes: Int?) -> Int? {
        guard let minutes, isAllowed(minutes) else { return nil }
        return minutes
    }

    /// Words in one guided Today session (a plan batch or a "Learn more" batch).
    static let sessionSize = 10

    struct BatchCounts: Equatable {
        let reviews: Int
        let own: Int
        let catalog: Int
        var total: Int { reviews + own + catalog }
    }

    /// Reviews first (at most `size`), then the free slots split 50/50 by `splitNewWords`
    /// (planned = goal = free slots, introducedCatalog 0): catalog floor(slots/2), own the odd slot,
    /// a short side gives its slots to the other. Negative inputs count as 0.
    static func batchCounts(size: Int = sessionSize, reviews: Int, own: Int, catalog: Int) -> BatchCounts {
        let size = max(0, size)
        let takenReviews = min(size, max(0, reviews))
        let slots = size - takenReviews
        let quota = splitNewWords(planned: slots, goal: slots, introducedCatalog: 0,
                                  catalogAvailable: catalog, ownAvailable: own)
        return BatchCounts(reviews: takenReviews, own: quota.own, catalog: quota.catalog)
    }

    /// What the next hero tap serves in the selected scope.
    /// `offPlan`: due reviews beyond the pinned slots (hero label "Continue").
    enum BatchKind: Equatable { case plan, offPlan, extra, none }

    enum HeroAction: Equatable { case start, `continue`, learnMore, freePractice }

    /// none -> freePractice; extra -> learnMore (whatever planDone); offPlan -> continue;
    /// planDone -> learnMore; completedToday == 0 -> start; else continue.
    static func heroAction(planDone: Bool, completedToday: Int, batch: BatchKind) -> HeroAction {
        switch batch {
        case .none: return .freePractice
        case .extra: return .learnMore
        case .offPlan: return .continue
        case .plan:
            if planDone { return .learnMore }
            return completedToday == 0 ? .start : .continue
        }
    }

    /// The done screen's "Today" card (pure; Ints only).
    struct DayCard: Equatable {
        enum Result: Equatable { case goalReached, gained(Int), beyondPlan(Int), none }
        /// Bar start: before's own fraction, clamped to 0...end (never visibly drops).
        let start: Double
        /// Bar end: after.completed / after.total, clamped to 0...1 (0 when total is 0).
        let end: Double
        let result: Result
    }

    /// done = total > 0 && completed == total. goalReached when after is done and before was not;
    /// else gained(after.completed - before.completed) when > 0; else, with the plan done,
    /// beyondPlan(gradedCorrectly - gain) when > 0 (words graded past the full plan); else none.
    /// `gradedCorrectly` counts distinct words graded Hard/Good/Easy in the session.
    static func dayCard(beforeCompleted: Int, beforeTotal: Int, afterCompleted: Int, afterTotal: Int,
                        gradedCorrectly: Int) -> DayCard {
        func fraction(_ completed: Int, _ total: Int) -> Double {
            total > 0 ? min(1, max(0, Double(completed) / Double(total))) : 0
        }
        func isDone(_ completed: Int, _ total: Int) -> Bool { total > 0 && completed == total }
        let end = fraction(afterCompleted, afterTotal)
        let start = min(end, fraction(beforeCompleted, beforeTotal))
        let result: DayCard.Result
        if isDone(afterCompleted, afterTotal), !isDone(beforeCompleted, beforeTotal) {
            result = .goalReached
        } else if afterCompleted - beforeCompleted > 0 {
            result = .gained(afterCompleted - beforeCompleted)
        } else if isDone(afterCompleted, afterTotal),
                  gradedCorrectly - max(0, afterCompleted - beforeCompleted) > 0 {
            result = .beyondPlan(gradedCorrectly - max(0, afterCompleted - beforeCompleted))
        } else {
            result = .none
        }
        return DayCard(start: start, end: end, result: result)
    }

    /// A capped batch of reviews: pending words first (input order), then the most overdue
    /// (not ring-learned before ring-learned, then `dueDate` ascending, oldest created first on ties).
    static func reviewBatch(_ reviews: [Word], pendingIDs: [PersistentIdentifier], limit: Int) -> [Word] {
        // Array.contains on purpose: persistent IDs are not hashed here (see docs/architecture.md).
        let pending = reviews.filter { pendingIDs.contains($0.persistentModelID) }
        let others = reviews.filter { !pendingIDs.contains($0.persistentModelID) }.sorted {
            let leftLearned = KnowledgeProgressService.isLearned($0)
            if leftLearned != KnowledgeProgressService.isLearned($1) { return !leftLearned }
            if $0.dueDate != $1.dueDate { return $0.dueDate < $1.dueDate }
            return isOlder($0, than: $1)
        }
        return Array((pending + others).prefix(max(0, limit)))
    }

    /// Today's game misses lead the next batch (miss order, at most `limit`), then the batch words that are
    /// not among them; intros fill the remaining room. `.none` becomes `.offPlan` when misses exist (there
    /// is something to continue); other kinds are kept. Empty `missed` returns the input unchanged.
    static func leadingGameMisses(missed: [Word], words: [Word], intros: [CatalogEntry], kind: BatchKind,
                                  limit: Int = sessionSize) -> (kind: BatchKind, words: [Word], intros: [CatalogEntry]) {
        guard !missed.isEmpty else { return (kind, words, intros) }
        let limit = max(0, limit)
        let lead = Array(missed.prefix(limit))
        // Array.contains on purpose: persistent IDs are not hashed here (see docs/architecture.md).
        let leadIDs = lead.map(\.persistentModelID)
        let rest = words.filter { !leadIDs.contains($0.persistentModelID) }
        let merged = Array((lead + rest).prefix(limit))
        let room = max(0, limit - merged.count)
        return (kind == .none ? .offPlan : kind, merged, Array(intros.prefix(room)))
    }

    /// Slot progress plus today's green game credits: completed is capped at `total`, the excess is
    /// beyond the plan.
    static func creditedProgress(slotCompleted: Int, total: Int, gameCredits: Int) -> (completed: Int, beyondPlan: Int) {
        let sum = max(0, slotCompleted) + max(0, gameCredits)
        return (min(max(0, total), sum), max(0, sum - max(0, total)))
    }

    static func isNew(_ word: Word) -> Bool {
        // FSRS rule, independent of the ring: keeps the plan slots unchanged.
        word.intervalDays < StudyProgress.learnedThresholdDays && word.repetitions == 0
            && word.lastReviewGradeRawValue == nil
    }

    /// New words in today's plan: the goal minus what was introduced today. nil goal = no plan.
    static func plannedNewWords(goal: Int?, introducedToday: Int) -> Int? {
        guard let goal else { return nil }
        return max(0, goal - introducedToday)
    }

    /// The day's pinned slots: N words in total. Half each (reviews floor(N/2), new words the rest, so the odd
    /// slot is new), then the spare of a short side goes to reviews first, then to new words.
    /// M = reviews + new <= N. nil goal = no plan.
    static func slots(goal: Int?, reviewsAtPin: Int, newAvailable: Int) -> (reviews: Int, new: Int)? {
        guard let goal else { return nil }
        let due = max(0, reviewsAtPin)
        let available = max(0, newAvailable)
        var reviews = min(due, goal / 2)
        var new = min(available, goal - goal / 2)
        var spare = goal - reviews - new
        let moreReviews = min(spare, due - reviews)
        reviews += moreReviews
        spare -= moreReviews
        new += min(spare, available - new)
        return (reviews, new)
    }

    /// newSlots only grows, up to `goal - reviewSlots`, and only while the plan is not complete
    /// (done = total > 0 && completed == total), so a bar that is full never drops when words appear.
    static func grownNewSlots(current: Int, goal: Int, reviewSlots: Int, newAvailable: Int,
                              completed: Int, total: Int) -> Int {
        let isComplete = total > 0 && completed >= total
        guard !isComplete else { return current }
        return max(current, min(max(0, goal - reviewSlots), max(0, newAvailable)))
    }

    /// N shown = capped reviews done + capped new done; M = both slot counts.
    static func slotProgress(reviewSlots: Int, newSlots: Int, reviewsDone: Int, newDone: Int)
        -> (completed: Int, total: Int) {
        (min(reviewSlots, max(0, reviewsDone)) + min(newSlots, max(0, newDone)), reviewSlots + newSlots)
    }

    /// How many of today's planned new words come from each side.
    struct NewWordQuota: Equatable {
        let own: Int
        let catalog: Int

        var total: Int { own + catalog }
        static let zero = NewWordQuota(own: 0, catalog: 0)
    }

    /// Shares the planned new-word slots 50/50 between catalog entries and the user's own
    /// never-reviewed words. The catalog's half is `floor(goal / 2)` (own words get the odd slot).
    /// Per-day accounting: the catalog target is that half minus the catalog words already
    /// introduced today (capped by `planned`), so the day keeps its 50/50 composition while it
    /// is worked through. A side that is short gives its slots to the other one.
    /// `planned <= 0` (goal reached) gives `.zero`.
    static func splitNewWords(planned: Int, goal: Int, introducedCatalog: Int,
                              catalogAvailable: Int, ownAvailable: Int) -> NewWordQuota {
        let planned = max(0, planned)
        guard planned > 0 else { return .zero }
        let catalogAvailable = max(0, catalogAvailable)
        let ownAvailable = max(0, ownAvailable)
        let catalogTarget = min(planned, max(0, max(0, goal) / 2 - max(0, introducedCatalog)))
        let ownTarget = planned - catalogTarget
        let catalogBase = min(catalogTarget, catalogAvailable)
        let ownBase = min(ownTarget, ownAvailable)
        let catalog = catalogBase + min(catalogAvailable - catalogBase, ownTarget - ownBase)
        let own = ownBase + min(ownAvailable - ownBase, catalogTarget - catalogBase)
        return NewWordQuota(own: own, catalog: catalog)
    }

    static func tone(minutes: Int) -> Tone {
        switch minutes {
        case ..<10: .relaxed
        case 10: .typical
        case ..<30: .serious
        default: .intensive
        }
    }

    /// Oldest first by `(createdAt, uuid)`.
    static func oldestFirst(_ words: [Word]) -> [Word] {
        words.sorted(by: isOlder)
    }

    private static func isOlder(_ lhs: Word, than rhs: Word) -> Bool {
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return (lhs.uuid?.uuidString ?? "") < (rhs.uuid?.uuidString ?? "")
    }
}
