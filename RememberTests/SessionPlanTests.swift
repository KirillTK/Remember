import SwiftData
import XCTest
@testable import Remember

/// `DailyStudyStore.sessionPlan` and `setAction`: the session is built from the same plan as Today.
@MainActor
final class SessionPlanTests: XCTestCase {
    private typealias F = CatalogFixtures

    private let now = Date(timeIntervalSince1970: 1_794_225_600)
    private let food = CatalogSetKey(level: .a1, topic: .food)
    private var container: ModelContainer!

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }

    override func setUpWithError() throws {
        container = try F.container()
    }

    private func store() -> DailyStudyStore {
        DailyStudyStore(repository: InMemoryDailyActivityRepository(), calendar: calendar, now: now)
    }

    private func word(_ term: String, entryID: String? = nil, interval: Double = 0, age: Double = 0,
                      due: Date? = nil) -> Word {
        let word = Word(russian: "x\(term)", polish: term, side: .term, createdAt: now.addingTimeInterval(-age))
        word.catalogEntryID = entryID
        if interval > 0 {
            word.repetitions = 3
            word.intervalDays = interval
            word.dueDate = due ?? now.addingTimeInterval(interval * 86_400)
        }
        container.mainContext.insert(word)
        try? container.mainContext.save() // permanent persistent IDs, as in the app
        return word
    }

    private func entries(_ count: Int) -> [CatalogEntry] {
        (0..<count).map { F.entry("e\($0)", topic: .food, rank: $0 + 1, term: "term\($0)") }
    }

    /// Records every `(set, limit)` call of the entries closure.
    private final class Calls { var values: [(CatalogSetKey?, Int)] = [] }

    private func plan(_ session: FlashcardSession, store: DailyStudyStore, words: [Word], scope: [Word]? = nil,
                      includesCatalog: Bool = true, goal: Int? = 5, available: Int = 10,
                      setWords: [Word] = [], calls: Calls = Calls(),
                      workspaceID: UUID? = nil) -> DailyStudyStore.SessionPlan {
        let supply = entries(available)
        return store.sessionPlan(session, workspaceID: workspaceID, workspaceWords: words, scopeWords: scope ?? words,
                                 includesCatalog: includesCatalog, goalMinutes: goal,
                                 catalogEntries: { set, limit in
                                     calls.values.append((set, limit))
                                     return Array(supply.prefix(limit))
                                 },
                                 setWords: { _ in setWords }, now: now)
    }

    func testReviewUsesTheTodayPlanQuotaAndInterleaves() {
        let own = [word("a", age: 300), word("b", age: 200)]
        let calls = Calls()
        let result = plan(.review, store: store(), words: own, calls: calls)
        XCTAssertEqual(result.intros.map(\.id), ["e0", "e1", "e2"], "3 catalog + 2 own")
        XCTAssertEqual(Set(result.words.map(\.polish)), ["a", "b"])
        XCTAssertEqual(result.order, .interleaved)
        XCTAssertFalse(result.isFreePractice)
        XCTAssertTrue(calls.values.allSatisfy { $0.0 == nil }, "the whole catalog, not a set")
    }

    /// A store that already introduced `count` new words today (graded Good), so the plan is done.
    private func storeWithIntroduced(_ count: Int) throws -> (DailyStudyStore, [Word]) {
        let store = store()
        let introduced = (0..<count).map { word("i\($0)", age: Double(5000 - $0)) }
        for word in introduced { try store.review(.good, to: word, context: container.mainContext, now: now) }
        return (store, introduced)
    }

    func testTodayAfterThePlanServesTenExtrasFiftyFiftyWithEntries() throws {
        let (store, introduced) = try storeWithIntroduced(5)
        let own = (0..<8).map { word("o\($0)", age: Double(1000 - $0)) }
        let calls = Calls()
        let result = plan(.today, store: store, words: introduced + own, calls: calls)
        XCTAssertEqual(result.words.count, 5, "5 own extras")
        XCTAssertEqual(result.intros.count, 5, "5 further entries")
        XCTAssertEqual(result.words.map(\.polish), ["o0", "o1", "o2", "o3", "o4"], "oldest first")
        XCTAssertTrue(calls.values.allSatisfy { $0.0 == nil })
        XCTAssertEqual(result.order, .interleaved)
        XCTAssertFalse(result.isFreePractice)
    }

    func testSetSessionServesTheSetsEntriesFirstThenItsDueWords() {
        let due = word("woda", entryID: "water", interval: 30, due: now.addingTimeInterval(-86_400))
        let notDue = word("chleb", entryID: "bread", interval: 30)
        let calls = Calls()
        let store = store()
        let result = plan(.set(food), store: store, words: [due, notDue], goal: 5, setWords: [due, notDue],
                          calls: calls)
        XCTAssertEqual(calls.values.count, 1)
        XCTAssertEqual(calls.values.first?.0, food)
        XCTAssertEqual(calls.values.first?.1, 5, "goal 5 gives a batch of 5")
        XCTAssertEqual(result.words, [due], "a non-due learned set word is not in the session")
        XCTAssertEqual(result.order, .introsFirst)
        XCTAssertFalse(result.isFreePractice)

        let defaults = Calls()
        _ = plan(.set(food), store: store, words: [], goal: nil, calls: defaults)
        XCTAssertEqual(defaults.values.first?.1, DailyPlan.defaultMinutes)
    }

    func testSetSessionIncludesNeverGradedWordsOfTheSetOnly() {
        let pending = word("woda", entryID: "water")
        let outside = word("outside")
        let result = plan(.set(food), store: store(), words: [pending, outside], setWords: [pending])
        XCTAssertEqual(result.words, [pending])
    }

    func testHardWordsSessionHasOnlyHardWords() {
        let hard = word("hard")
        hard.repetitions = 1
        hard.intervalDays = 1
        hard.lapseCount = 7
        hard.easeFactor = 1.3
        hard.lastReviewGradeRawValue = ReviewGrade.again.rawValue
        let easy = word("easy", interval: 30)
        let result = plan(.hardWords, store: store(), words: [hard, easy])
        XCTAssertEqual(result.words, [hard])
        XCTAssertTrue(result.intros.isEmpty)
    }

    func testNothingDueAndNoIntrosIsFreePractice() {
        let learned = [word("a", interval: 30), word("b", interval: 30)]
        let result = plan(.review, store: store(), words: learned, available: 0)
        XCTAssertTrue(result.isFreePractice)
        XCTAssertEqual(result.words, learned)
        XCTAssertTrue(result.intros.isEmpty)
    }

    func testFolderScopeHasNoIntrosAndKeepsTheOldSelection() {
        let own = (0..<8).map { word("o\($0)", age: Double(1000 - $0)) }
        let calls = Calls()
        let review = plan(.review, store: store(), words: own, includesCatalog: false, calls: calls)
        XCTAssertTrue(review.intros.isEmpty)
        XCTAssertEqual(review.words.count, 5, "the plain oldest-first selection of the goal")
        let more = plan(.today, store: store(), words: own, includesCatalog: false, calls: calls)
        XCTAssertTrue(more.intros.isEmpty)
        XCTAssertEqual(more.words.count, 8, "the 5 planned folder words topped up with the other 3")
        XCTAssertTrue(calls.values.isEmpty, "the catalog is not asked in a folder")
    }

    // MARK: Guided Today session (.today serves a batch of at most ten words)

    /// Fourteen due reviews, `r0` the most overdue.
    private func dueReviews(_ count: Int = 14) -> [Word] {
        (0..<count).map { word("r\($0)", interval: 30, age: Double(500 - $0),
                              due: now.addingTimeInterval(-Double(count - $0) * 86_400)) }
    }

    private func newOwn(_ count: Int) -> [Word] {
        (0..<count).map { word("n\($0)", age: Double(1000 - $0)) }
    }

    private func reviewNames(_ words: [Word]) -> [String] {
        words.map(\.polish).filter { $0.hasPrefix("r") }
    }

    func testTodayBatchIsTenWithReviewsFirstPendingFirst() {
        let reviews = dueReviews()
        let store = store()
        try? store.record(wordID: reviews[13].persistentModelID, grade: .again, now: now)
        let result = plan(.today, store: store, words: reviews + newOwn(5), goal: 20)
        XCTAssertEqual(result.words.count, 10)
        XCTAssertEqual(reviewNames(result.words).count, 10, "goal 20 pins 10 review slots: they fill the batch")
        XCTAssertTrue(result.words.contains { $0.polish == "r13" }, "pending first, although least overdue")
        XCTAssertEqual(result.words.first?.polish, "r13")
        XCTAssertEqual(Array(reviewNames(result.words).dropFirst()), ["r0", "r1", "r2", "r3", "r4", "r5", "r6", "r7", "r8"],
                       "then the most overdue")
        XCTAssertTrue(result.intros.isEmpty)
    }

    func testTodayServesOnlyTheOpenReviewSlots() {
        let result = plan(.today, store: store(), words: dueReviews() + newOwn(5), goal: 5)
        XCTAssertEqual(reviewNames(result.words), ["r0", "r1"], "goal 5 pins 2 review slots")
        XCTAssertEqual(result.words.count + result.intros.count, 5, "the plan is 5 words: 2 reviews + 3 new")
        XCTAssertEqual(result.intros.count, 1, "3 new slots: the odd one is own, so 1 catalog + 2 own")
    }

    func testDayQuotaIsHalfOfTheNewSlotsNotOfTheGoal() {
        // Goal 10, 4 due: 6 new slots, 3 catalog + 3 own over the day.
        let words = dueReviews(4) + newOwn(10)
        let supply = entries(20)
        let current = store().dayStatus(goalMinutes: 10, workspaceID: nil, workspaceWords: words, includesCatalog: true,
                                        catalogEntries: { Array(supply.prefix($0)) }, now: now)
        XCTAssertEqual(current.split, .init(reviews: 4, newWords: 6))
        XCTAssertEqual(current.plan.quota, .init(own: 3, catalog: 3))
        XCTAssertEqual(current.plan.intros.count, 3)
    }

    func testTodayBatchFillsFreeSlotsWithPlannedNewWordsFiftyFifty() {
        let reviews = dueReviews(4)
        // Goal 10: 4 reviews + 6 new slots (the spare of the review side goes to new words). The per-day 50/50
        // quota comes from the 6 new slots: 3 catalog intros + 3 own words.
        let result = plan(.today, store: store(), words: reviews + newOwn(10), goal: 10, available: 20)
        XCTAssertEqual(reviewNames(result.words).count, 4)
        XCTAssertEqual(result.words.count - 4, 3)
        XCTAssertEqual(result.intros.count, 3)
        XCTAssertEqual(result.words.count + result.intros.count, 10)
    }

    func testTodayLastPlanBatchInFolderScopeIsToppedUpWithExtras() throws {
        let (store, introduced) = try storeWithIntroduced(2)
        let words = introduced + newOwn(8)
        let calls = Calls()
        let result = plan(.today, store: store, words: words, includesCatalog: false, calls: calls)
        XCTAssertEqual(result.words.count, 8, "the plan has 3 words; the 5 extras fill the batch in a folder scope")
        XCTAssertTrue(result.intros.isEmpty)
    }

    func testTodayInFolderScopeAfterThePlanServesOnlyFolderNewWords() throws {
        let (store, introduced) = try storeWithIntroduced(5)
        let folder = newOwn(3)
        let outside = newOwn(4)
        let calls = Calls()
        let result = plan(.today, store: store, words: introduced + folder + outside, scope: folder,
                          includesCatalog: false, calls: calls)
        XCTAssertEqual(Set(result.words.map(\.persistentModelID)), Set(folder.map(\.persistentModelID)))
        XCTAssertTrue(result.intros.isEmpty, "no catalog intro even though the catalog has entries")
        XCTAssertTrue(calls.values.isEmpty)
        XCTAssertFalse(result.isFreePractice)
    }

    func testTodayInFolderScopePlanBatchHasNoIntrosAndIsCapped() {
        let words = dueReviews(12)
        let calls = Calls()
        let result = plan(.today, store: store(), words: words, includesCatalog: false, goal: 10, calls: calls)
        XCTAssertEqual(result.words.count, 10)
        XCTAssertTrue(result.intros.isEmpty)
        XCTAssertTrue(calls.values.isEmpty)
    }

    /// Goal 30 with a catalog: the plan is 30 words, 7 due reviews + 23 new (15 catalog, 8 own).
    func testFullDayOfBatchesCoversThePlanFiftyFifty() throws {
        let store = store()
        let reviews = dueReviews(7)
        var words = reviews + (0..<20).map { word("o\($0)", age: Double(1000 - $0)) }
        let supply = entries(40)
        let initial = store.dayStatus(goalMinutes: 30, workspaceID: nil, workspaceWords: words, includesCatalog: true,
                                      catalogEntries: { Array(supply.prefix($0)) }, now: now)
        XCTAssertEqual(initial.progress, .init(completed: 0, remaining: 30), "7 reviews + 23 new")
        var seen: [String] = []
        var sizes: [(reviews: Int, catalog: Int, own: Int)] = []
        let reviewIDs = Set(reviews.map(\.persistentModelID))
        for _ in 0..<10 {
            let created = Set(words.compactMap(\.catalogEntryID))
            let available = supply.filter { !created.contains($0.id) }
            let status = store.dayStatus(goalMinutes: 30, workspaceID: nil, workspaceWords: words, includesCatalog: true,
                                         catalogEntries: { Array(available.prefix($0)) }, now: now)
            if status.progress.remaining == 0 { break }
            let batch = store.sessionPlan(.today, workspaceID: nil, workspaceWords: words, scopeWords: words, includesCatalog: true,
                                          goalMinutes: 30, catalogEntries: { _, limit in Array(available.prefix(limit)) },
                                          setWords: { _ in [] }, now: now)
            if batch.isFreePractice || (batch.words.isEmpty && batch.intros.isEmpty) { break }
            XCTAssertLessThanOrEqual(batch.words.count + batch.intros.count, 10)
            for entry in batch.intros { words.append(word(entry.term, entryID: entry.id)) }
            let graded = batch.words + words.suffix(batch.intros.count)
            sizes.append((reviews: batch.words.filter { reviewIDs.contains($0.persistentModelID) }.count,
                          catalog: graded.filter { $0.catalogEntryID != nil }.count,
                          own: graded.filter { $0.catalogEntryID == nil && !reviewIDs.contains($0.persistentModelID) }.count))
            for word in graded {
                try store.review(.good, to: word, context: container.mainContext, now: now)
                seen.append(word.polish)
            }
        }
        XCTAssertEqual(sizes.map(\.reviews), [7, 0, 0])
        XCTAssertEqual(sizes.map(\.catalog), [1, 5, 5], "the 23 new slots: 11 catalog (floor) + 12 own")
        XCTAssertEqual(sizes.map(\.own), [2, 5, 5])
        XCTAssertEqual(Set(seen).count, 30)
        XCTAssertEqual(words.filter { $0.catalogEntryID != nil }.count, 11)
        let status = store.dayStatus(goalMinutes: 30, workspaceID: nil, workspaceWords: words, includesCatalog: true,
                                     catalogEntries: { _ in [] }, now: now)
        XCTAssertEqual(status.progress, .init(completed: 30, remaining: 0))
        let after = store.batchKind(scopeWords: words, workspaceWords: words,
                                    scopePlan: DailyStudyStore.scopePlan(status.plan, includesCatalog: true),
                                    slots: status.slots, includesCatalog: true,
                                    catalogEntries: { _ in [] }, now: now)
        XCTAssertEqual(after, .extra, "12 own extras are left")
    }

    func testAfterThePlanExtraWordsLeaveTheBarFull() throws {
        let (store, introduced) = try storeWithIntroduced(5)
        let extra = (0..<8).map { word("x\($0)", age: Double(1000 - $0)) }
        let all = introduced + extra
        let before = store.dayStatus(goalMinutes: 5, workspaceID: nil, workspaceWords: all, includesCatalog: false,
                                     catalogEntries: { _ in [] }, now: now).progress
        XCTAssertEqual(before, .init(completed: 5, remaining: 0))
        let batch = plan(.today, store: store, words: all, includesCatalog: false)
        XCTAssertEqual(batch.words.count, 8)
        for word in batch.words.prefix(3) { try store.review(.good, to: word, context: container.mainContext, now: now) }
        let after = store.dayStatus(goalMinutes: 5, workspaceID: nil, workspaceWords: all, includesCatalog: false,
                                    catalogEntries: { _ in [] }, now: now).progress
        XCTAssertEqual(after, .init(completed: 5, remaining: 0), "off-plan words never move N or M")
        XCTAssertTrue(after.isDone)
        XCTAssertEqual(after.fraction, 1)
    }

    // MARK: Session order (A1)

    private func serve(_ store: DailyStudyStore, words: [Word], scope: [Word]? = nil, goal: Int = 10,
                       includesCatalog: Bool = false, available: Int = 0) -> DailyStudyStore.SessionPlan {
        plan(.today, store: store, words: words, scope: scope, includesCatalog: includesCatalog, goal: goal,
             available: available)
    }

    func testSessionOrderPlanReviewsPlanNewOffPlanThenLearnMore() throws {
        let store = store()
        let words = dueReviews(25) + newOwn(15)
        var kinds: [DailyPlan.BatchKind] = []
        var sizes: [Int] = []
        var newInBatch: [Int] = []
        for _ in 0..<6 {
            let current = store.dayStatus(goalMinutes: 10, workspaceID: nil, workspaceWords: words, includesCatalog: false,
                                          catalogEntries: { _ in [] }, now: now)
            kinds.append(store.batchKind(scopeWords: words, workspaceWords: words, scopePlan: current.plan,
                                         slots: current.slots, includesCatalog: false,
                                         catalogEntries: { _ in [] }, now: now))
            let batch = plan(.today, store: store, words: words, includesCatalog: false, goal: 10)
            sizes.append(batch.words.count)
            newInBatch.append(batch.words.filter(DailyPlan.isNew).count)
            for word in batch.words { try store.review(.good, to: word, context: container.mainContext, now: now) }
            if kinds.count == 1 {
                XCTAssertEqual(store.dayStatus(goalMinutes: 10, workspaceID: nil, workspaceWords: words, includesCatalog: false,
                                               catalogEntries: { _ in [] }, now: now).progress,
                               .init(completed: 10, remaining: 0), "the plan is 5 reviews + 5 new")
            }
        }
        XCTAssertEqual(kinds, [.plan, .offPlan, .offPlan, .extra, .none, .none])
        XCTAssertEqual(sizes, [10, 10, 10, 10, 40, 40], "the last ones are free practice over every word (the view takes 10)")
        XCTAssertEqual(newInBatch, [5, 0, 0, 10, 0, 0])
    }

    func testPendingNotDueReviewWithFullSlotsIsOffPlanAndServed() throws {
        let store = store()
        let id = UUID()
        let due = dueReviews(2)
        let notDue = word("far", interval: 30)
        let words = due + [notDue]
        try store.ensureDayPlan(workspaceID: id, goalMinutes: 5, workspaceWords: words, includesCatalog: false,
                                catalogEntries: { _ in [] }, now: now)
        for review in due { try store.review(.good, to: review, context: container.mainContext, now: now) }
        try store.review(.again, to: notDue, context: container.mainContext, now: now)
        let current = store.dayStatus(goalMinutes: 5, workspaceID: id, workspaceWords: words, includesCatalog: false,
                                      catalogEntries: { _ in [] }, now: now)
        XCTAssertEqual(current.progress, .init(completed: 2, remaining: 0))
        let kind = store.batchKind(scopeWords: words, workspaceWords: words, scopePlan: current.plan,
                                   slots: current.slots, includesCatalog: false, catalogEntries: { _ in [] }, now: now)
        XCTAssertEqual(kind, .offPlan)
        let batch = plan(.today, store: store, words: words, includesCatalog: false, goal: 5, workspaceID: id)
        XCTAssertEqual(batch.words.map(\.persistentModelID), [notDue.persistentModelID],
                       "the hero and the session come from the same batch")
    }

    func testOffPlanExcludesNeverReviewedWords() throws {
        let (store, introduced) = try storeWithIntroduced(5)
        let extra = newOwn(3)
        let all = introduced + extra
        let id = UUID()
        func kind() -> DailyPlan.BatchKind {
            let current = store.dayStatus(goalMinutes: 5, workspaceID: id, workspaceWords: all,
                                          includesCatalog: false, catalogEntries: { _ in [] }, now: now)
            return store.batchKind(scopeWords: all, workspaceWords: all, scopePlan: current.plan,
                                   slots: current.slots, includesCatalog: false,
                                   catalogEntries: { _ in [] }, now: now)
        }
        XCTAssertEqual(kind(), .extra, "never-reviewed words beyond a full plan are Learn more, not off-plan")
        try store.record(wordID: extra[0].persistentModelID, grade: .again, now: now)
        XCTAssertEqual(kind(), .offPlan, "a pending never-reviewed word is served as off-plan")
    }

    func testPendingNewWordDoesNotOpenASecondNewSlot() throws {
        let store = store()
        let words = newOwn(8)
        try store.review(.again, to: words[7], context: container.mainContext, now: now)
        let current = store.dayStatus(goalMinutes: 5, workspaceID: nil, workspaceWords: words, includesCatalog: false,
                                      catalogEntries: { _ in [] }, now: now)
        XCTAssertEqual(current.plan.planned, 4, "5 new slots minus the introduced (pending) word")
        let batch = serve(store, words: words, goal: 5)
        XCTAssertEqual(batch.words.count, 8, "the pending word plus the 4 open slots, topped up with the other 3 (folder scope)")
        XCTAssertEqual(batch.words.first?.persistentModelID, words[7].persistentModelID)
    }

    func testReviewAndOtherSessionsStayUncapped() {
        let words = dueReviews(8) + newOwn(6)
        XCTAssertEqual(reviewNames(plan(.review, store: store(), words: words).words).count, 8)
        XCTAssertEqual(plan(.set(food), store: store(), words: words, setWords: dueReviews(8)).words.count, 8)
        let hard = word("hard")
        hard.repetitions = 1
        hard.lapseCount = 7
        hard.easeFactor = 1.3
        XCTAssertEqual(plan(.hardWords, store: store(), words: [hard] + dueReviews(8)).words, [hard])
        let backlog = dueReviews(14)
        XCTAssertEqual(plan(.review, store: store(), words: backlog).words.count, 14, ".review is uncapped")
    }

    func testTodayWithoutAGoalStillCapsTheBatchAtTen() {
        let reviews = (0..<15).map { word("r\($0)", interval: 30, age: Double(500 - $0),
                                          due: now.addingTimeInterval(-Double(15 - $0) * 86_400)) }
        let today = plan(.today, store: store(), words: reviews, goal: nil)
        XCTAssertEqual(today.words.count, 10)
        XCTAssertEqual(today.words.first?.polish, "r0", "the most overdue first")
        XCTAssertEqual(plan(.review, store: store(), words: reviews, goal: nil).words.count, 15, ".review stays uncapped")
    }

    func testTodayFreePracticeMatchesReview() {
        let learned = [word("a", interval: 30), word("b", interval: 30)]
        let today = plan(.today, store: store(), words: learned, available: 0)
        let review = plan(.review, store: store(), words: learned, available: 0)
        XCTAssertTrue(today.isFreePractice)
        XCTAssertEqual(today.words, review.words)
        XCTAssertEqual(today.intros.count, review.intros.count)
    }

    func testProgressStillCountsEveryDueReview() {
        let words = dueReviews(8) + newOwn(6)
        XCTAssertEqual(store().progress(for: words, plannedNewWords: 5, now: now).remaining, 8 + 5)
    }

    // MARK: setAction

    func testSetActionIsLearnWhenEntriesAreAvailable() {
        XCTAssertEqual(store().setAction(setWords: [], availableEntries: 2, now: now), .learn)
    }

    func testSetActionCountsDueAndNeverGradedWords() {
        let due = word("a", entryID: "a", interval: 30, due: now.addingTimeInterval(-86_400))
        let pending = word("b", entryID: "b")
        let later = word("c", entryID: "c", interval: 30)
        XCTAssertEqual(store().setAction(setWords: [due, pending, later], availableEntries: 0, now: now), .review(2))
    }

    func testSetActionIsDoneWhenNothingIsLeft() {
        XCTAssertEqual(store().setAction(setWords: [word("c", entryID: "c", interval: 30)], availableEntries: 0,
                                         now: now), .done)
    }
}

final class FlashcardSessionTests: XCTestCase {
    func testReplacementSetIsTheKeyOnlyForASetSession() {
        let key = CatalogSetKey(level: .a1, topic: .home)
        XCTAssertEqual(FlashcardSession.set(key).replacementSet, key)
        XCTAssertNil(FlashcardSession.review.replacementSet)
        XCTAssertNil(FlashcardSession.today.replacementSet)
        XCTAssertNil(FlashcardSession.hardWords.replacementSet)
    }
}
