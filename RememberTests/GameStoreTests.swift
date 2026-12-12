import SwiftData
import XCTest
@testable import Remember

@MainActor
final class GameStoreTests: XCTestCase {
    private let workspace = UUID()
    private var container: ModelContainer!
    private var activity: InMemoryDailyActivityRepository!
    private var records: InMemoryGameRecordRepository!
    private var achievementsRepository: InMemoryAchievementStateRepository!
    private var achievements: AchievementStore!
    private var dailyStudy: DailyStudyStore!
    private var spy: AppLogSpy!
    private var store: GameStore!
    private var words: [Word] = []

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }

    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 9))! }
    private var context: ModelContext { container.mainContext }
    private var ryba: Word { words[0] }

    override func setUpWithError() throws {
        container = try ModelContainer(for: AppSchema.schema,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        activity = InMemoryDailyActivityRepository()
        records = InMemoryGameRecordRepository()
        achievementsRepository = InMemoryAchievementStateRepository()
        achievements = AchievementStore(repository: achievementsRepository, calendar: calendar)
        spy = AppLogSpy()
        dailyStudy = DailyStudyStore(repository: activity, calendar: calendar, now: now)
        store = makeStore()
        // Oldest first: ryba is the one due review, one counted answer from green.
        words = GameTestSupport.wordGamesPairs.enumerated().map { index, pair in
            let word = Word(russian: pair.translation, polish: pair.term, side: .term,
                            createdAt: now.addingTimeInterval(-Double(100 - index) * 3600))
            word.repetitions = 3
            word.intervalDays = 30
            word.dueDate = now.addingTimeInterval(30 * 86_400)
            word.knowledgeTier = 2
            return word
        }
        words[0].repetitions = 1
        words[0].intervalDays = 1
        words[0].dueDate = now.addingTimeInterval(-86_400)
        words[0].gameTierQuarters = 3
        words[0].gameTierBase = 2
        words.forEach(context.insert)
        try context.save()
    }

    private func makeStore(environment: GameRoundEnvironment = .live) -> GameStore {
        GameStore(repository: records, dailyStudy: dailyStudy, achievements: achievements, logger: spy,
                  environment: environment)
    }

    private func status() -> DailyStudyStore.DayStatus {
        dailyStudy.dayStatus(goalMinutes: 5, workspaceID: workspace, workspaceWords: words, includesCatalog: false,
                             catalogEntries: { _ in [] }, now: now)
    }

    private func result(kind: GameKind = .trueFalse, score: Int = 300, correct: [Word] = [], missed: [Word] = [])
        -> GameResult {
        GameResult(kind: kind, score: score,
                   stats: kind == .memory ? .memory(moves: score, pairs: 6)
                       : .trueFalse(answers: 5, correct: 3, bestStreak: 2, maxMultiplier: 1),
                   correctWordIDs: correct.compactMap(\.uuid), missedWordIDs: missed.compactMap(\.uuid), elapsed: 60)
    }

    private func finish(_ result: GameResult, goal: Bool = true, at date: Date? = nil) -> GameFinish {
        store.finish(result, poolWords: words, workspaceID: workspace,
                     dayStatus: { goal ? status() : dailyStudy.dayStatus(goalMinutes: nil, workspaceID: workspace,
                                                                          workspaceWords: words, includesCatalog: false,
                                                                          catalogEntries: { _ in [] }, now: now) },
                     context: context, now: date ?? now)
    }

    func testFinishSavesTheRecordAndReturnsBestAndHistory() throws {
        let first = finish(result(score: 300))
        XCTAssertFalse(first.isNewRecord)
        XCTAssertNil(first.previousBest)
        XCTAssertEqual(first.history, [300])
        let second = finish(result(score: 500), at: now.addingTimeInterval(60))
        XCTAssertTrue(second.isNewRecord)
        XCTAssertEqual(second.previousBest, 300)
        XCTAssertEqual(second.history, [300, 500])
        XCTAssertEqual(store.record(for: .trueFalse, workspaceID: workspace).best, 500)
        XCTAssertEqual(records.book.record(for: .trueFalse, workspaceID: workspace).best, 500)
        XCTAssertEqual(store.lastResult(workspaceID: workspace)?.score, 500)
        // A new store reads the saved book.
        XCTAssertEqual(makeStore().record(for: .trueFalse, workspaceID: workspace).history.count, 2)
    }

    func testMissedWordsReachTheDailyStoreAsWords() throws {
        let missed = [words[2], words[4]]
        let outcome = finish(result(missed: missed))
        XCTAssertEqual(activity.stored?.gameMissedIDs, missed.map(\.persistentModelID))
        XCTAssertEqual(outcome.missedWords, [GameMissedWord(term: "mleko", translation: "молоко"),
                                             GameMissedWord(term: "chleb", translation: "хлеб")])
        XCTAssertEqual(words[2].gameTierQuarters, -1)
        XCTAssertEqual(words[2].updatedAt, now)
    }

    func testGreenWordsAndPlanCreditComeFromTheBeforeAfterDifference() throws {
        try dailyStudy.ensureDayPlan(workspaceID: workspace, goalMinutes: 5, workspaceWords: words,
                                     includesCatalog: false, catalogEntries: { _ in [] }, now: now)
        XCTAssertEqual(status().progress, .init(completed: 0, remaining: 1))
        let outcome = finish(result(correct: [ryba]))
        XCTAssertEqual(outcome.greenWords, [GameMissedWord(term: "ryba", translation: "рыба")])
        XCTAssertEqual(outcome.planCredit, 1)
        XCTAssertEqual(outcome.beyondPlan, 0)
        XCTAssertFalse(outcome.progressSaveFailed)
        XCTAssertEqual(status().progress, .init(completed: 1, remaining: 0))
        // Another green word now only counts beyond the plan.
        let extra = words[7]
        extra.gameTierQuarters = 3
        extra.gameTierBase = 2
        let beyond = finish(result(correct: [extra]))
        XCTAssertEqual(beyond.planCredit, 0)
        XCTAssertEqual(beyond.beyondPlan, 1)
    }

    func testNoGoalMeansNoPlanLine() throws {
        let outcome = finish(result(correct: [ryba]), goal: false)
        XCTAssertEqual(outcome.greenWords.count, 1)
        XCTAssertNil(outcome.planCredit)
        XCTAssertNil(outcome.beyondPlan)
    }

    func testAWordCountedBySlotTurningGreenCreditsNothing() throws {
        try dailyStudy.ensureDayPlan(workspaceID: workspace, goalMinutes: 5, workspaceWords: words,
                                     includesCatalog: false, catalogEntries: { _ in [] }, now: now)
        try dailyStudy.review(.good, to: ryba, context: context, now: now)
        ryba.knowledgeTier = 2 // the flashcard Good already moved the ring to 3
        ryba.gameTierQuarters = 3
        ryba.gameTierBase = 2
        XCTAssertEqual(status().progress.completed, 1)
        let outcome = finish(result(correct: [ryba]))
        XCTAssertEqual(outcome.greenWords.count, 1)
        XCTAssertEqual(outcome.planCredit, 0)
    }

    func testAPendingWordTurningGreenCreditsOne() throws {
        try dailyStudy.ensureDayPlan(workspaceID: workspace, goalMinutes: 5, workspaceWords: words,
                                     includesCatalog: false, catalogEntries: { _ in [] }, now: now)
        try dailyStudy.recordPracticeAnswer(word: ryba, answer: .choice(isCorrect: false), exercise: .quiz,
                                            context: context, now: now)
        ryba.knowledgeTier = 2
        ryba.gameTierQuarters = 3
        ryba.gameTierBase = 2
        let outcome = finish(result(correct: [ryba]))
        XCTAssertEqual(outcome.planCredit, 1)
    }

    func testASaveFailureKeepsTheRecordAndHidesThePlanLine() throws {
        activity.prepareError = NSError(domain: "test", code: 1)
        let outcome = finish(result(correct: [ryba], missed: [words[2]]))
        XCTAssertTrue(outcome.progressSaveFailed)
        XCTAssertTrue(outcome.greenWords.isEmpty)
        XCTAssertNil(outcome.planCredit)
        XCTAssertNil(outcome.beyondPlan)
        XCTAssertEqual(outcome.history, [300])
        XCTAssertEqual(store.record(for: .trueFalse, workspaceID: workspace).best, 300)
        XCTAssertEqual(ryba.knowledgeTier, 2, "the word write was rolled back")
        XCTAssertEqual(ryba.gameTierQuarters, 3)
    }

    func testARecordSaveFailureIsLoggedAndTheInMemoryRecordStays() throws {
        records.saveError = NSError(domain: "test", code: 2)
        _ = finish(result(score: 250))
        XCTAssertEqual(store.record(for: .trueFalse, workspaceID: workspace).best, 250)
        XCTAssertTrue(spy.entries.contains {
            $0.event == .storageFailed && $0.properties[.operation] == .name("game_records.save")
        })
    }

    func testAMemoryRoundWritesNoWordAndKeepsMinimumMoves() throws {
        let words = self.words.map { ($0, $0.updatedAt, $0.gameTierQuarters) }
        _ = finish(result(kind: .memory, score: 14))
        let better = finish(result(kind: .memory, score: 11))
        XCTAssertTrue(better.isNewRecord)
        XCTAssertTrue(better.greenWords.isEmpty)
        XCTAssertTrue(better.missedWords.isEmpty)
        XCTAssertNil(activity.stored?.gameMissedIDs)
        for (word, updatedAt, quarters) in words {
            XCTAssertEqual(word.updatedAt, updatedAt)
            XCTAssertEqual(word.gameTierQuarters, quarters)
        }
    }

    func testAFinishedGameCountsForAchievementsAndTheStreak() throws {
        _ = finish(result())
        XCTAssertEqual(achievements.ledger.gamesPlayed, 1)
        XCTAssertEqual(achievements.ledger.totalAnswers, 0)
        XCTAssertEqual(achievements.currentStreak(now: now), 1)
    }

    func testLoggedPropertiesAreEnumsIntsAndBoolsOnly() throws {
        let missed = [words[2]]
        _ = finish(result(score: 4_321, missed: missed))
        store.roundStarted(.timedPairs)
        let finishedEntry = try XCTUnwrap(spy.entries.first { $0.event == .gameFinished })
        XCTAssertEqual(Set(finishedEntry.properties.keys), [.game, .scoreBucket, .record, .missed, .green, .count])
        XCTAssertEqual(finishedEntry.properties[.game], .name("true_false"))
        XCTAssertEqual(finishedEntry.properties[.scoreBucket], .int(43))
        XCTAssertEqual(finishedEntry.properties[.record], .bool(false))
        XCTAssertEqual(finishedEntry.properties[.missed], .int(1))
        XCTAssertEqual(finishedEntry.properties[.count], .int(5))
        let started = try XCTUnwrap(spy.entries.first { $0.event == .gameStarted })
        XCTAssertEqual(started.properties, [.game: .name("timed_pairs")])
        let wordTexts = Set(GameTestSupport.wordGamesPairs.flatMap { [$0.term, $0.translation] })
        XCTAssertTrue(Set(spy.loggedNames).isDisjoint(with: wordTexts))
    }

    func testScoreBuckets() {
        XCTAssertEqual(GameStore.scoreBucket(result(score: 99)), 0)
        XCTAssertEqual(GameStore.scoreBucket(result(score: 25_000)), 100)
        XCTAssertEqual(GameStore.scoreBucket(result(kind: .memory, score: 14)), 14)
        XCTAssertEqual(GameStore.scoreBucket(result(kind: .memory, score: 400)), 99)
    }

    func testAbandonLogsAndSavesNothing() throws {
        store.roundAbandoned(GameAbandon(kind: .memory, answers: 4, elapsed: 12))
        XCTAssertEqual(spy.entries.map(\.event), [.gameAbandoned])
        XCTAssertEqual(spy.entries.first?.properties, [.game: .name("memory"), .count: .int(4)])
        XCTAssertEqual(records.book, GameRecordBook())
        XCTAssertNil(activity.stored)
        XCTAssertEqual(achievements.ledger.gamesPlayed, 0)
        XCTAssertEqual(ryba.gameTierQuarters, 3)
    }

    func testQuickEnvironmentOverridesApplyToTheConfig() throws {
        let quick = makeStore(environment: UITestLaunchConfiguration(fixture: .wordGames, prefill: nil,
                                                                     games: .quick).makeEnvironment())
        XCTAssertTrue(quick.makeClock() is FrozenGameClock)
        let tf = quick.config(for: .trueFalse)
        XCTAssertEqual(tf.answerLimit, 3)
        XCTAssertEqual(tf.order, .stable)
        XCTAssertEqual(quick.config(for: .timedPairs).answerLimit, 2)
        XCTAssertEqual(quick.config(for: .memory).memoryPairs, 2)
        XCTAssertEqual(tf.roundSeconds, 60)
        XCTAssertNil(quick.config(for: .memory).roundSeconds)
    }

    func testLiveConfigIsShuffledWithAFreshSeed() {
        let normal = store.config(for: .trueFalse)
        XCTAssertNil(normal.answerLimit)
        guard case .shuffled = normal.order else { return XCTFail() }
        XCTAssertTrue(store.makeClock() is SystemGameClock)
        XCTAssertEqual(store.pool(for: words).count, 8)
    }

    // MARK: Folder pool

    private func memberships(_ folder: UUID, _ members: [Word]) -> MembershipIndex {
        MembershipIndex(members.compactMap { $0.uuid.map { FolderMembership(wordID: $0, folderID: folder, workspaceID: workspace) } })
    }

    func testFolderWordsAreTargetsAndTheRestIsFiller() {
        let folder = UUID()
        let members = Array(words.suffix(2))
        let pool = store.pool(for: words, folderID: folder, memberships: memberships(folder, members))
        XCTAssertEqual(pool.targetIDs, Set(members.compactMap(\.uuid)))
        XCTAssertEqual(pool.filler.count, 6)
        guard case .success = pool.isPlayable(for: .trueFalse) else { return XCTFail("a mixed pool is playable") }
    }

    func testNoFolderEmptyFolderAndUnknownFolderGiveTheWorkspacePool() {
        let folder = UUID()
        let index = memberships(folder, Array(words.suffix(2)))
        XCTAssertEqual(store.pool(for: words, folderID: nil, memberships: index), store.pool(for: words))
        XCTAssertEqual(store.pool(for: words, folderID: UUID(), memberships: index), store.pool(for: words))
        XCTAssertEqual(store.pool(for: words, folderID: folder, memberships: MembershipIndex([])), store.pool(for: words))
    }

    func testSmallWorkspaceStaysNotPlayableWithAFolder() {
        let folder = UUID()
        let few = Array(words.suffix(5))
        let pool = store.pool(for: few, folderID: folder, memberships: memberships(folder, Array(few.suffix(2))))
        guard case .failure(.notEnoughWords(let have, let need)) = pool.isPlayable(for: .trueFalse) else {
            return XCTFail("expected notEnoughWords")
        }
        XCTAssertEqual(have, 5)
        XCTAssertEqual(need, 6)
    }

    func testFillerRepeatingAFolderWordIsDropped() {
        let folder = UUID()
        let twin = Word(russian: "дом", polish: "dom", side: .term, createdAt: now.addingTimeInterval(-1))
        context.insert(twin)
        let members = [words[6]]
        let pool = store.pool(for: words + [twin], folderID: folder, memberships: memberships(folder, members))
        XCTAssertEqual(pool.count, 8)
        XCTAssertFalse(pool.filler.contains { $0.id == twin.uuid })
    }
}
