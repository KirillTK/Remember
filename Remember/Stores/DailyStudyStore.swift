import Foundation
import Observation
import SwiftData

/// Which practice screen the `practice.session_*` events describe.
enum PracticeSessionMode: String {
    case today, flashcards, quiz, listening, spelling
    case buildWord = "build_word"
    case hardWords = "hard_words"
    case catalogSet = "catalog_set"
}

/// Local daily activity, separate from vocabulary and the spaced-repetition schedule.
@MainActor
@Observable
final class DailyStudyStore {
    @ObservationIgnored private var session: (mode: PracticeSessionMode, set: CatalogSetKey?, answered: Int, correct: Int)?

    struct Summary: Equatable {
        let completed: Int
        let remaining: Int

        var total: Int { completed + remaining }
        var fraction: Double { total == 0 ? 0 : Double(completed) / Double(total) }
        /// The plan was worked through today: something was completed and nothing is left.
        var isDone: Bool { remaining == 0 && completed > 0 }
    }

    /// Today's plan set split into reviews and new words. It adds up to `Summary.total`.
    struct PlanSplit: Equatable {
        let reviews: Int
        let newWords: Int

        var total: Int { reviews + newWords }
    }

    struct AnswerTotals: Equatable {
        let correct: Int
        let incorrect: Int

        var total: Int { correct + incorrect }
    }

    /// Today's introduced and re-answered words, as the study history records them.
    struct DayCounts: Equatable {
        let newWords: Int
        let reviewedWords: Int
    }

    private let repository: any DailyActivityRepository
    private let calendar: Calendar
    private let logger: any AppLogging
    private var activity: DailyActivity
    private let changeSignal: LocalChangeSignal?

    convenience init(defaults: UserDefaults = .standard, calendar: Calendar = .autoupdatingCurrent,
                     now: Date = .now) {
        self.init(repository: UserDefaultsDailyActivityRepository(defaults: defaults),
                  calendar: calendar, now: now)
    }

    init(repository: any DailyActivityRepository, calendar: Calendar = .autoupdatingCurrent, now: Date = .now,
         logger: (any AppLogging)? = nil, changeSignal: LocalChangeSignal? = nil) {
        let logger = logger ?? NoopAppLogger()
        self.changeSignal = changeSignal
        self.logger = logger
        self.repository = LoggingDailyActivityRepository(repository, logger: logger)
        self.calendar = calendar
        if let stored = repository.load(), calendar.isDate(stored.day, inSameDayAs: now) {
            activity = stored
        } else {
            activity = DailyActivity(day: now)
        }
    }

    /// Introduced words and distinct other answered words of `now`'s day (zeros if the stored activity is of
    /// another day).
    func todayCounts(now: Date = .now) -> DayCounts {
        guard calendar.isDate(activity.day, inSameDayAs: now) else { return DayCounts(newWords: 0, reviewedWords: 0) }
        let introduced = activity.introducedIDs ?? []
        var reviewed: [PersistentIdentifier] = []
        for answer in activity.answers ?? [] where !introduced.contains(answer.wordID) && !reviewed.contains(answer.wordID) {
            reviewed.append(answer.wordID)
        }
        return DayCounts(newWords: introduced.count, reviewedWords: reviewed.count)
    }

    func refresh(now: Date = .now) {
        guard !calendar.isDate(activity.day, inSameDayAs: now) else { return }
        // Never move backwards: a stale `now` (a view clock from before midnight) must not wipe a newer day.
        guard calendar.startOfDay(for: now) > calendar.startOfDay(for: activity.day) else { return }
        activity = DailyActivity(day: now)
        repository.clear()
    }

    /// Today's practice. A word answered correctly today (a flashcard Hard/Good/Easy or a correct
    /// quiz/listening answer) stays completed for the rest of the local day, even if FSRS makes it
    /// due again sooner, so the bar never goes backwards. An "Again" (forgot) or wrong answer keeps the
    /// word pending (remaining). A correct quiz answer on a due word also schedules like Good; on a
    /// not-due word the schedule is left alone.
    ///
    /// `catalogNewWords` are catalog entries still to be introduced: each is one more remaining new word.
    func progress(for words: [Word], plannedNewWords: Int? = nil, quota: DailyPlan.NewWordQuota? = nil,
                  catalogNewWords: Int = 0, now: Date = .now) -> Summary {
        let words = words.filter(\.isActive)
        let remaining = reviewWords(for: words, plannedNewWords: plannedNewWords, quota: quota, now: now).count
            + max(0, catalogNewWords)
        return Summary(completed: completedWords(in: words, now: now).count, remaining: remaining)
    }

    /// The same set as `progress(...)` (completed today plus remaining) split into reviews and new words.
    /// "New" means introduced today (`DailyActivity.introducedIDs`) or still never reviewed
    /// (`DailyPlan.isNew`), so a new word that got "Again" stays new for the rest of the day.
    /// Every other word counts as a review, and `reviews + newWords == progress(...).total`.
    /// `catalogNewWords` count as new words of the plan.
    func planSplit(for words: [Word], plannedNewWords: Int? = nil, quota: DailyPlan.NewWordQuota? = nil,
                   catalogNewWords: Int = 0, now: Date = .now) -> PlanSplit {
        let words = words.filter(\.isActive)
        let isToday = calendar.isDate(activity.day, inSameDayAs: now)
        // Array.contains on purpose: persistent IDs are not hashed here (see docs/architecture.md).
        let introducedIDs = isToday ? (activity.introducedIDs ?? []) : []
        let remaining = reviewWords(for: words, plannedNewWords: plannedNewWords, quota: quota, now: now)
        let planSet = completedWords(in: words, now: now) + remaining
        let newCount = planSet.filter { introducedIDs.contains($0.persistentModelID) || DailyPlan.isNew($0) }.count
        return PlanSplit(reviews: planSet.count - newCount, newWords: newCount + max(0, catalogNewWords))
    }

    /// Words answered correctly today and not pending again. Shared by `progress` and `planSplit`.
    private func completedWords(in words: [Word], now: Date) -> [Word] {
        let isToday = calendar.isDate(activity.day, inSameDayAs: now)
        let completedIDs = isToday ? activity.completedIDs : []
        let pendingIDs = isToday ? activity.pendingIDs : []
        return words.filter {
            completedIDs.contains($0.persistentModelID) && !pendingIDs.contains($0.persistentModelID)
        }
    }

    /// Pending words (kept visible during their ten-minute FSRS (re)learning step) plus due words
    /// not already answered correctly today. With a plan (`plannedNewWords` non-nil) the never-reviewed
    /// words are limited to the planned count, oldest first; every other word is kept as is. With a
    /// `quota` the never-reviewed words are limited per side instead: the oldest own words up to
    /// `quota.own`, then the oldest catalog words (with a `catalogEntryID`) up to `quota.catalog`.
    /// The result is uncapped: reviews, then own, then catalog words (see `planParts`).
    func reviewWords(for words: [Word], plannedNewWords: Int? = nil, quota: DailyPlan.NewWordQuota? = nil,
                     now: Date = .now) -> [Word] {
        let parts = planParts(for: words, plannedNewWords: plannedNewWords, quota: quota, now: now)
        return parts.reviews + parts.own + parts.catalog
    }

    /// The pieces of `reviewWords`: `reviews` (pending + due, not done, minus planned-new), `own` and
    /// `catalog` (the oldest planned-new words per side). Without a plan every current word is a review.
    private func planParts(for words: [Word], plannedNewWords: Int?, quota: DailyPlan.NewWordQuota?,
                           now: Date) -> (reviews: [Word], own: [Word], catalog: [Word]) {
        let words = words.filter(\.isActive)
        let isToday = calendar.isDate(activity.day, inSameDayAs: now)
        let pendingIDs = isToday ? activity.pendingIDs : []
        let doneIDs = isToday ? Set(activity.completedIDs).union(activity.quizCompletedIDs ?? []) : []
        let current = words.filter {
            pendingIDs.contains($0.persistentModelID)
                || ($0.dueDate <= now && !doneIDs.contains($0.persistentModelID))
        }
        guard let plannedNewWords else { return (current, [], []) }
        let isPlannedNew: (Word) -> Bool = { DailyPlan.isNew($0) && !pendingIDs.contains($0.persistentModelID) }
        let rest = current.filter { !isPlannedNew($0) }
        let planned = current.filter(isPlannedNew)
        guard let quota else {
            return (rest, Array(DailyPlan.oldestFirst(planned).prefix(max(0, plannedNewWords))), [])
        }
        let own = DailyPlan.oldestFirst(planned.filter { $0.catalogEntryID == nil }).prefix(max(0, quota.own))
        let catalogWords = DailyPlan.oldestFirst(planned.filter { $0.catalogEntryID != nil })
            .prefix(max(0, quota.catalog))
        return (rest, Array(own), Array(catalogWords))
    }

    /// Never-reviewed words that take a planned new-word slot today: due, not answered today and not
    /// pending (the set `reviewWords` limits), split into own words and catalog words.
    private func plannedNewCandidates(in words: [Word], now: Date) -> (own: [Word], catalog: [Word]) {
        let isToday = calendar.isDate(activity.day, inSameDayAs: now)
        let pendingIDs = isToday ? activity.pendingIDs : []
        let doneIDs = isToday ? Set(activity.completedIDs).union(activity.quizCompletedIDs ?? []) : []
        let candidates = words.filter(\.isActive).filter {
            DailyPlan.isNew($0) && !pendingIDs.contains($0.persistentModelID)
                && $0.dueDate <= now && !doneIDs.contains($0.persistentModelID)
        }
        return (candidates.filter { $0.catalogEntryID == nil }, candidates.filter { $0.catalogEntryID != nil })
    }

    /// Today's 50/50 share of the planned new words between own never-reviewed words and catalog
    /// words and entries. nil without a plan or a goal. `availableCatalogEntries` are entries that
    /// could still be introduced (not yet words). The catalog target counts the catalog words
    /// introduced today (per-day accounting, see `DailyPlan.splitNewWords`).
    /// With pinned slots the day's share is computed from `newSlots` (the day's new words), not from the goal.
    func newWordQuota(goalMinutes: Int?, words workspaceWords: [Word], plannedNewWords: Int?,
                      availableCatalogEntries: Int, newSlots: Int? = nil,
                      now: Date = .now) -> DailyPlan.NewWordQuota? {
        guard let plannedNewWords, let planGoal = DailyPlan.newWordGoal(minutes: goalMinutes) else { return nil }
        let goal = newSlots ?? planGoal
        let words = workspaceWords.filter(\.isActive)
        let isToday = calendar.isDate(activity.day, inSameDayAs: now)
        let introducedIDs = isToday ? (activity.introducedIDs ?? []) : []
        let introducedCatalog = words.filter {
            $0.catalogEntryID != nil && introducedIDs.contains($0.persistentModelID)
        }.count
        let candidates = plannedNewCandidates(in: words, now: now)
        return DailyPlan.splitNewWords(planned: plannedNewWords, goal: goal, introducedCatalog: introducedCatalog,
                                       catalogAvailable: candidates.catalog.count + max(0, availableCatalogEntries),
                                       ownAvailable: candidates.own.count)
    }

    /// Words introduced today among the workspace's words.
    private func introducedToday(in words: [Word], now: Date) -> Int {
        let isToday = calendar.isDate(activity.day, inSameDayAs: now)
        let introducedIDs = isToday ? (activity.introducedIDs ?? []) : []
        return words.filter(\.isActive).filter { introducedIDs.contains($0.persistentModelID) }.count
    }

    /// The goal minus the words introduced today, nil without a plan. Reads the whole workspace (not a
    /// folder). The scope helpers use it; the Today plan uses the pinned slots (`todayPlan(slots:)`).
    func plannedNewWordCount(goalMinutes: Int?, words workspaceWords: [Word], now: Date = .now) -> Int? {
        DailyPlan.plannedNewWords(goal: DailyPlan.newWordGoal(minutes: goalMinutes),
                                  introducedToday: introducedToday(in: workspaceWords, now: now))
    }

    /// How many catalog entries fill today's plan: the catalog quota minus the never-reviewed catalog
    /// words that already take one of its slots. 0 without a quota (no plan, folder scope).
    func catalogSlots(for words: [Word], quota: DailyPlan.NewWordQuota?, now: Date = .now) -> Int {
        guard let quota else { return 0 }
        let taken = plannedNewCandidates(in: words, now: now).catalog.count
        return max(0, quota.catalog - min(quota.catalog, taken))
    }

    // MARK: Today's plan and sessions

    /// Today's plan for the whole workspace: planned new words, the 50/50 quota and the catalog intros.
    struct TodayPlan: Equatable {
        let planned: Int?
        let quota: DailyPlan.NewWordQuota?
        let intros: [CatalogEntry]
        let catalogHasMoreBeyondPlan: Bool

        var catalogCount: Int { intros.count }
    }

    /// One computation for the hero and the session, so the count and the queue cannot disagree.
    /// `catalogEntries` returns the next available entries for a limit (the closure is asked for
    /// `planned + 1`, one more than the plan can use, to learn whether more exist). Without
    /// `includesCatalog` (a folder is selected, or no catalog) there is no quota and no intro.
    /// With pinned `slots` the planned new words are the open new slots (`newSlots` minus the words
    /// introduced today); without them the goal minus the introduced words.
    func todayPlan(goalMinutes: Int?, workspaceWords: [Word], includesCatalog: Bool,
                   catalogEntries: (_ limit: Int) -> [CatalogEntry], slots: DaySlots? = nil,
                   now: Date = .now) -> TodayPlan {
        let planned = slots.map { max(0, $0.newSlots - introducedToday(in: workspaceWords, now: now)) }
            ?? plannedNewWordCount(goalMinutes: goalMinutes, words: workspaceWords, now: now)
        guard includesCatalog else {
            return TodayPlan(planned: planned, quota: nil, intros: [], catalogHasMoreBeyondPlan: false)
        }
        let candidates = catalogEntries((planned ?? 0) + 1)
        let quota = newWordQuota(goalMinutes: goalMinutes, words: workspaceWords, plannedNewWords: planned,
                                 availableCatalogEntries: candidates.count, newSlots: slots?.newSlots, now: now)
        let catalogSlots = catalogSlots(for: workspaceWords, quota: quota, now: now)
        return TodayPlan(planned: planned, quota: quota, intros: Array(candidates.prefix(catalogSlots)),
                         catalogHasMoreBeyondPlan: candidates.count > catalogSlots)
    }

    // MARK: Slots

    /// Workspace key for reads without a workspace (tests, no active workspace); never stored by a view.
    private static let noWorkspace = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    private struct SlotCounts {
        let reviewsDone: Int
        let newDone: Int
        let introduced: Int
    }

    /// Done counts from today's sets (never from the schedule): distinct workspace words.
    /// reviewsDone: completed, not pending, answered while due today, not introduced today.
    /// newDone: introduced today, completed, not pending.
    private func slotCounts(in words: [Word], now: Date) -> SlotCounts {
        let isToday = calendar.isDate(activity.day, inSameDayAs: now)
        let introducedIDs = isToday ? (activity.introducedIDs ?? []) : []
        let completedIDs = isToday ? activity.completedIDs : []
        let pendingIDs = isToday ? activity.pendingIDs : []
        let dueTodayIDs = isToday ? (activity.dueTodayAnsweredIDs ?? []) : []
        var reviewsDone = 0
        var newDone = 0
        var introduced = 0
        for word in words {
            let id = word.persistentModelID
            let isIntroduced = introducedIDs.contains(id)
            if isIntroduced { introduced += 1 }
            guard completedIDs.contains(id), !pendingIDs.contains(id) else { continue }
            if isIntroduced {
                newDone += 1
            } else if dueTodayIDs.contains(id) {
                reviewsDone += 1
            }
        }
        return SlotCounts(reviewsDone: reviewsDone, newDone: newDone, introduced: introduced)
    }

    /// Today's green game credits: words that reached tier 3 through a practice answer or a game today (`gameMasteredIDs`), minus
    /// the words the slot progress currently counts (completed, not pending, introduced or answered while
    /// due). Sticky: no tier, pending or free-practice check, so progress never goes backwards and a word
    /// is never counted by both a slot and a credit.
    private func gameCredits(in workspaceWords: [Word], now: Date) -> [Word] {
        guard calendar.isDate(activity.day, inSameDayAs: now) else { return [] }
        let masteredIDs = activity.gameMasteredIDs ?? []
        guard !masteredIDs.isEmpty else { return [] }
        let introducedIDs = activity.introducedIDs ?? []
        let dueTodayIDs = activity.dueTodayAnsweredIDs ?? []
        return workspaceWords.filter(\.isActive).filter { word in
            let id = word.persistentModelID
            guard masteredIDs.contains(id) else { return false }
            let countedBySlot = activity.completedIDs.contains(id) && !activity.pendingIDs.contains(id)
                && (introducedIDs.contains(id) || dueTodayIDs.contains(id))
            return !countedBySlot
        }
    }

    /// Today's missed game words in miss order, mapped to active words of the scope.
    private func gameMissedWords(in scopeWords: [Word], now: Date) -> [Word] {
        guard calendar.isDate(activity.day, inSameDayAs: now) else { return [] }
        let words = scopeWords.filter(\.isActive)
        return (activity.gameMissedIDs ?? []).compactMap { id in words.first { $0.persistentModelID == id } }
    }

    /// Reviews due at pin time: non-new words due now and not done, pending non-new words, and the reviews
    /// already done today (so a mid-day re-pin keeps done work inside the slots).
    private func reviewsAtPin(in words: [Word], counts: SlotCounts, now: Date) -> Int {
        let isToday = calendar.isDate(activity.day, inSameDayAs: now)
        let introducedIDs = isToday ? (activity.introducedIDs ?? []) : []
        let pendingIDs = isToday ? activity.pendingIDs : []
        let planDueIDs = isToday ? (activity.dueTodayAnsweredIDs ?? []) : []
        let doneIDs = isToday ? Set(activity.completedIDs).union(activity.quizCompletedIDs ?? []) : []
        let open = words.filter { word in
            let id = word.persistentModelID
            guard !introducedIDs.contains(id), !DailyPlan.isNew(word) else { return false }
            // A pending word was a plan review only if it was due when answered (not free practice).
            if pendingIDs.contains(id) { return planDueIDs.contains(id) || word.dueDate <= now }
            return word.dueDate <= now && !doneIDs.contains(id)
        }.count
        return open + counts.reviewsDone
    }

    /// Never-reviewed words, the words introduced today and (with a catalog) the available entries.
    private func newAvailable(in words: [Word], counts: SlotCounts, goal: Int, includesCatalog: Bool,
                              catalogEntries: (_ limit: Int) -> [CatalogEntry], now: Date) -> Int {
        let isToday = calendar.isDate(activity.day, inSameDayAs: now)
        let introducedIDs = isToday ? (activity.introducedIDs ?? []) : []
        let never = words.filter { DailyPlan.isNew($0) && !introducedIDs.contains($0.persistentModelID) }.count
        return never + counts.introduced + (includesCatalog ? catalogEntries(goal).count : 0)
    }

    /// The slots in force: the stored ones for this workspace and goal (with grow-only `newSlots`
    /// applied), else fresh ones counted at `now` (the pin, or a goal re-pin). Pure: stores nothing.
    private func resolveSlots(workspaceID: UUID?, goalMinutes: Int?, workspaceWords: [Word],
                              includesCatalog: Bool, catalogEntries: (_ limit: Int) -> [CatalogEntry],
                              now: Date) -> DaySlots? {
        guard let goal = DailyPlan.newWordGoal(minutes: goalMinutes) else { return nil }
        let words = workspaceWords.filter(\.isActive)
        let id = workspaceID ?? Self.noWorkspace
        let counts = slotCounts(in: words, now: now)
        let isToday = calendar.isDate(activity.day, inSameDayAs: now)
        // Slots above the goal (pinned under the earlier "N reviews + N new" rule) are re-pinned.
        let stored = isToday ? activity.slots?.first {
            $0.workspaceID == id && $0.goalMinutes == goal && $0.reviewSlots + $0.newSlots <= goal
        } : nil
        if let stored, stored.newSlots >= goal - stored.reviewSlots { return stored }
        let available = newAvailable(in: words, counts: counts, goal: goal, includesCatalog: includesCatalog,
                                     catalogEntries: catalogEntries, now: now)
        if var stored {
            let progress = DailyPlan.slotProgress(reviewSlots: stored.reviewSlots, newSlots: stored.newSlots,
                                                  reviewsDone: counts.reviewsDone, newDone: counts.newDone)
            stored.newSlots = DailyPlan.grownNewSlots(current: stored.newSlots, goal: goal, reviewSlots: stored.reviewSlots,
                                                      newAvailable: available,
                                                      completed: progress.completed, total: progress.total)
            return stored
        }
        guard let pinned = DailyPlan.slots(goal: goal, reviewsAtPin: reviewsAtPin(in: words, counts: counts, now: now),
                                           newAvailable: available) else { return nil }
        return DaySlots(workspaceID: id, goalMinutes: goal, reviewSlots: pinned.reviews, newSlots: pinned.new,
                        pinnedAt: now)
    }

    /// Pins today's slots for the workspace if none exist for today, re-pins them when the goal changed
    /// (reviews due recounted at re-pin time, done counts kept), and grows `newSlots` while the plan is not
    /// complete. Calls `refresh(now:)` first. Writes only when something changes; call it from events
    /// (appear, scene active, workspace/goal/word-count change), never from a view body. Repository errors
    /// are logged by the repository wrapper and rethrown.
    func ensureDayPlan(workspaceID: UUID, goalMinutes: Int?, workspaceWords: [Word], includesCatalog: Bool,
                       catalogEntries: (_ limit: Int) -> [CatalogEntry], now: Date = .now) throws {
        refresh(now: now)
        guard calendar.isDate(activity.day, inSameDayAs: now) else { return }
        guard let resolved = resolveSlots(workspaceID: workspaceID, goalMinutes: goalMinutes,
                                          workspaceWords: workspaceWords, includesCatalog: includesCatalog,
                                          catalogEntries: catalogEntries, now: now) else { return }
        if activity.slots?.contains(resolved) == true { return }
        var next = activity
        var slots = next.slots ?? []
        slots.removeAll { $0.workspaceID == workspaceID }
        slots.append(resolved)
        next.slots = slots
        let commit = try repository.prepareSave(next)
        activity = next
        commit()
    }

    /// The hero and the done screen's Today card: the whole workspace's plan, progress and split (never a folder).
    /// With a plan, progress and split are the pinned slots (see `ensureDayPlan`); `slots` is nil without a goal.
    struct DayStatus: Equatable {
        let plan: TodayPlan
        let progress: Summary
        let split: PlanSplit
        let slots: DaySlots?
        /// Green game credits past the plan's total (over-fulfilment); 0 without games or a goal.
        var gameBeyondPlan: Int = 0
    }

    /// Pure read for views: the pinned slots, or the same numbers computed (not stored) before the pin.
    func dayStatus(goalMinutes: Int?, workspaceID: UUID?, workspaceWords: [Word], includesCatalog: Bool,
                   catalogEntries: (_ limit: Int) -> [CatalogEntry], now: Date = .now) -> DayStatus {
        guard let slots = resolveSlots(workspaceID: workspaceID, goalMinutes: goalMinutes,
                                       workspaceWords: workspaceWords, includesCatalog: includesCatalog,
                                       catalogEntries: catalogEntries, now: now) else {
            let plan = todayPlan(goalMinutes: goalMinutes, workspaceWords: workspaceWords,
                                 includesCatalog: includesCatalog, catalogEntries: catalogEntries, now: now)
            return DayStatus(plan: plan,
                             progress: progress(for: workspaceWords, plannedNewWords: plan.planned, quota: plan.quota,
                                                catalogNewWords: plan.catalogCount, now: now),
                             split: planSplit(for: workspaceWords, plannedNewWords: plan.planned, quota: plan.quota,
                                              catalogNewWords: plan.catalogCount, now: now),
                             slots: nil)
        }
        let activeWords = workspaceWords.filter(\.isActive)
        let counts = slotCounts(in: activeWords, now: now)
        let done = DailyPlan.slotProgress(reviewSlots: slots.reviewSlots, newSlots: slots.newSlots,
                                          reviewsDone: counts.reviewsDone, newDone: counts.newDone)
        let credited = DailyPlan.creditedProgress(slotCompleted: done.completed, total: done.total,
                                                  gameCredits: gameCredits(in: activeWords, now: now).count)
        let plan = todayPlan(goalMinutes: goalMinutes, workspaceWords: workspaceWords,
                             includesCatalog: includesCatalog, catalogEntries: catalogEntries, slots: slots, now: now)
        return DayStatus(plan: plan,
                         progress: Summary(completed: credited.completed, remaining: done.total - credited.completed),
                         split: PlanSplit(reviews: slots.reviewSlots, newWords: slots.newSlots), slots: slots,
                         gameBeyondPlan: credited.beyondPlan)
    }

    /// `dayStatus` for the active workspace, the way Today and the game screen both compute it.
    func dayStatus(workspaces: WorkspaceStore, catalog: CatalogStore, storedWords: [Word],
                   now: Date = .now) -> DayStatus {
        dayStatus(goalMinutes: workspaces.active?.goalMinutes, workspaceID: workspaces.activeID,
                  workspaceWords: WorkspaceScope.words(storedWords, workspaceID: workspaces.activeID),
                  includesCatalog: workspaces.active != nil,
                  catalogEntries: { limit in
                      workspaces.active.map {
                          catalog.entries(for: $0, storedWords: storedWords, excluding: [], limit: limit)
                      } ?? []
                  }, now: now)
    }

    /// The plan as a scope sees it: unchanged for the whole workspace; for a folder no quota,
    /// no intros and no catalog beyond the plan (the planned count stays the workspace's).
    static func scopePlan(_ plan: TodayPlan, includesCatalog: Bool) -> TodayPlan {
        guard !includesCatalog else { return plan }
        return TodayPlan(planned: plan.planned, quota: nil, intros: [], catalogHasMoreBeyondPlan: false)
    }

    // MARK: Next batch

    /// What the next Today tap serves, in order (the only source for the hero label and the session):
    /// 1. `.plan`: plan reviews (pending first, then the most overdue, at most the open review slots plus
    ///    pending new words), then the open new slots, 50/50 with a catalog;
    /// 2. `.offPlan`: due reviews beyond the slots and pending words outside the plan (never-reviewed,
    ///    non-pending words are excluded);
    /// 3. `.extra`: further never-reviewed words (and catalog entries) beyond the plan;
    /// 4. `.none`: free practice.
    /// Without slots (no goal) only due reviews are served.
    ///
    /// Game rules on top (see `DailyPlan.leadingGameMisses`): a word credited green by a game today is skipped
    /// unless it is pending (it keeps its FSRS due date), and today's game misses lead the batch. In the
    /// whole-workspace scope every miss leads; in a folder scope only that folder's misses do.
    private func nextBatch(scopeWords: [Word], workspaceWords: [Word], plan: TodayPlan, slots: DaySlots?,
                           includesCatalog: Bool, catalogEntries: (_ limit: Int) -> [CatalogEntry],
                           now: Date) -> (kind: DailyPlan.BatchKind, words: [Word], intros: [CatalogEntry]) {
        let isToday = calendar.isDate(activity.day, inSameDayAs: now)
        let credited = isToday ? (activity.gameMasteredIDs ?? []) : []
        let pending = pendingIDs(now: now)
        let scope = credited.isEmpty ? scopeWords : scopeWords.filter {
            !credited.contains($0.persistentModelID) || pending.contains($0.persistentModelID)
        }
        let base = planBatch(scopeWords: scope, workspaceWords: workspaceWords, plan: plan, slots: slots,
                             includesCatalog: includesCatalog, catalogEntries: catalogEntries, now: now)
        return DailyPlan.leadingGameMisses(missed: gameMissedWords(in: scope, now: now), words: base.words,
                                           intros: base.intros, kind: base.kind)
    }

    private func planBatch(scopeWords: [Word], workspaceWords: [Word], plan: TodayPlan, slots: DaySlots?,
                           includesCatalog: Bool, catalogEntries: (_ limit: Int) -> [CatalogEntry],
                           now: Date) -> (kind: DailyPlan.BatchKind, words: [Word], intros: [CatalogEntry]) {
        let pending = pendingIDs(now: now)
        guard let slots else {
            let due = planParts(for: scopeWords, plannedNewWords: nil, quota: nil, now: now).reviews
            let reviews = DailyPlan.reviewBatch(due, pendingIDs: pending, limit: DailyPlan.sessionSize)
            return (reviews.isEmpty ? .none : .plan, reviews, [])
        }
        let isToday = calendar.isDate(activity.day, inSameDayAs: now)
        let introducedIDs = isToday ? (activity.introducedIDs ?? []) : []
        let counts = slotCounts(in: workspaceWords.filter(\.isActive), now: now)
        let openReviews = max(0, slots.reviewSlots - counts.reviewsDone)

        // 1. Plan batch. Reviews due after the pin are off-plan; pending new words take no review slot.
        let parts = planParts(for: scopeWords, plannedNewWords: plan.planned, quota: plan.quota, now: now)
        let planDueIDs = isToday ? (activity.dueTodayAnsweredIDs ?? []) : []
        // A pending word is a plan review when it is new today or was due when answered; an Again in free
        // practice on a word that was not due is off-plan.
        let planReviews = parts.reviews.filter {
            let id = $0.persistentModelID
            if pending.contains(id) { return introducedIDs.contains(id) || planDueIDs.contains(id) || $0.dueDate <= slots.pinnedAt }
            return $0.dueDate <= slots.pinnedAt
        }
        let pendingNew = planReviews.filter {
            pending.contains($0.persistentModelID) && introducedIDs.contains($0.persistentModelID)
        }.count
        let limited = DailyPlan.reviewBatch(planReviews, pendingIDs: pending, limit: openReviews + pendingNew)
        if !(limited + parts.own + parts.catalog).isEmpty || !plan.intros.isEmpty {
            let batch = DailyPlan.batchCounts(reviews: limited.count, own: parts.own.count,
                                              catalog: parts.catalog.count + plan.intros.count)
            let catalogWords = Array(parts.catalog.prefix(min(batch.catalog, parts.catalog.count)))
            let words = Array(limited.prefix(batch.reviews)) + parts.own.prefix(batch.own) + catalogWords
            let intros = Array(plan.intros.prefix(batch.catalog - catalogWords.count))
            return (.plan, topUp(words, intros: intros, scopeWords: scopeWords, includesCatalog: includesCatalog, now: now),
                    intros)
        }

        // 2. Off-plan: current non-new words and every pending word.
        let off = planParts(for: scopeWords, plannedNewWords: 0, quota: nil, now: now).reviews
        let offBatch = DailyPlan.reviewBatch(off, pendingIDs: pending, limit: DailyPlan.sessionSize)
        if !offBatch.isEmpty {
            return (.offPlan, topUp(offBatch, intros: [], scopeWords: scopeWords, includesCatalog: includesCatalog, now: now), [])
        }

        // 3. "Learn more": further new words; a folder has no catalog.
        let extra = extraNewWords(for: scopeWords, excluding: [], now: now)
        let ownExtra = includesCatalog ? extra.filter { $0.catalogEntryID == nil } : extra
        let catalogExtra = includesCatalog ? extra.filter { $0.catalogEntryID != nil } : []
        let entries = includesCatalog ? catalogEntries(DailyPlan.sessionSize) : []
        let batch = DailyPlan.batchCounts(reviews: 0, own: ownExtra.count, catalog: catalogExtra.count + entries.count)
        let catalogWords = Array(catalogExtra.prefix(min(batch.catalog, catalogExtra.count)))
        let words = Array(ownExtra.prefix(batch.own)) + catalogWords
        let intros = Array(entries.prefix(batch.catalog - catalogWords.count))
        return (words.isEmpty && intros.isEmpty ? .none : .extra, words, intros)
    }

    func batchKind(scopeWords: [Word], workspaceWords: [Word], scopePlan: TodayPlan, slots: DaySlots?,
                   includesCatalog: Bool, catalogEntries: (_ limit: Int) -> [CatalogEntry],
                   now: Date = .now) -> DailyPlan.BatchKind {
        nextBatch(scopeWords: scopeWords, workspaceWords: workspaceWords, plan: scopePlan, slots: slots,
                  includesCatalog: includesCatalog, catalogEntries: catalogEntries, now: now).kind
    }

    /// What a flashcard session starts with, unshuffled (the view shuffles and builds the queue).
    struct SessionPlan: Equatable {
        let words: [Word]
        let intros: [CatalogEntry]
        let order: FlashcardQueue.Order
        /// Nothing is due: the view practices up to ten random words of `words`.
        let isFreePractice: Bool
    }

    func sessionPlan(_ session: FlashcardSession, workspaceID: UUID?, workspaceWords: [Word],
                     scopeWords: [Word], includesCatalog: Bool, goalMinutes: Int?,
                     catalogEntries: (_ set: CatalogSetKey?, _ limit: Int) -> [CatalogEntry],
                     setWords: (CatalogSetKey) -> [Word], now: Date = .now) -> SessionPlan {
        switch session {
        case .hardWords:
            return SessionPlan(words: StudyProgress.hardWords(scopeWords), intros: [], order: .interleaved,
                               isFreePractice: false)
        case .set(let key):
            let limit = DailyPlan.newWordGoal(minutes: goalMinutes) ?? DailyPlan.defaultMinutes
            return SessionPlan(words: reviewWords(for: setWords(key), plannedNewWords: nil, now: now),
                               intros: catalogEntries(key, limit), order: .introsFirst, isFreePractice: false)
        case .review:
            let plan = todayPlan(goalMinutes: goalMinutes, workspaceWords: workspaceWords,
                                 includesCatalog: includesCatalog, catalogEntries: { catalogEntries(nil, $0) },
                                 now: now)
            let words = reviewWords(for: scopeWords, plannedNewWords: plan.planned, quota: plan.quota, now: now)
            return finish(words: words, intros: plan.intros, scopeWords: scopeWords)
        case .today:
            let slots = resolveSlots(workspaceID: workspaceID, goalMinutes: goalMinutes,
                                     workspaceWords: workspaceWords, includesCatalog: includesCatalog,
                                     catalogEntries: { catalogEntries(nil, $0) }, now: now)
            let plan = todayPlan(goalMinutes: goalMinutes, workspaceWords: workspaceWords,
                                 includesCatalog: includesCatalog, catalogEntries: { catalogEntries(nil, $0) },
                                 slots: slots, now: now)
            let batch = nextBatch(scopeWords: scopeWords, workspaceWords: workspaceWords,
                                  plan: DailyStudyStore.scopePlan(plan, includesCatalog: includesCatalog),
                                  slots: slots, includesCatalog: includesCatalog,
                                  catalogEntries: { catalogEntries(nil, $0) }, now: now)
            return finish(words: batch.words, intros: batch.intros, scopeWords: scopeWords)
        }
    }

    private func finish(words: [Word], intros: [CatalogEntry], scopeWords: [Word]) -> SessionPlan {
        let free = words.isEmpty && intros.isEmpty && !scopeWords.isEmpty
        return SessionPlan(words: free ? scopeWords : words, intros: intros, order: .interleaved,
                           isFreePractice: free)
    }

    private func pendingIDs(now: Date) -> [PersistentIdentifier] {
        calendar.isDate(activity.day, inSameDayAs: now) ? activity.pendingIDs : []
    }

    /// The Set screen's primary action. "Due in the set" is what the `.set` session serves.
    func setAction(setWords: [Word], availableEntries: Int, now: Date = .now) -> CatalogSetAction {
        CatalogSetProgress.action(availableEntries: availableEntries,
                                  dueWords: reviewWords(for: setWords, plannedNewWords: nil, now: now).count)
    }

    /// In a folder scope, empty batch slots take the folder's new words even when today's quota is used up.
    private func topUp(_ words: [Word], intros: [CatalogEntry], scopeWords: [Word], includesCatalog: Bool,
                       now: Date) -> [Word] {
        let room = DailyPlan.sessionSize - words.count - intros.count
        guard !includesCatalog, room > 0 else { return words }
        return words + extraNewWords(for: scopeWords, excluding: words, now: now).prefix(room)
    }

    private func extraNewWords(for words: [Word], excluding plan: [Word], now: Date) -> [Word] {
        let isToday = calendar.isDate(activity.day, inSameDayAs: now)
        let pendingIDs = isToday ? activity.pendingIDs : []
        let included = Set(plan.map(\.persistentModelID))
        return DailyPlan.oldestFirst(words.filter(\.isActive).filter {
            DailyPlan.isNew($0) && !included.contains($0.persistentModelID)
                && !pendingIDs.contains($0.persistentModelID)
        })
    }

    /// A review counts toward the plan only if it was due at the pin (`DaySlots.pinnedAt` of its workspace),
    /// or, before a pin exists, due now. A word due later today and answered early is off-plan.
    private func isPlanDue(_ word: Word, now: Date) -> Bool {
        let isToday = calendar.isDate(activity.day, inSameDayAs: now)
        let pinned = isToday ? activity.slots?.first { $0.workspaceID == word.effectiveWorkspaceID }?.pinnedAt : nil
        return word.dueDate <= (pinned ?? now)
    }

    func answerTotals(for words: [Word], now: Date = .now) -> AnswerTotals {
        let words = words.filter(\.isActive)
        guard calendar.isDate(activity.day, inSameDayAs: now) else {
            return AnswerTotals(correct: 0, incorrect: 0)
        }
        let existingIDs = words.map(\.persistentModelID)
        let answers = (activity.answers ?? []).filter { existingIDs.contains($0.wordID) }
        let correct = answers.filter(\.isCorrect).count
        return AnswerTotals(correct: correct, incorrect: answers.count - correct)
    }

    /// Every answer moves the ring through `KnowledgeProgressService.apply`. `affectsPlan == false`
    /// (guided reinforcement): FSRS and today's plan sets stay as they are; only knowledge, answer
    /// totals and a non-scheduling log entry change (D5 of knowledge-scoring-service.md).
    @discardableResult
    func recordPracticeAnswer(word: Word, answer: KnowledgeAnswer, exercise: PracticeExercise,
                              context: ModelContext, affectsPlan: Bool = true,
                              now: Date = .now) throws -> KnowledgeProgressService.Assessment {
        let mode = exercise.mode
        let isCorrect = KnowledgeProgressService.isCorrect(answer)
        let previous = (tier: word.knowledgeTier, quarters: word.gameTierQuarters, base: word.gameTierBase)
        let previousSRS = SRSState(word: word)
        let previousUpdatedAt = word.updatedAt
        func restore() {
            (word.knowledgeTier, word.gameTierQuarters, word.gameTierBase) = previous
            previousSRS.write(to: word)
            word.updatedAt = previousUpdatedAt
        }
        let isDue = word.dueDate <= now
        let wasLearned = KnowledgeProgressService.isLearned(word)
        let wasNew = DailyPlan.isNew(word)
        let wasDueToday = isPlanDue(word, now: now)
        let assessment = KnowledgeProgressService.apply(answer, exercise: exercise, to: word)
        var next = affectsPlan
            ? nextActivity(wordID: word.persistentModelID, isCorrect: isCorrect, isQuiz: true,
                           wasNew: wasNew, wasDueToday: wasDueToday, now: now)
            : answerOnlyActivity(wordID: word.persistentModelID, isCorrect: isCorrect, now: now)
        if !wasLearned, KnowledgeProgressService.isLearned(word) { creditGreen(word.persistentModelID, in: &next) }
        let commit: () -> Void
        do {
            commit = try repository.prepareSave(next)
        } catch {
            restore()
            throw error
        }
        let entry: ReviewLogEntry?
        if affectsPlan, let grade = SRSEngine.practiceGrade(for: answer, isDue: isDue) {
            let transition = SRSEngine.transition(grade, from: previousSRS, now: now)
            transition.after.write(to: word)
            entry = makeLogEntry(for: word, mode: mode, transition: transition, rating: grade,
                                 affectsSchedule: true, now: now)
        } else {
            entry = makeLogEntry(for: word, mode: mode,
                                 transition: SRSEngine.observation(previousSRS, now: now),
                                 rating: SRSEngine.wouldBeGrade(for: answer), affectsSchedule: false, now: now)
        }
        word.updatedAt = now
        if let entry { context.insert(entry) }
        do {
            try logger.logged("word_progress.save") { try context.save() }
        } catch {
            restore()
            if let entry { discard(entry, in: context) }
            throw error
        }
        activity = next
        commit()
        logAnswer(mode, isCorrect: isCorrect)
        changeSignal?.notify()
        return assessment
    }

    /// Green credit: a word that reached tier 3 today leads no batch as a miss and counts once.
    private func creditGreen(_ id: PersistentIdentifier, in next: inout DailyActivity) {
        var mastered = next.gameMasteredIDs ?? []
        if !mastered.contains(id) { mastered.append(id) }
        next.gameMasteredIDs = mastered
        next.gameMissedIDs?.removeAll { $0 == id }
        if next.gameMissedIDs?.isEmpty == true { next.gameMissedIDs = nil }
    }

    // MARK: Word games

    /// What one finished game round did to the words.
    struct GameRoundEffect: Equatable {
        /// Words whose knowledge tier changed by a full step.
        let tierChanged: Int
        /// Words that reached tier 3 in this round, in input order.
        let newlyGreen: [PersistentIdentifier]
    }

    /// The single game to word/plan write for one finished round: each `steps` entry is one net quarter
    /// (-1 or +1) through `KnowledgeProgressService.applyGameStep`; `missed` words go on today's game-miss
    /// list (served first in the next batch); words that reach tier 3 become today's green credit (counted
    /// toward the plan by `dayStatus`). It never grades a card, touches the FSRS schedule, writes a
    /// `ReviewLogEntry` or changes the answered/completed/pending sets. A word whose tier or counter changed
    /// gets `updatedAt = now` once; the change signal fires once per round. On a failed save every word is
    /// restored and no activity is published.
    ///
    /// Future: game answers that count as plan answers would go through a `recordGameAnswers` sibling that
    /// reuses `nextActivity`; not implemented.
    @discardableResult
    func recordGameRound(steps: [(word: Word, quarters: Int)], missed: [Word], context: ModelContext,
                         now: Date = .now) throws -> GameRoundEffect {
        refresh(now: now)
        struct Snapshot {
            let word: Word
            let tier: Int?
            let quarters: Int
            let base: Int?
            let updatedAt: Date?
        }
        var snapshots: [Snapshot] = []
        var newlyGreen: [PersistentIdentifier] = []
        var tierChanged = 0
        var changedWords = 0
        var seen: [PersistentIdentifier] = []
        for step in steps where step.word.isActive && !seen.contains(step.word.persistentModelID) {
            let word = step.word
            seen.append(word.persistentModelID)
            let snapshot = Snapshot(word: word, tier: word.knowledgeTier,
                                    quarters: word.gameTierQuarters, base: word.gameTierBase,
                                    updatedAt: word.updatedAt)
            let wasLearned = KnowledgeProgressService.isLearned(word)
            let outcome = KnowledgeProgressService.applyGameStep(step.quarters, to: word)
            snapshots.append(snapshot)
            if outcome.tierChanged { tierChanged += 1 }
            if !wasLearned, KnowledgeProgressService.isLearned(word) {
                newlyGreen.append(word.persistentModelID)
            }
            if outcome.tierChanged || word.gameTierQuarters != snapshot.quarters {
                word.updatedAt = now
                changedWords += 1
            }
        }

        var next = activity
        var missedIDs = next.gameMissedIDs ?? []
        for word in missed where word.isActive {
            let id = word.persistentModelID
            if !missedIDs.contains(id) { missedIDs.append(id) }
        }
        next.gameMissedIDs = missedIDs.isEmpty ? nil : missedIDs
        for id in newlyGreen { creditGreen(id, in: &next) }
        func restore() {
            for snapshot in snapshots {
                snapshot.word.knowledgeTier = snapshot.tier
                snapshot.word.gameTierQuarters = snapshot.quarters
                snapshot.word.gameTierBase = snapshot.base
                snapshot.word.updatedAt = snapshot.updatedAt
            }
        }
        let commit: () -> Void
        do {
            commit = try repository.prepareSave(next)
            if !snapshots.isEmpty { try logger.logged("game_progress.save") { try context.save() } }
        } catch {
            restore()
            throw error
        }
        activity = next
        commit()
        if changedWords > 0 { changeSignal?.notify() }
        return GameRoundEffect(tierChanged: tierChanged, newlyGreen: newlyGreen)
    }

    /// Puts words on today's game-miss list (no duplicates, miss order). Touches nothing else: no `Word`
    /// write, no change signal, no log entry, no completion or plan set.
    func recordGameMisses(_ words: [Word], now: Date = .now) throws {
        refresh(now: now)
        var next = activity
        var missedIDs = next.gameMissedIDs ?? []
        for word in words where word.isActive && !missedIDs.contains(word.persistentModelID) {
            missedIDs.append(word.persistentModelID)
        }
        guard missedIDs != (next.gameMissedIDs ?? []) else { return }
        next.gameMissedIDs = missedIDs
        let commit = try repository.prepareSave(next)
        activity = next
        commit()
    }

    /// Today's activity with only one more answer; every other set is copied unchanged.
    private func answerOnlyActivity(wordID: PersistentIdentifier, isCorrect: Bool, now: Date) -> DailyActivity {
        var next = calendar.isDate(activity.day, inSameDayAs: now) ? activity : DailyActivity(day: now)
        var answers = next.answers ?? []
        answers.append(DailyActivityAnswer(wordID: wordID, isCorrect: isCorrect))
        next.answers = answers
        return next
    }

    func record(wordID: PersistentIdentifier, grade: ReviewGrade, now: Date = .now) throws {
        let next = nextActivity(wordID: wordID, isCorrect: grade != .again, isQuiz: false,
                                wasNew: false, wasDueToday: false, now: now)
        let commit = try repository.prepareSave(next)
        activity = next
        commit()
        logAnswer(.flashcards, isCorrect: grade != .again, grade: grade)
    }

    /// Save the schedule before publishing completion. Restore only this word on failure.
    func review(_ grade: ReviewGrade, to word: Word, context: ModelContext, now: Date = .now) throws {
        // Encoding is prepared first so a serialization failure cannot leave a half-recorded review.
        let next = nextActivity(wordID: word.persistentModelID, isCorrect: grade != .again, isQuiz: false,
                                wasNew: DailyPlan.isNew(word), wasDueToday: isPlanDue(word, now: now), now: now)
        let commit = try repository.prepareSave(next)
        let previous = SRSState(word: word)
        let previousKnowledge = word.knowledgeTier
        let previousGame = (word.gameTierQuarters, word.gameTierBase)
        let previousUpdatedAt = word.updatedAt
        KnowledgeProgressService.setTier(from: grade, on: word, now: now, calendar: calendar)
        let transition = SRSEngine.transition(grade, from: previous, now: now)
        transition.after.write(to: word)
        let entry = makeLogEntry(for: word, mode: .flashcards, transition: transition, rating: grade,
                                 affectsSchedule: true, now: now)
        word.updatedAt = now
        if let entry { context.insert(entry) }
        do {
            try logger.logged("word_progress.save") { try context.save() }
        } catch {
            previous.write(to: word)
            word.knowledgeTier = previousKnowledge
            (word.gameTierQuarters, word.gameTierBase) = previousGame
            word.updatedAt = previousUpdatedAt
            if let entry { discard(entry, in: context) }
            throw error
        }
        activity = next
        commit()
        logAnswer(.flashcards, isCorrect: grade != .again, grade: grade)
        changeSignal?.notify()
    }

    /// Drops an entry whose save failed. Nothing was written to the store; the delete also takes
    /// the pending insert out of the context so a later save cannot persist it. (On iOS 26 the
    /// same context may still return the dropped object from a fetch until it is reloaded; other
    /// contexts, which sync and the views use, never see it.)
    private func discard(_ entry: ReviewLogEntry, in context: ModelContext) {
        context.delete(entry)
        context.processPendingChanges()
    }

    /// The review-log entry saved together with the word; nil for a word without a sync uuid.
    private func makeLogEntry(for word: Word, mode: PracticeMode, transition: ReviewTransition,
                              rating: ReviewGrade, affectsSchedule: Bool, now: Date) -> ReviewLogEntry? {
        guard let wordID = word.uuid else { return nil }
        return ReviewLogEntry(wordID: wordID, workspaceID: word.effectiveWorkspaceID, mode: mode,
                              transition: transition, rating: rating, affectsSchedule: affectsSchedule,
                              reviewedAt: now)
    }

    /// Practice screen and result only (never the word); listening also counts toward quiz completion.
    private func logAnswer(_ mode: PracticeMode, isCorrect: Bool, grade: ReviewGrade? = nil) {
        var properties: [LogKey: LogValue] = [.mode: .name(mode), .correct: .bool(isCorrect)]
        if let grade { properties[.grade] = .name(grade) }
        logger.log(.practiceAnswered, properties)
        session?.answered += 1
        if isCorrect { session?.correct += 1 }
    }

    /// Starts counting answers for one practice screen; a no-op while a session runs (re-appear, nested stages).
    func beginPracticeSession(_ mode: PracticeSessionMode, set: CatalogSetKey? = nil) {
        guard session == nil else { return }
        session = (mode, set, 0, 0)
        var properties: [LogKey: LogValue] = [.mode: .name(mode)]
        if let set { properties[.catalogSet] = .name(set.rawValue) }
        logger.log(.practiceSessionStarted, properties)
    }

    /// Logs one `practice.session_finished` when the session had answers, then clears it.
    func endPracticeSession(completed: Bool) {
        defer { session = nil }
        guard let session, session.answered > 0 else { return }
        var properties: [LogKey: LogValue] = [.mode: .name(session.mode), .count: .int(session.answered),
                                              .correctCount: .int(session.correct), .completed: .bool(completed)]
        if let set = session.set { properties[.catalogSet] = .name(set.rawValue) }
        logger.log(.practiceSessionFinished, properties)
    }

    private func nextActivity(wordID: PersistentIdentifier, isCorrect: Bool, isQuiz: Bool, wasNew: Bool,
                              wasDueToday: Bool, now: Date) -> DailyActivity {
        var next = calendar.isDate(activity.day, inSameDayAs: now) ? activity : DailyActivity(day: now)
        // A repeat answer to a word first answered today must not become "due today" just because its
        // own reschedule landed before the end of the day.
        let answeredBefore = next.completedIDs.contains(wordID) || next.pendingIDs.contains(wordID)
        var quizCompletedIDs = next.quizCompletedIDs ?? []
        quizCompletedIDs.removeAll { $0 == wordID }
        next.completedIDs.removeAll { $0 == wordID }
        next.pendingIDs.removeAll { $0 == wordID }
        if !isCorrect {
            next.pendingIDs.append(wordID)
        } else {
            next.completedIDs.append(wordID)
            if isQuiz { quizCompletedIDs.append(wordID) }
        }
        next.quizCompletedIDs = quizCompletedIDs
        var answers = next.answers ?? []
        answers.append(DailyActivityAnswer(wordID: wordID, isCorrect: isCorrect))
        next.answers = answers
        var introducedIDs = next.introducedIDs ?? []
        if wasNew, !introducedIDs.contains(wordID) { introducedIDs.append(wordID) }
        var dueTodayAnsweredIDs = next.dueTodayAnsweredIDs ?? []
        if wasDueToday, !answeredBefore, !dueTodayAnsweredIDs.contains(wordID) { dueTodayAnsweredIDs.append(wordID) }
        // Keep the stored JSON as before until the plan fields are needed.
        next.introducedIDs = introducedIDs.isEmpty ? nil : introducedIDs
        next.dueTodayAnsweredIDs = dueTodayAnsweredIDs.isEmpty ? nil : dueTodayAnsweredIDs
        // A plan-affecting answer takes the word off today's game-miss list.
        next.gameMissedIDs?.removeAll { $0 == wordID }
        if next.gameMissedIDs?.isEmpty == true { next.gameMissedIDs = nil }
        return next
    }
}
