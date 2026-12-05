import SwiftData
import XCTest
@testable import Remember

/// StudyHistoryStore (recording, backfill), its wiring into AchievementStore and the streak match.
@MainActor
final class StudyHistoryStoreTests: XCTestCase {
    private var suites: [String] = []
    private var warsaw: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }

    override func tearDown() {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
    }

    private func defaults() -> UserDefaults {
        let name = "StudyHistoryStoreTests.\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0, _ second: Int = 0) -> Date {
        warsaw.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour,
                                                       minute: minute, second: second))!
    }

    private func key(_ month: Int, _ day: Int) -> DayKey { DayKey(year: 2026, month: month, day: day) }

    private func makeStore(_ repository: InMemoryStudyDayRepository, defaults: UserDefaults? = nil,
                           spy: AppLogSpy? = nil, signal: LocalChangeSignal? = nil,
                           calendar: Calendar? = nil) -> StudyHistoryStore {
        StudyHistoryStore(repository: repository, calendar: calendar ?? warsaw, logger: spy,
                          changeSignal: signal, defaults: defaults ?? self.defaults())
    }

    private let none = DailyStudyStore.DayCounts(newWords: 0, reviewedWords: 0)

    // MARK: Recording

    func testRecordStudiedCreatesTodaysRowAndCountersNeverDecrease() {
        let repository = InMemoryStudyDayRepository()
        let store = makeStore(repository)
        store.recordStudied(now: at(12, 5), counts: .init(newWords: 2, reviewedWords: 3), planDone: false,
                            gameFinished: false)
        XCTAssertEqual(store.days[key(12, 5)], StudyDayValues(planDone: false, newWords: 2, reviewedWords: 3))
        store.recordStudied(now: at(12, 5, 13), counts: .init(newWords: 1, reviewedWords: 5), planDone: false,
                            gameFinished: false)
        XCTAssertEqual(store.days[key(12, 5)], StudyDayValues(planDone: false, newWords: 2, reviewedWords: 5))
        XCTAssertEqual(repository.days, store.days)
    }

    func testGamesIncrementAndPlanDoneSticks() {
        let store = makeStore(InMemoryStudyDayRepository())
        store.recordStudied(now: at(12, 5), counts: none, planDone: false, gameFinished: true)
        store.recordStudied(now: at(12, 5), counts: none, planDone: true, gameFinished: true)
        store.recordStudied(now: at(12, 5), counts: none, planDone: false, gameFinished: false)
        XCTAssertEqual(store.days[key(12, 5)]?.gamesFinished, 2)
        XCTAssertEqual(store.days[key(12, 5)]?.planDone, true)
    }

    func testLastAnswerBeforeMidnightMarksOnlyThatDayThenTheNextDayStartsFresh() {
        let repository = InMemoryStudyDayRepository()
        let store = makeStore(repository)
        store.recordStudied(now: at(12, 4, 23, 59, 59), counts: .init(newWords: 5, reviewedWords: 0),
                            planDone: true, gameFinished: false)
        XCTAssertEqual(Set(repository.days.keys), [key(12, 4)])
        store.recordStudied(now: at(12, 5, 0, 0, 1), counts: .init(newWords: 0, reviewedWords: 1),
                            planDone: false, gameFinished: false)
        XCTAssertEqual(repository.days[key(12, 4)], StudyDayValues(planDone: true, newWords: 5))
        XCTAssertEqual(repository.days[key(12, 5)], StudyDayValues(planDone: false, newWords: 0, reviewedWords: 1))
    }

    func testPlanDoneIsLoggedOnceWithOnlyACount() {
        let spy = AppLogSpy()
        let store = makeStore(InMemoryStudyDayRepository(), spy: spy)
        for _ in 0..<3 {
            store.recordStudied(now: at(12, 5), counts: .init(newWords: 2, reviewedWords: 1), planDone: true,
                                gameFinished: false)
        }
        let entries = spy.entries.filter { $0.event == .studyDayPlanDone }
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.properties, [.count: .int(3)])
    }

    func testChangeSignalFiresOnlyWhenARowChanged() {
        let signal = LocalChangeSignal()
        var fired = 0
        signal.handler = { fired += 1 }
        let store = makeStore(InMemoryStudyDayRepository(), signal: signal)
        store.recordStudied(now: at(12, 5), counts: .init(newWords: 1, reviewedWords: 0), planDone: false,
                            gameFinished: false)
        store.recordStudied(now: at(12, 5), counts: .init(newWords: 1, reviewedWords: 0), planDone: false,
                            gameFinished: false)
        XCTAssertEqual(fired, 1)
    }

    func testAFailedWriteIsLoggedAndNeverThrows() {
        let repository = InMemoryStudyDayRepository()
        repository.mergeError = NSError(domain: "test", code: 1)
        let spy = AppLogSpy()
        let store = makeStore(repository, spy: spy)
        store.recordStudied(now: at(12, 5), counts: .init(newWords: 1, reviewedWords: 0), planDone: false,
                            gameFinished: false)
        XCTAssertTrue(store.days.isEmpty)
        XCTAssertTrue(spy.entries.contains { $0.event == .storageFailed })
    }

    // MARK: Backfill

    private func log(_ word: UUID, _ date: Date, state: Int) -> (wordID: UUID, reviewedAt: Date, stateBefore: Int) {
        (word, date, state)
    }

    func testBackfillGroupsLogsByLocalDayAndSplitsNewFromReviewed() {
        let a = UUID(), b = UUID(), c = UUID()
        let days = StudyHistoryBackfill.days(from: [
            log(a, at(12, 3, 23, 59), state: 0),
            log(a, at(12, 3, 23, 59, 30), state: 2), // same word, not the first entry of the day
            log(b, at(12, 4, 0, 1), state: 2),
            log(c, at(12, 4, 9), state: 0),
            log(a, at(12, 4, 10), state: 2)], calendar: warsaw)
        XCTAssertEqual(days.count, 2, "23:59 and 00:01 are different days")
        XCTAssertEqual(days[key(12, 3)], StudyDayValues(planDone: false, newWords: 1, reviewedWords: 0))
        XCTAssertEqual(days[key(12, 4)], StudyDayValues(planDone: false, newWords: 1, reviewedWords: 2))
        XCTAssertTrue(days.values.allSatisfy { !$0.planDone && $0.gamesFinished == 0 })
    }

    func testBackfillRunsOnceAndASecondRunWithoutTheFlagChangesNothing() {
        let repository = InMemoryStudyDayRepository()
        repository.logs = [log(UUID(), at(12, 3), state: 0), log(UUID(), at(12, 4), state: 2)]
        let spy = AppLogSpy()
        let first = makeStore(repository, spy: spy)
        XCTAssertTrue(first.backfillIfNeeded(now: at(12, 5)))
        XCTAssertEqual(first.studiedDays, [key(12, 3), key(12, 4)])
        let afterFirst = repository.days
        XCTAssertEqual(spy.entries.last { $0.event == .studyHistoryBackfilled }?.properties, [.count: .int(2)])

        // Flag set: nothing runs.
        let calls = repository.mergeCalls
        XCTAssertFalse(first.backfillIfNeeded(now: at(12, 6)))
        XCTAssertEqual(repository.mergeCalls, calls)

        // No flag (fresh defaults): merging is max / OR, so rows and dirtiness stay the same.
        let signal = LocalChangeSignal()
        var fired = 0
        signal.handler = { fired += 1 }
        let again = makeStore(repository, signal: signal)
        XCTAssertTrue(again.backfillIfNeeded(now: at(12, 6)))
        XCTAssertEqual(repository.days, afterFirst)
        XCTAssertEqual(fired, 0, "no dirty rows, no extra push")
    }

    func testBackfillNeverLowersALiveRow() {
        let repository = InMemoryStudyDayRepository()
        repository.days[key(12, 4)] = StudyDayValues(planDone: true, newWords: 9, reviewedWords: 9, gamesFinished: 2)
        repository.logs = [log(UUID(), at(12, 4), state: 0)]
        let store = makeStore(repository)
        XCTAssertTrue(store.backfillIfNeeded(now: at(12, 5)))
        XCTAssertEqual(store.days[key(12, 4)], StudyDayValues(planDone: true, newWords: 9, reviewedWords: 9,
                                                              gamesFinished: 2))
    }

    func testAFailedBackfillSaveDoesNotSetTheFlag() {
        let repository = InMemoryStudyDayRepository()
        repository.logs = [log(UUID(), at(12, 4), state: 0)]
        repository.mergeError = NSError(domain: "test", code: 1)
        let defaults = defaults()
        let store = makeStore(repository, defaults: defaults)
        XCTAssertFalse(store.backfillIfNeeded(now: at(12, 5)))
        XCTAssertFalse(defaults.bool(forKey: StudyHistoryStore.backfillKey))
        repository.mergeError = nil
        XCTAssertTrue(store.backfillIfNeeded(now: at(12, 5)))
        XCTAssertTrue(defaults.bool(forKey: StudyHistoryStore.backfillKey))
    }

    // MARK: Streak match through AchievementStore

    private func wiredStores(calendar: Calendar? = nil, repository: InMemoryAchievementStateRepository? = nil,
                             history: InMemoryStudyDayRepository? = nil, catalog: [AchievementDefinition] = [],
                             counts: @escaping () -> DailyStudyStore.DayCounts = { .init(newWords: 0, reviewedWords: 0) },
                             planDone: @escaping () -> Bool = { false })
        -> (AchievementStore, StudyHistoryStore) {
        let calendar = calendar ?? warsaw
        let store = AchievementStore(repository: repository ?? InMemoryAchievementStateRepository(),
                                     calendar: calendar, catalog: catalog, displayDuration: .seconds(60))
        let studyHistory = makeStore(history ?? InMemoryStudyDayRepository(), calendar: calendar)
        store.history = studyHistory
        store.dayCounts = { _ in counts() }
        store.planDone = { _ in planDone() }
        return (store, studyHistory)
    }

    func testHistoryMatchesTheStreakOverDaysWithGaps() {
        let (achievements, history) = wiredStores()
        // Days: Dec 1, 2, 3 (answers and a game), a gap, then Dec 7, 8.
        let schedule: [(Int, AchievementEvent)] = [
            (1, .answer(mode: .flashcards, isCorrect: true)), (2, .gameFinished),
            (3, .answer(mode: .quiz, isCorrect: false)), (3, .gameFinished),
            (7, .answer(mode: .listening, isCorrect: true)), (8, .gameFinished)]
        for (day, event) in schedule {
            achievements.record(event, now: at(12, day))
            let runs = StreakRuns.runs(history.studiedDays)
            XCTAssertEqual(runs.latestRun, achievements.ledger.currentStreakDays, "after day \(day)")
            XCTAssertEqual(runs.longest, achievements.ledger.longestStreakDays, "after day \(day)")
        }
        XCTAssertEqual(achievements.ledger.currentStreakDays, 2)
        XCTAssertEqual(achievements.ledger.longestStreakDays, 3)
        XCTAssertEqual(history.days[key(12, 3)]?.gamesFinished, 1)
    }

    func testQuizFinishedWritesNothingAndAnswersWriteCountsAndPlanDone() {
        var counts = DailyStudyStore.DayCounts(newWords: 2, reviewedWords: 1)
        var planDone = false
        let (achievements, history) = wiredStores(counts: { counts }, planDone: { planDone })
        achievements.record(.quizFinished(correct: 4, total: 4), now: at(12, 5))
        XCTAssertTrue(history.days.isEmpty)
        achievements.record(.answer(mode: .quiz, isCorrect: true), now: at(12, 5))
        XCTAssertEqual(history.days[key(12, 5)], StudyDayValues(planDone: false, newWords: 2, reviewedWords: 1))
        counts = .init(newWords: 3, reviewedWords: 4)
        planDone = true
        // The ledger does not change on a second answer of the same day, the day row still updates.
        achievements.record(.answer(mode: .flashcards, isCorrect: true), now: at(12, 5, 13))
        XCTAssertEqual(history.days[key(12, 5)], StudyDayValues(planDone: true, newWords: 3, reviewedWords: 4))
    }

    func testPlanEvaluationIsSkippedOnceTodaysRowIsPlanDone() {
        var evaluations = 0
        let (achievements, history) = wiredStores()
        achievements.planDone = { _ in
            evaluations += 1
            return true
        }
        for _ in 0..<3 { achievements.record(.answer(mode: .flashcards, isCorrect: true), now: at(12, 5)) }
        XCTAssertEqual(evaluations, 1)
        XCTAssertEqual(history.days[key(12, 5)]?.planDone, true)
        achievements.record(.answer(mode: .flashcards, isCorrect: true), now: at(12, 6))
        XCTAssertEqual(evaluations, 2, "a new day evaluates again")
    }

    func testSwiftDataRepositoryBackfillsCreatedAtOnTheDayAndMergesIdempotently() throws {
        let container = try ModelContainer(for: AppSchema.schema,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let repository = SwiftDataStudyDayRepository(container: container)
        let now = at(12, 5)
        let values = [key(12, 1): StudyDayValues(newWords: 2), key(12, 5): StudyDayValues(newWords: 1)]
        XCTAssertEqual(try repository.merge(values, now: now), 2)
        XCTAssertEqual(try repository.merge(values, now: now.addingTimeInterval(60)), 0, "nothing dirtied twice")
        let rows = try container.mainContext.fetch(FetchDescriptor<StudyDay>())
        let old = try XCTUnwrap(rows.first { $0.day == "2026-12-01" })
        XCTAssertLessThan(old.createdAt, at(12, 2), "created on its own day, not at backfill time")
        XCTAssertEqual(old.updatedAt, now)
        XCTAssertTrue(old.isSyncDirty)
        let live = try XCTUnwrap(rows.first { $0.day == "2026-12-05" })
        XCTAssertLessThanOrEqual(live.createdAt, now)
    }

    func testAnswerAtTheLastSecondUsesItsOwnClockForPlanDone() {
        var seen: [Date] = []
        let (achievements, history) = wiredStores(planDone: { true })
        achievements.planDone = { now in
            seen.append(now)
            return true
        }
        achievements.record(.answer(mode: .flashcards, isCorrect: true), now: at(12, 4, 23, 59, 59))
        XCTAssertEqual(seen, [at(12, 4, 23, 59, 59)])
        XCTAssertEqual(Set(history.days.keys), [key(12, 4)])
    }

    // MARK: Reconcile and quiet unlocks

    private var streakCatalog: [AchievementDefinition] {
        [AchievementDefinition(id: "streak3", category: .streak, title: "t", detail: "d", symbol: "star",
                               points: 1, criterion: .threshold(.longestStreakDays, 3))]
    }

    func testReconcileUnlocksSilentlyEvenWhenTheSyncRunsMuchLater() {
        let (achievements, _) = wiredStores(catalog: streakCatalog)
        achievements.sync(vocabulary: AchievementMetrics([:]), now: at(12, 1))
        achievements.reconcileStreak(with: [key(12, 3), key(12, 4), key(12, 5)], silently: true, now: at(12, 5))
        XCTAssertEqual(achievements.ledger.longestStreakDays, 3)
        achievements.sync(vocabulary: AchievementMetrics([:]), now: at(12, 5, 12, 5, 0)) // 5 minutes later
        XCTAssertNotNil(achievements.unlocked["streak3"])
        XCTAssertTrue(achievements.pendingAnnouncements.isEmpty)
    }

    func testReconcileWithoutSilentlyAnnounces() {
        let (achievements, _) = wiredStores(catalog: streakCatalog)
        achievements.sync(vocabulary: AchievementMetrics([:]), now: at(12, 1))
        achievements.reconcileStreak(with: [key(12, 3), key(12, 4), key(12, 5)], silently: false, now: at(12, 5))
        achievements.sync(vocabulary: AchievementMetrics([:]), now: at(12, 5, 12, 0, 1))
        XCTAssertEqual(achievements.pendingAnnouncements.map(\.id), ["streak3"])
    }

    func testSilenceIsOneShot() {
        let (achievements, _) = wiredStores(catalog: streakCatalog + [AchievementDefinition(
            id: "streak5", category: .streak, title: "t5", detail: "d", symbol: "star", points: 1,
            criterion: .threshold(.longestStreakDays, 5))])
        achievements.sync(vocabulary: AchievementMetrics([:]), now: at(12, 1))
        achievements.reconcileStreak(with: [key(12, 3), key(12, 4), key(12, 5)], silently: true, now: at(12, 5))
        achievements.sync(vocabulary: AchievementMetrics([:]), now: at(12, 5, 12, 0, 1))
        // A later real streak is announced again.
        achievements.record(.answer(mode: .quiz, isCorrect: true), now: at(12, 6))
        achievements.record(.answer(mode: .quiz, isCorrect: true), now: at(12, 7))
        achievements.sync(vocabulary: AchievementMetrics([:]), now: at(12, 7, 13))
        XCTAssertEqual(achievements.pendingAnnouncements.map(\.id), ["streak5"])
    }

    func testReconcileRaisesButNeverLowersAfterATimeZoneShift() {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let repository = InMemoryAchievementStateRepository()
        let history = InMemoryStudyDayRepository()
        let (built, _) = wiredStores(repository: repository, history: history)
        for day in 1...4 { built.record(.answer(mode: .flashcards, isCorrect: true), now: at(12, day)) }
        let before = built.ledger
        XCTAssertEqual(before.currentStreakDays, 4)

        // Same data, later read on a phone that moved to Tokyo.
        let (moved, movedHistory) = wiredStores(calendar: tokyo, repository: repository, history: history)
        let now = at(12, 5, 8)
        moved.reconcileStreak(with: movedHistory.studiedDays, silently: true, now: now)
        XCTAssertGreaterThanOrEqual(moved.ledger.currentStreakDays, before.currentStreakDays)
        XCTAssertGreaterThanOrEqual(moved.ledger.longestStreakDays, before.longestStreakDays)
    }
}
