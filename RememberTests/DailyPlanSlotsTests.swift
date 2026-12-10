import SwiftData
import XCTest
@testable import Remember

/// The slot-based daily plan (A1/U7): slots are pinned once per day and workspace by `ensureDayPlan`,
/// progress fills slots, and off-plan work never moves the bar.
@MainActor
final class DailyPlanSlotsTests: XCTestCase {
    private let workspace = UUID()
    private let otherWorkspace = UUID()
    private var container: ModelContainer!
    private var repository: InMemoryDailyActivityRepository!
    private var store: DailyStudyStore!
    private var words: [Word] = []

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }

    private var now: Date { date(10, 9) }

    override func setUpWithError() throws {
        container = try ModelContainer(for: AppSchema.schema,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try makeStore(now: now)
        words = []
    }

    private func makeStore(now: Date) throws {
        repository = InMemoryDailyActivityRepository()
        store = DailyStudyStore(repository: repository, calendar: calendar, now: now)
    }

    @discardableResult
    private func addNew(_ count: Int, prefix: String = "n") -> [Word] {
        let added = (0..<count).map { index in
            Word(russian: "\(prefix)\(index)", polish: "\(prefix)\(index)", side: .term,
                 createdAt: now.addingTimeInterval(-Double(index + 1) * 3600))
        }
        added.forEach(container.mainContext.insert)
        try? container.mainContext.save()
        words += added
        return added
    }

    @discardableResult
    private func addReviews(_ count: Int, due: Date? = nil, prefix: String = "r") -> [Word] {
        let added = (0..<count).map { index in
            let word = Word(russian: "\(prefix)\(index)", polish: "\(prefix)\(index)", side: .term,
                            createdAt: now.addingTimeInterval(-Double(index + 1) * 86_400))
            word.repetitions = 2
            word.intervalDays = 3
            word.lastReviewGradeRawValue = ReviewGrade.good.rawValue
            word.dueDate = due ?? now.addingTimeInterval(-3600 - Double(index))
            return word
        }
        added.forEach(container.mainContext.insert)
        try? container.mainContext.save()
        words += added
        return added
    }

    private func status(goal: Int? = 5, _ list: [Word]? = nil, id: UUID? = nil, at: Date? = nil)
        -> DailyStudyStore.DayStatus {
        store.dayStatus(goalMinutes: goal, workspaceID: id ?? workspace, workspaceWords: list ?? words,
                        includesCatalog: false, catalogEntries: { _ in [] }, now: at ?? now)
    }

    private func ensure(goal: Int? = 5, _ list: [Word]? = nil, id: UUID? = nil, at: Date? = nil) throws {
        try store.ensureDayPlan(workspaceID: id ?? workspace, goalMinutes: goal, workspaceWords: list ?? words,
                                includesCatalog: false, catalogEntries: { _ in [] }, now: at ?? now)
    }

    private func good(_ word: Word, at: Date? = nil) throws {
        try store.review(.good, to: word, context: container.mainContext, now: at ?? now)
    }

    private func shown(_ status: DailyStudyStore.DayStatus) -> [Int] {
        [status.progress.completed, status.progress.total]
    }

    private func batchKind(_ list: [Word]? = nil, at: Date? = nil) -> DailyPlan.BatchKind {
        let all = list ?? words
        let current = status(all, at: at)
        return store.batchKind(scopeWords: all, workspaceWords: all, scopePlan: current.plan, slots: current.slots,
                               includesCatalog: false, catalogEntries: { _ in [] }, now: at ?? now)
    }

    // MARK: Pinning

    func testSlotExamplesFromTheUser() throws {
        func split(_ goal: Int, due: Int, new: Int) -> (shown: [Int], split: DailyStudyStore.PlanSplit) {
            words = []
            addNew(new)
            addReviews(due)
            let current = status(goal: goal)
            return (shown(current), current.split)
        }
        var example = split(10, due: 40, new: 12)
        XCTAssertEqual(example.shown, [0, 10], "N = 10, 40 due: half each")
        XCTAssertEqual(example.split, .init(reviews: 5, newWords: 5))
        example = split(10, due: 2, new: 12)
        XCTAssertEqual(example.split, .init(reviews: 2, newWords: 8), "2 due: the spare goes to new words")
        XCTAssertEqual(example.shown, [0, 10])
        example = split(10, due: 0, new: 12)
        XCTAssertEqual(example.split, .init(reviews: 0, newWords: 10))
        example = split(10, due: 40, new: 0)
        XCTAssertEqual(example.split, .init(reviews: 10, newWords: 0), "no new words: 10 reviews")
        example = split(5, due: 40, new: 12)
        XCTAssertEqual(example.split, .init(reviews: 2, newWords: 3), "N = 5: the odd slot is new")
        example = split(30, due: 80, new: 40)
        XCTAssertEqual(example.shown, [0, 30], "30 min is 30 words in total")
        XCTAssertEqual(example.split, .init(reviews: 15, newWords: 15))
    }

    // MARK: Progress rules

    func testOffPlanAnswersDoNotMoveTheBar() throws {
        let reviews = addReviews(7)
        let new = addNew(6)
        let learned = addReviews(1, due: now.addingTimeInterval(30 * 86_400), prefix: "far")
        try ensure()
        XCTAssertEqual(shown(status()), [0, 5], "2 review + 3 new slots")
        for word in reviews.prefix(2) { try good(word) }
        for word in new.prefix(3) { try good(word) }
        XCTAssertEqual(shown(status()), [5, 5])
        try good(reviews[2])
        XCTAssertEqual(shown(status()), [5, 5], "an off-plan due review")
        try good(new[3])
        XCTAssertEqual(shown(status()), [5, 5], "a Learn more word")
        try good(learned[0])
        XCTAssertEqual(shown(status()), [5, 5], "free practice")
    }

    func testQuizOnADueWordCountsAndOnANotDueWordDoesNot() throws {
        let due = addReviews(2)
        let notDue = addReviews(1, due: now.addingTimeInterval(5 * 86_400), prefix: "far")
        try ensure()
        XCTAssertEqual(shown(status()), [0, 2])
        try store.recordPracticeAnswer(word: due[0], answer: .choice(isCorrect: true), exercise: .quiz,
                                       context: container.mainContext, now: now)
        XCTAssertEqual(shown(status()), [1, 2])
        try store.recordPracticeAnswer(word: notDue[0], answer: .choice(isCorrect: true),
                                       exercise: .quiz, context: container.mainContext, now: now)
        XCTAssertEqual(shown(status()), [1, 2])
    }

    func testAgainMovesADoneWordBack() throws {
        let due = addReviews(2)
        try ensure()
        try good(due[0])
        XCTAssertEqual(shown(status()), [1, 2])
        try store.review(.again, to: due[0], context: container.mainContext, now: now)
        XCTAssertEqual(shown(status()), [0, 2])
        try good(due[0])
        XCTAssertEqual(shown(status()), [1, 2], "answered correctly again")
    }

    func testReinforcementDoesNotCount() throws {
        let due = addReviews(2)
        let new = addNew(1)
        try ensure()
        for word in [due[0], due[1], new[0]] {
            try store.recordPracticeAnswer(word: word, answer: .choice(isCorrect: true),
                                           exercise: .quiz, context: container.mainContext, affectsPlan: false, now: now)
        }
        XCTAssertEqual(shown(status()), [0, 3])
        try good(due[0])
        try store.recordPracticeAnswer(word: due[0], answer: .choice(isCorrect: false), exercise: .quiz,
                                       context: container.mainContext, affectsPlan: false, now: now)
        XCTAssertEqual(shown(status()), [1, 3], "a reinforcement miss does not reopen the slot")
    }

    func testGoalChangeRePinsAndKeepsDoneCounts() throws {
        let new = addNew(8)
        addReviews(3)
        try ensure(goal: 5)
        try good(new[0])
        try good(new[1])
        XCTAssertEqual(shown(status(goal: 5)), [2, 5], "2 review + 3 new slots")
        try ensure(goal: 10, at: date(10, 12))
        let slots = try XCTUnwrap(repository.stored?.slots?.first)
        XCTAssertEqual(slots.goalMinutes, 10)
        XCTAssertEqual(slots.pinnedAt, date(10, 12))
        XCTAssertEqual(shown(status(goal: 10, at: date(10, 12))), [2, 10], "3 reviews + 7 new, the 2 done are kept")
    }

    func testSlotsArePerWorkspace() throws {
        let mine = addNew(3)
        let theirs = addNew(5, prefix: "b")
        try ensure(mine, id: workspace)
        try ensure(theirs, id: otherWorkspace)
        XCTAssertEqual(repository.stored?.slots?.count, 2)
        XCTAssertEqual(shown(status(mine, id: workspace)), [0, 3])
        XCTAssertEqual(shown(status(theirs, id: otherWorkspace)), [0, 5])
        let saves = repository.prepareCount
        try ensure(mine, id: workspace)
        XCTAssertEqual(repository.prepareCount, saves, "switching back keeps the slots")
    }

    func testRolloverClearsSlots() throws {
        addNew(2)
        try ensure()
        XCTAssertNotNil(repository.stored?.slots)
        store.refresh(now: date(11, 9))
        XCTAssertNil(repository.stored)
        addReviews(4, due: date(11, 8), prefix: "tomorrow")
        try ensure(at: date(11, 9))
        XCTAssertEqual(repository.stored?.slots?.first?.reviewSlots, 3, "tomorrow's load: 2 + the spare of the short new side")
    }

    func testEnsureDayPlanRefreshesBeforeWriting() throws {
        let new = addNew(3)
        try ensure(at: date(9, 9))
        try good(new[0], at: date(9, 10))
        try ensure(at: date(10, 9))
        let activity = try XCTUnwrap(repository.stored)
        XCTAssertTrue(calendar.isDate(activity.day, inSameDayAs: date(10, 9)))
        XCTAssertTrue(activity.completedIDs.isEmpty, "yesterday's sets are gone")
        XCTAssertEqual(activity.slots?.count, 1)
    }

    func testActivityWithoutSlotsDecodes() throws {
        struct Legacy: Codable {
            let day: Date
            let completedIDs: [PersistentIdentifier]
            let pendingIDs: [PersistentIdentifier]
        }
        let data = try JSONEncoder().encode(Legacy(day: now, completedIDs: [], pendingIDs: []))
        let legacy = try JSONDecoder().decode(DailyActivity.self, from: data)
        XCTAssertNil(legacy.slots)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(legacy), as: UTF8.self).contains("\"slots\""))
        var activity = DailyActivity(day: now)
        activity.slots = [DaySlots(workspaceID: workspace, goalMinutes: 10, reviewSlots: 4, newSlots: 6, pinnedAt: now)]
        let decoded = try JSONDecoder().decode(DailyActivity.self, from: try JSONEncoder().encode(activity))
        XCTAssertEqual(decoded.slots, activity.slots)
    }

    func testSlotsAboveTheGoalAreRePinned() throws {
        addReviews(12)
        addNew(12)
        var activity = DailyActivity(day: now)
        activity.slots = [DaySlots(workspaceID: workspace, goalMinutes: 10, reviewSlots: 10, newSlots: 10,
                                   pinnedAt: now)]
        repository.stored = activity
        store = DailyStudyStore(repository: repository, calendar: calendar, now: now)
        XCTAssertEqual(shown(status(goal: 10)), [0, 10], "a stale 10 + 10 pin reads as 5 + 5")
        try ensure(goal: 10)
        let slots = try XCTUnwrap(repository.stored?.slots?.first)
        XCTAssertEqual([slots.reviewSlots, slots.newSlots], [5, 5])
    }

    func testEmptyPlanShowsNoReviewsAndContinueForOffPlanDue() throws {
        try ensure()
        addReviews(2, due: date(10, 12))
        let current = status(at: date(10, 13))
        XCTAssertEqual(shown(current), [0, 0])
        XCTAssertFalse(current.progress.isDone, "an empty plan is never completed")
        let kind = batchKind(at: date(10, 13))
        XCTAssertEqual(kind, .offPlan)
        XCTAssertEqual(DailyPlan.heroAction(planDone: current.progress.remaining == 0, completedToday: 0, batch: kind),
                       .continue)
    }

    func testDayStatusInBodyNeverWrites() throws {
        addNew(3)
        addReviews(2)
        _ = status()
        _ = status(goal: 10)
        XCTAssertEqual(repository.prepareCount, 0)
        XCTAssertNil(repository.stored)
        let before = status()
        try ensure()
        XCTAssertEqual(status(), before, "the pin stores the numbers the read already showed")
    }

    // MARK: Review fixes

    func testAStaleClockNeverWipesANewerDay() throws {
        let new = addNew(3)
        try ensure(at: date(11, 9))
        try good(new[0], at: date(11, 10))
        let before = try XCTUnwrap(repository.stored)
        XCTAssertEqual(before.completedIDs.count, 1)
        try ensure(at: date(10, 23))
        store.refresh(now: date(10, 23))
        XCTAssertEqual(repository.stored, before, "the activity and its slots are unchanged")
        XCTAssertEqual(shown(status(at: date(11, 11))), [1, 3])
    }

    func testAWordDueLaterTodayAnsweredEarlyStaysOffPlan() throws {
        let early = addReviews(1, due: date(10, 8), prefix: "early")
        let later = addReviews(1, due: date(10, 15), prefix: "late")
        try ensure(at: date(10, 9))
        try good(later[0], at: date(10, 10))
        XCTAssertEqual(shown(status(at: date(10, 10))), [0, 1], "not due at the pin: it takes no review slot")
        try good(early[0], at: date(10, 10))
        XCTAssertEqual(shown(status(at: date(10, 10))), [1, 1])
    }

    func testAnAgainOnANotDueWordIsOffPlanNotAPlanReview() throws {
        let due = addReviews(2)
        let notDue = addReviews(1, due: now.addingTimeInterval(5 * 86_400), prefix: "far")
        try ensure()
        try store.review(.again, to: notDue[0], context: container.mainContext, now: now)
        let served = store.sessionPlan(.today, workspaceID: workspace, workspaceWords: words, scopeWords: words,
                                       includesCatalog: false, goalMinutes: 5, catalogEntries: { _, _ in [] },
                                       setWords: { _ in [] }, now: now)
        XCTAssertEqual(Set(served.words.map(\.persistentModelID)), Set(due.map(\.persistentModelID)),
                       "the pending not-due word takes no open review slot")
        for word in due { try good(word) }
        XCTAssertEqual(batchKind(), .offPlan)
        try ensure(goal: 10)
        XCTAssertEqual(repository.stored?.slots?.first?.reviewSlots, 2, "a re-pin does not count it either")
    }
}
