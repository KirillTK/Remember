import XCTest
import SwiftData
@testable import Remember

@MainActor
final class DailyStudyPlanTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private var now: Date { date(10, 13) }

    @MainActor
    private struct World {
        let container: ModelContainer
        let store: DailyStudyStore
        var words: [Word] = []
        var context: ModelContext { container.mainContext }
    }

    private func makeWorld(now: Date) throws -> World {
        let container = try ModelContainer(for: AppSchema.schema,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let store = DailyStudyStore(repository: InMemoryDailyActivityRepository(), calendar: calendar, now: now)
        return World(container: container, store: store)
    }

    @discardableResult
    private func addNew(_ count: Int, to world: inout World, prefix: String = "n") -> [Word] {
        let added = (0..<count).map { index in
            Word(russian: "\(prefix)\(index)", polish: "\(prefix)\(index)", side: .term,
                 createdAt: now.addingTimeInterval(-Double(index + 1) * 3600))
        }
        added.forEach(world.context.insert)
        try? world.context.save() // permanent persistent IDs, as in the app
        world.words += added
        return added
    }

    @discardableResult
    private func addReviews(_ count: Int, due: Date, to world: inout World, prefix: String = "r") -> [Word] {
        let added = (0..<count).map { index in
            let word = Word(russian: "\(prefix)\(index)", polish: "\(prefix)\(index)", side: .term,
                            createdAt: now.addingTimeInterval(-Double(index + 1) * 86_400))
            word.repetitions = 2
            word.intervalDays = 3
            word.lastReviewGradeRawValue = ReviewGrade.good.rawValue
            word.dueDate = due
            return word
        }
        added.forEach(world.context.insert)
        try? world.context.save()
        world.words += added
        return added
    }

    private func planned(_ world: World, goal: Int? = 5, at date: Date? = nil) -> Int? {
        world.store.plannedNewWordCount(goalMinutes: goal, words: world.words, now: date ?? now)
    }

    // MARK: Plan queue

    func testNoPlanKeepsTodaysBehaviour() throws {
        var world = try makeWorld(now: now)
        addNew(8, to: &world)
        XCTAssertNil(planned(world, goal: nil))
        XCTAssertEqual(world.store.reviewWords(for: world.words, now: now).count, 8)
        XCTAssertEqual(world.store.progress(for: world.words, now: now), .init(completed: 0, remaining: 8))
        XCTAssertEqual(world.store.reviewWords(for: world.words, plannedNewWords: nil, now: now).count, 8)
    }

    func testGoalFiveWithEightNewWordsAndTwoReviewsQueuesTwoReviewsAndTheFiveOldest() throws {
        var world = try makeWorld(now: now)
        let new = addNew(8, to: &world)
        let reviews = addReviews(2, due: now.addingTimeInterval(-3600), to: &world)
        let count = planned(world)
        XCTAssertEqual(count, 5)
        let queue = world.store.reviewWords(for: world.words, plannedNewWords: count, now: now)
        XCTAssertEqual(Set(queue.map(\.persistentModelID)),
                       Set((reviews + new.suffix(5)).map(\.persistentModelID)), "the 5 oldest new words")
        XCTAssertEqual(Array(queue.prefix(2)).map(\.persistentModelID).sorted { "\($0)" < "\($1)" },
                       reviews.map(\.persistentModelID).sorted { "\($0)" < "\($1)" }, "reviews first")
        XCTAssertEqual(world.store.progress(for: world.words, plannedNewWords: count, now: now).remaining, 7)
    }

    func testIntroducedWordsReduceThePlannedCountAndAgainStaysPendingAndIntroduced() throws {
        var world = try makeWorld(now: now)
        let new = addNew(8, to: &world)
        for word in new.suffix(3) { try world.store.review(.good, to: word, context: world.context, now: now) }
        XCTAssertEqual(planned(world), 2)
        try world.store.review(.again, to: new[4], context: world.context, now: now)
        XCTAssertEqual(planned(world), 1, "an Again on a new word still introduces it")
        let queue = world.store.reviewWords(for: world.words, plannedNewWords: planned(world), now: now)
        XCTAssertTrue(queue.contains { $0.persistentModelID == new[4].persistentModelID }, "it stays pending in the queue")
    }

    // MARK: No backlog rule

    func testReviewLoadNeverChangesThePlannedNewWords() throws {
        var world = try makeWorld(now: now)
        addNew(4, to: &world)
        let reviews = addReviews(16, due: now.addingTimeInterval(-3600), to: &world)
        XCTAssertEqual(planned(world), 5, "16 due reviews at goal 5 no longer empty the new words")
        try world.store.review(.good, to: reviews[0], context: world.context, now: now)
        XCTAssertEqual(planned(world), 5)
    }

    func testPlannedCountReadsOnlyTheGivenWorkspaceWords() throws {
        var a = try makeWorld(now: now)
        let newA = addNew(3, to: &a)
        let b = Array(addNew(3, to: &a, prefix: "b"))
        try a.store.review(.good, to: newA[0], context: a.context, now: now)
        XCTAssertEqual(a.store.plannedNewWordCount(goalMinutes: 5, words: newA, now: now), 4)
        XCTAssertEqual(a.store.plannedNewWordCount(goalMinutes: 5, words: b, now: now), 5, "other workspace unchanged")
    }

    // MARK: Today batches after the plan

    private func kind(_ world: World) -> DailyPlan.BatchKind {
        let status = world.store.dayStatus(goalMinutes: 5, workspaceID: nil, workspaceWords: world.words, includesCatalog: false,
                                           catalogEntries: { _ in [] }, now: now)
        return world.store.batchKind(scopeWords: world.words, workspaceWords: world.words, scopePlan: status.plan,
                                     slots: status.slots, includesCatalog: false, catalogEntries: { _ in [] },
                                     now: now)
    }

    private func todayBatch(_ world: World, includesCatalog: Bool = false) -> DailyStudyStore.SessionPlan {
        world.store.sessionPlan(.today, workspaceID: nil, workspaceWords: world.words, scopeWords: world.words,
                                includesCatalog: includesCatalog, goalMinutes: 5,
                                catalogEntries: { _, _ in [] }, setWords: { _ in [] }, now: now)
    }

    func testTodayAfterThePlanServesFurtherNewWordsOldestFirstInATenBatch() throws {
        var world = try makeWorld(now: now)
        let new = addNew(16, to: &world)
        for word in new.suffix(5) { try world.store.review(.good, to: word, context: world.context, now: now) }
        let count = planned(world)
        XCTAssertEqual(count, 0)
        XCTAssertTrue(world.store.reviewWords(for: world.words, plannedNewWords: count, now: now).isEmpty)
        XCTAssertEqual(kind(world), .extra)
        let batch = todayBatch(world)
        XCTAssertFalse(batch.isFreePractice)
        XCTAssertEqual(batch.words.map(\.persistentModelID), new[1..<11].reversed().map(\.persistentModelID),
                       "the ten oldest of the 11 left")
        // Answering the extras does not reopen the plan.
        for word in batch.words { try world.store.review(.good, to: word, context: world.context, now: now) }
        XCTAssertEqual(planned(world), 0)
    }

    func testFolderPlanBatchIsToppedUpWithNewWordsAndThenTheRestIsServed() throws {
        var world = try makeWorld(now: now)
        let new = addNew(8, to: &world)
        let first = todayBatch(world)
        XCTAssertEqual(first.words.count, 8, "the plan's 5 oldest, topped up with the other 3 in a folder scope")
        XCTAssertEqual(first.words.map(\.persistentModelID), new.reversed().map(\.persistentModelID), "oldest first")
        for word in first.words { try world.store.review(.good, to: word, context: world.context, now: now) }
        XCTAssertNotEqual(kind(world), .extra)
    }

    private func goalTenBatch(_ world: World, includesCatalog: Bool) -> DailyStudyStore.SessionPlan {
        world.store.sessionPlan(.today, workspaceID: nil, workspaceWords: world.words, scopeWords: world.words,
                                includesCatalog: includesCatalog, goalMinutes: 10,
                                catalogEntries: { _, _ in [] }, setWords: { _ in [] }, now: now)
    }

    func testFolderPlanBatchTopsUpWithNewWordsWhenTheQuotaIsUsedUpButWorkspaceScopeDoesNot() throws {
        var world = try makeWorld(now: now)
        let introduced = addNew(5, to: &world, prefix: "i")
        let reviews = addReviews(5, due: now.addingTimeInterval(-3600), to: &world)
        let new = addNew(3, to: &world, prefix: "x")
        _ = goalTenBatch(world, includesCatalog: false) // pins the slots
        for word in introduced { try world.store.review(.good, to: word, context: world.context, now: now) }

        let folder = goalTenBatch(world, includesCatalog: false)
        XCTAssertEqual(folder.words.count, 8)
        XCTAssertEqual(Set(folder.words.prefix(5).map(\.persistentModelID)), Set(reviews.map(\.persistentModelID)))
        XCTAssertEqual(folder.words.suffix(3).map(\.persistentModelID), new.map(\.persistentModelID).reversed())
        let workspace = goalTenBatch(world, includesCatalog: true)
        XCTAssertTrue(workspace.words.allSatisfy { w in !new.contains { $0.persistentModelID == w.persistentModelID } },
                      "the whole-workspace quota still applies")
    }

    func testFolderPlanBatchOfTenReviewsIsNotToppedUp() throws {
        var world = try makeWorld(now: now)
        addReviews(10, due: now.addingTimeInterval(-3600), to: &world)
        addNew(3, to: &world)
        let batch = world.store.sessionPlan(.today, workspaceID: nil, workspaceWords: world.words,
                                            scopeWords: world.words, includesCatalog: false, goalMinutes: 30,
                                            catalogEntries: { _, _ in [] }, setWords: { _ in [] }, now: now)
        XCTAssertEqual(batch.words.count, 10)
        XCTAssertTrue(batch.words.allSatisfy { $0.repetitions > 0 })
    }

    // MARK: Plan split

    private func assertSplit(_ world: World, words: [Word]? = nil, plannedNewWords: Int?, at date: Date? = nil,
                             reviews: Int, newWords: Int, file: StaticString = #filePath, line: UInt = #line) {
        let words = words ?? world.words
        let at = date ?? now
        let split = world.store.planSplit(for: words, plannedNewWords: plannedNewWords, now: at)
        let progress = world.store.progress(for: words, plannedNewWords: plannedNewWords, now: at)
        XCTAssertEqual(split, .init(reviews: reviews, newWords: newWords), file: file, line: line)
        XCTAssertEqual(split.total, progress.total, "the split adds up to the progress total", file: file, line: line)
    }

    func testSplitCountsDueReviewsAndPlannedNewWords() throws {
        var world = try makeWorld(now: now)
        addNew(8, to: &world)
        addReviews(2, due: now.addingTimeInterval(-3600), to: &world)
        assertSplit(world, plannedNewWords: planned(world), reviews: 2, newWords: 5)
    }

    func testSplitKeepsIntroducedWordsNewAfterGoodAndAgain() throws {
        var world = try makeWorld(now: now)
        let new = addNew(8, to: &world)
        let reviews = addReviews(2, due: now.addingTimeInterval(-3600), to: &world)
        try world.store.review(.good, to: reviews[0], context: world.context, now: now)
        try world.store.review(.good, to: new[7], context: world.context, now: now)
        try world.store.review(.good, to: new[6], context: world.context, now: now)
        try world.store.review(.again, to: new[5], context: world.context, now: now)
        assertSplit(world, plannedNewWords: planned(world), reviews: 2, newWords: 5)
    }

    func testSplitWithoutPlanCountsEveryDueNewWord() throws {
        var world = try makeWorld(now: now)
        addNew(4, to: &world)
        addReviews(1, due: now.addingTimeInterval(-3600), to: &world)
        assertSplit(world, plannedNewWords: nil, reviews: 1, newWords: 4)
    }

    func testSplitIsTheReviewAndNewSlots() throws {
        var world = try makeWorld(now: now)
        addNew(4, to: &world)
        addReviews(16, due: now.addingTimeInterval(-3600), to: &world)
        let status = world.store.dayStatus(goalMinutes: 5, workspaceID: nil, workspaceWords: world.words, includesCatalog: false,
                                           catalogEntries: { _ in [] }, now: now)
        XCTAssertEqual(status.split, .init(reviews: 2, newWords: 3), "(reviewSlots, newSlots): half each at goal 5")
        XCTAssertEqual(status.split.total, status.progress.total)
    }

    func testSplitCountsFreePracticeOfANotDueWordAsAReview() throws {
        var world = try makeWorld(now: now)
        addReviews(1, due: now.addingTimeInterval(-3600), to: &world)
        let later = addReviews(1, due: now.addingTimeInterval(5 * 86_400), to: &world, prefix: "later")[0]
        assertSplit(world, plannedNewWords: nil, reviews: 1, newWords: 0)
        try world.store.review(.good, to: later, context: world.context, now: now)
        assertSplit(world, plannedNewWords: nil, reviews: 2, newWords: 0)
    }

    func testSplitFollowsTheFolderScopeAndResetsNextDay() throws {
        var world = try makeWorld(now: now)
        let new = addNew(3, to: &world)
        let reviews = addReviews(2, due: now.addingTimeInterval(-3600), to: &world)
        try world.store.review(.again, to: new[0], context: world.context, now: now)
        assertSplit(world, plannedNewWords: nil, reviews: 2, newWords: 3)
        let subset = [new[0], new[1], reviews[0]]
        assertSplit(world, words: subset, plannedNewWords: nil, reviews: 1, newWords: 2)
        // The next day yesterday's introduced word is a plain (due) review again.
        assertSplit(world, plannedNewWords: nil, at: date(11, 9), reviews: 3, newWords: 2)
    }

    func testSplitOfNoWordsIsZero() throws {
        let world = try makeWorld(now: now)
        assertSplit(world, plannedNewWords: planned(world), reviews: 0, newWords: 0)
    }

    func testSummaryIsDoneOnlyWithCompletedAndNothingRemaining() {
        XCTAssertFalse(DailyStudyStore.Summary(completed: 0, remaining: 0).isDone)
        XCTAssertTrue(DailyStudyStore.Summary(completed: 1, remaining: 0).isDone)
        XCTAssertFalse(DailyStudyStore.Summary(completed: 1, remaining: 1).isDone)
    }

    // MARK: Day boundary and storage

    func testIntroducedAndDueAnsweredWordsResetTheNextDay() throws {
        var world = try makeWorld(now: now)
        let new = addNew(6, to: &world)
        try world.store.review(.good, to: new[0], context: world.context, now: now)
        XCTAssertEqual(planned(world), 4)
        XCTAssertEqual(planned(world, at: date(11, 9)), 5)
    }

    func testLegacyActivityJSONWithoutPlanFieldsDecodes() throws {
        struct Legacy: Codable { let day: Date; let completedIDs: [PersistentIdentifier]; let pendingIDs: [PersistentIdentifier] }
        var world = try makeWorld(now: now)
        let word = addNew(1, to: &world)[0]
        let data = try JSONEncoder().encode(Legacy(day: now, completedIDs: [word.persistentModelID], pendingIDs: []))
        let activity = try JSONDecoder().decode(DailyActivity.self, from: data)
        XCTAssertNil(activity.introducedIDs)
        XCTAssertNil(activity.dueTodayAnsweredIDs)
        let encoded = try JSONEncoder().encode(DailyActivity(day: now))
        let text = String(decoding: encoded, as: UTF8.self)
        XCTAssertFalse(text.contains("introducedIDs"))
        XCTAssertFalse(text.contains("dueTodayAnsweredIDs"))
    }
}
