import SwiftData
import XCTest
@testable import Remember

/// Word games and the day: knowledge steps, the green plan credit, the miss list (recordGameRound,
/// recordGameMisses, nextBatch). The FSRS schedule is never touched.
@MainActor
final class DailyStudyGameTests: XCTestCase {
    private let workspace = UUID()
    private var container: ModelContainer!
    private var repository: InMemoryDailyActivityRepository!
    private var signal: LocalChangeSignal!
    private var signals = 0
    private var store: DailyStudyStore!
    private var words: [Word] = []

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }

    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 9))! }
    private var tomorrow: Date { now.addingTimeInterval(86_400) }
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        container = try ModelContainer(for: AppSchema.schema,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        repository = InMemoryDailyActivityRepository()
        signal = LocalChangeSignal()
        signals = 0
        signal.handler = { [unowned self] in signals += 1 }
        store = DailyStudyStore(repository: repository, calendar: calendar, now: now, changeSignal: signal)
        words = []
    }

    // MARK: Helpers

    @discardableResult
    private func addDue(_ count: Int, prefix: String = "d") -> [Word] {
        add(count, prefix: prefix) { word, index in
            word.repetitions = 2
            word.intervalDays = 3
            word.lastReviewGradeRawValue = ReviewGrade.good.rawValue
            word.dueDate = now.addingTimeInterval(-3600 - Double(index))
            word.knowledgeTier = 2
        }
    }

    @discardableResult
    private func addLearned(_ count: Int, prefix: String = "l") -> [Word] {
        add(count, prefix: prefix) { word, _ in
            word.repetitions = 3
            word.intervalDays = 30
            word.lastReviewGradeRawValue = ReviewGrade.good.rawValue
            word.dueDate = now.addingTimeInterval(30 * 86_400)
            word.knowledgeTier = 2
        }
    }

    @discardableResult
    private func addNew(_ count: Int, prefix: String = "n") -> [Word] {
        add(count, prefix: prefix) { _, _ in }
    }

    private func add(_ count: Int, prefix: String, configure: (Word, Int) -> Void) -> [Word] {
        let start = words.count
        let added = (0..<count).map { index -> Word in
            let word = Word(russian: "\(prefix)\(index)", polish: "\(prefix)\(index)", side: .term,
                            createdAt: now.addingTimeInterval(-Double(start + index + 1) * 86_400))
            configure(word, index)
            return word
        }
        added.forEach(context.insert)
        try? context.save()
        words += added
        return added
    }

    /// One counted correct answer away from green.
    private func primeGreen(_ word: Word) {
        word.knowledgeTier = 2
        word.gameTierQuarters = 3
        word.gameTierBase = 2
    }

    private func status(goal: Int? = 5, at: Date? = nil) -> DailyStudyStore.DayStatus {
        store.dayStatus(goalMinutes: goal, workspaceID: workspace, workspaceWords: words, includesCatalog: false,
                        catalogEntries: { _ in [] }, now: at ?? now)
    }

    private func pin(goal: Int? = 5) throws {
        try store.ensureDayPlan(workspaceID: workspace, goalMinutes: goal, workspaceWords: words,
                                includesCatalog: false, catalogEntries: { _ in [] }, now: now)
    }

    private func green(_ list: [Word], at: Date? = nil) throws {
        try store.recordGameRound(steps: list.map { ($0, 1) }, missed: [], context: context, now: at ?? now)
    }

    private func batch(scope: [Word]? = nil, goal: Int? = 5, at: Date? = nil) -> DailyStudyStore.SessionPlan {
        store.sessionPlan(.today, workspaceID: workspace, workspaceWords: words, scopeWords: scope ?? words,
                          includesCatalog: false, goalMinutes: goal, catalogEntries: { _, _ in [] },
                          setWords: { _ in [] }, now: at ?? now)
    }

    private func srsFields(_ word: Word) -> [String] {
        ["\(word.dueDate.timeIntervalSince1970)", "\(word.intervalDays)", "\(word.repetitions)",
         "\(word.easeFactor)", "\(String(describing: word.fsrsStateRawValue))",
         "\(String(describing: word.fsrsStability))", "\(String(describing: word.fsrsDifficulty))",
         "\(word.fsrsLearningStep)", "\(String(describing: word.fsrsLastReviewedAt))", "\(word.lapseCount)",
         "\(String(describing: word.lastReviewGradeRawValue))"]
    }

    // MARK: Green credit from practice answers

    private func exactKot() -> KnowledgeAnswer { .typed(expected: "kot", submitted: "kot") }

    func testAPracticeAnswerReachingTierThreeEarnsTheGreenCredit() throws {
        addDue(2)
        let learned = addLearned(1)[0]
        addNew(2)
        try pin()
        try store.recordGameMisses([learned], now: now)
        try store.recordPracticeAnswer(word: learned, answer: exactKot(), exercise: .typing, context: context, now: now)
        XCTAssertEqual(learned.knowledgeTier, 3)
        XCTAssertEqual(repository.stored?.gameMasteredIDs, [learned.persistentModelID])
        XCTAssertNil(repository.stored?.gameMissedIDs)
        XCTAssertEqual(status().progress.completed, 1)
    }

    func testAReinforcementAnswerReachingTierThreeEarnsTheGreenCredit() throws {
        addDue(2)
        let learned = addLearned(1)[0]
        addNew(2)
        try pin()
        let before = repository.stored
        try store.recordPracticeAnswer(word: learned, answer: exactKot(), exercise: .typing, context: context,
                                       affectsPlan: false, now: now)
        XCTAssertEqual(repository.stored?.gameMasteredIDs, [learned.persistentModelID])
        XCTAssertEqual(repository.stored?.completedIDs, before?.completedIDs)
        XCTAssertEqual(repository.stored?.pendingIDs, before?.pendingIDs)
        XCTAssertEqual(status().progress.completed, 1)
    }

    func testAWordAlreadyCountedBySlotGainsNoExtraCreditFromPractice() throws {
        addDue(1)
        let word = addNew(1)[0]
        addNew(3, prefix: "m")
        try pin()
        try store.review(.good, to: word, context: context, now: now)
        let counted = status().progress.completed
        try store.recordPracticeAnswer(word: word, answer: .choice(isCorrect: true), exercise: .quiz, context: context,
                                       affectsPlan: false, now: now)
        try store.recordPracticeAnswer(word: word, answer: exactKot(), exercise: .dictation, context: context,
                                       affectsPlan: false, now: now)
        XCTAssertEqual(word.knowledgeTier, 3)
        XCTAssertEqual(repository.stored?.gameMasteredIDs, [word.persistentModelID])
        XCTAssertEqual(status().progress.completed, counted)
    }

    func testAnAnswerAlreadyAtTierThreeAddsNoCredit() throws {
        let word = addLearned(1)[0]
        word.knowledgeTier = 3
        try store.recordPracticeAnswer(word: word, answer: .choice(isCorrect: true), exercise: .quiz, context: context,
                                       now: now)
        XCTAssertNil(repository.stored?.gameMasteredIDs)
    }

    // MARK: recordGameRound

    func testRoundChangesOnlyKnowledgeFieldsAndLeavesTheScheduleAlone() throws {
        let due = addDue(1)[0]
        primeGreen(due)
        let before = srsFields(due)
        let updatedBefore = due.updatedAt
        let effect = try store.recordGameRound(steps: [(due, 1)], missed: [], context: context, now: now)
        XCTAssertEqual(effect.tierChanged, 1)
        XCTAssertEqual(effect.newlyGreen, [due.persistentModelID])
        XCTAssertEqual(due.knowledgeTier, 3)
        XCTAssertEqual(due.gameTierQuarters, 0)
        XCTAssertEqual(due.gameTierBase, 3)
        XCTAssertEqual(due.updatedAt, now)
        XCTAssertNotEqual(due.updatedAt, updatedBefore)
        XCTAssertEqual(srsFields(due), before)
        XCTAssertTrue(try context.fetch(FetchDescriptor<ReviewLogEntry>()).isEmpty)
    }

    func testRoundDoesNotTouchCompletionOrAnswerSets() throws {
        let list = addDue(2)
        try store.review(.good, to: list[0], context: context, now: now)
        let before = try XCTUnwrap(repository.stored)
        primeGreen(list[1])
        try store.recordGameRound(steps: [(list[1], 1)], missed: [list[0]], context: context, now: now)
        let after = try XCTUnwrap(repository.stored)
        XCTAssertEqual(after.completedIDs, before.completedIDs)
        XCTAssertEqual(after.pendingIDs, before.pendingIDs)
        XCTAssertEqual(after.quizCompletedIDs, before.quizCompletedIDs)
        XCTAssertEqual(after.answers, before.answers)
        XCTAssertEqual(after.introducedIDs, before.introducedIDs)
        XCTAssertEqual(after.dueTodayAnsweredIDs, before.dueTodayAnsweredIDs)
        XCTAssertEqual(after.slots, before.slots)
        XCTAssertEqual(after.gameMissedIDs, [list[0].persistentModelID])
        XCTAssertEqual(after.gameMasteredIDs, [list[1].persistentModelID])
    }

    func testALaterMissKeepsTheStickyCreditAndGreenRemovesTheMiss() throws {
        let list = addDue(1)
        primeGreen(list[0])
        try store.recordGameRound(steps: [(list[0], 1)], missed: [], context: context, now: now)
        XCTAssertEqual(repository.stored?.gameMasteredIDs, [list[0].persistentModelID])
        // Missed later in another round: it joins the miss list but keeps today's credit.
        try store.recordGameRound(steps: [(list[0], -1)], missed: [list[0]], context: context, now: now)
        XCTAssertEqual(repository.stored?.gameMasteredIDs, [list[0].persistentModelID])
        XCTAssertEqual(repository.stored?.gameMissedIDs, [list[0].persistentModelID])
        // Green again (a new round) takes it off the miss list; the credit is not duplicated.
        list[0].knowledgeTier = 2
        list[0].gameTierQuarters = 3
        list[0].gameTierBase = 2
        try store.recordGameRound(steps: [(list[0], 1)], missed: [], context: context, now: now)
        XCTAssertNil(repository.stored?.gameMissedIDs)
        XCTAssertEqual(repository.stored?.gameMasteredIDs, [list[0].persistentModelID])
    }

    func testCounterOnlyStepBumpsUpdatedAtSoTheRowIsSyncDirty() throws {
        let word = addLearned(1)[0]
        word.gameTierQuarters = 2
        word.gameTierBase = 2
        word.serverUpdatedAt = word.lastModifiedAt
        XCTAssertFalse(word.isSyncDirty)
        try store.recordGameRound(steps: [(word, 1)], missed: [], context: context, now: now)
        XCTAssertEqual(word.gameTierQuarters, 3)
        XCTAssertEqual(word.knowledgeTier, 2)
        XCTAssertEqual(word.updatedAt, now)
        XCTAssertTrue(word.isSyncDirty)
    }

    func testChangeSignalFiresOncePerRoundAndNotForAnUnchangedRound() throws {
        let list = addLearned(5)
        try store.recordGameRound(steps: list.map { ($0, 1) }, missed: [], context: context, now: now)
        XCTAssertEqual(signals, 1)
        XCTAssertTrue(list.allSatisfy { $0.gameTierQuarters == 1 })
        // A word at tier 3 drops a +1 step: nothing changes, nothing is signalled.
        let top = addLearned(1, prefix: "top")[0]
        top.knowledgeTier = 3
        let updated = top.updatedAt
        try store.recordGameRound(steps: [(top, 1)], missed: [], context: context, now: now.addingTimeInterval(5))
        XCTAssertEqual(signals, 1)
        XCTAssertEqual(top.updatedAt, updated)
        XCTAssertEqual(top.gameTierQuarters, 0)
        // Misses alone are not a word change either.
        try store.recordGameRound(steps: [], missed: [list[0]], context: context, now: now.addingTimeInterval(6))
        XCTAssertEqual(signals, 1)
    }

    // MARK: Green credit

    func testOneCreditMovesTheHeroOneStep() throws {
        addDue(2)
        addNew(3)
        try pin()
        XCTAssertEqual(status().progress, .init(completed: 0, remaining: 5))
        let word = words[0]
        primeGreen(word)
        try green([word])
        XCTAssertEqual(status().progress, .init(completed: 1, remaining: 4))
        XCTAssertEqual(status().gameBeyondPlan, 0)
    }

    func testACreditedWordAnsweredGoodCountsOnce() throws {
        addDue(2)
        addNew(3)
        try pin()
        let word = words[0]
        primeGreen(word)
        try green([word])
        try store.review(.good, to: word, context: context, now: now)
        XCTAssertEqual(status().progress.completed, 1, "slot or credit, never both")
    }

    func testStickyCreditSurvivesLosingTierPendingAndFreePractice() throws {
        addDue(2)
        let learned = addLearned(2)
        addNew(2)
        try pin()
        primeGreen(learned[0])
        primeGreen(words[0])
        try green([learned[0], words[0]])
        XCTAssertEqual(status().progress.completed, 2)

        // Loses tier 3 and turns pending.
        for _ in 0..<2 {   // -0.5 each
            try store.recordPracticeAnswer(word: words[0], answer: .typed(expected: "kot", submitted: "x"),
                                           exercise: .dictation, context: context, now: now)
        }
        XCTAssertLessThan(words[0].knowledgeTier ?? 3, 3)
        XCTAssertEqual(status().progress.completed, 2, "pending no longer counts by slot, the credit stays")

        // Completed in free practice (not due): not a slot, still credited.
        try store.review(.good, to: learned[0], context: context, now: now)
        XCTAssertEqual(status().progress.completed, 2)
    }

    func testAWordAlreadyCountedBySlotTurningGreenAddsNoCredit() throws {
        addDue(2)
        addNew(3)
        try pin()
        let word = words[0]
        try store.review(.good, to: word, context: context, now: now)
        XCTAssertEqual(status().progress.completed, 1)
        primeGreen(word)
        try green([word])
        XCTAssertEqual(status().progress.completed, 1)
    }

    func testAPendingWordTurningGreenIsCreditedAndStillServed() throws {
        addDue(2)
        addNew(3)
        try pin()
        let word = words[0]
        try store.recordPracticeAnswer(word: word, answer: .choice(isCorrect: false), exercise: .quiz,
                                       context: context, now: now)
        primeGreen(word)
        try green([word])
        XCTAssertEqual(status().progress.completed, 1)
        XCTAssertTrue(batch().words.contains { $0.persistentModelID == word.persistentModelID },
                      "pending wins for serving")
    }

    func testCreditCompletingThePlanWithAnOpenDueReviewOffersLearnMore() throws {
        let due = addDue(1)[0]
        let learned = addLearned(1)[0]
        try pin()
        XCTAssertEqual(status().progress, .init(completed: 0, remaining: 1))
        primeGreen(learned)
        try green([learned])
        let current = status()
        XCTAssertEqual(current.progress.remaining, 0)
        XCTAssertEqual(current.progress.completed, 1)
        let kind = store.batchKind(scopeWords: words, workspaceWords: words, scopePlan: current.plan,
                                   slots: current.slots, includesCatalog: false, catalogEntries: { _ in [] },
                                   now: now)
        XCTAssertEqual(DailyPlan.heroAction(planDone: true, completedToday: current.progress.completed, batch: kind),
                       .learnMore)
        XCTAssertEqual(batch().words.map(\.persistentModelID), [due.persistentModelID])
    }

    func testCreditsPastThePlanAreBeyondPlan() throws {
        addDue(1)
        let learned = addLearned(3)
        try pin()
        learned.forEach(primeGreen)
        try green(learned)
        let current = status()
        XCTAssertEqual(current.progress, .init(completed: 1, remaining: 0))
        XCTAssertEqual(current.gameBeyondPlan, 2)
    }

    func testNoGoalMeansNoCredit() throws {
        let learned = addLearned(1)[0]
        primeGreen(learned)
        try green([learned])
        let current = status(goal: nil)
        XCTAssertNil(current.slots)
        XCTAssertEqual(current.gameBeyondPlan, 0)
        XCTAssertEqual(current.progress.completed, 0)
    }

    func testACreditedDueWordIsSkippedTodayKeepsItsDueDateAndReturnsTomorrow() throws {
        let due = addDue(2)
        addNew(3)
        try pin()
        let credited = due[0]
        primeGreen(credited)
        let dueDate = credited.dueDate
        try green([credited])
        XCTAssertEqual(credited.dueDate, dueDate)
        XCTAssertFalse(batch().words.contains { $0.persistentModelID == credited.persistentModelID })
        XCTAssertTrue(batch(at: tomorrow).words.contains { $0.persistentModelID == credited.persistentModelID },
                      "served as an overdue review from tomorrow")
    }

    // MARK: Misses

    func testMissesLeaveEverythingElseUntouched() throws {
        let list = addDue(3)
        addNew(2)
        try pin()
        try store.review(.good, to: list[0], context: context, now: now)
        let activity = try XCTUnwrap(repository.stored)
        let statusBefore = status()
        let word = list[1]
        let fields = srsFields(word)
        let updatedAt = word.updatedAt
        let tier = word.knowledgeTier
        signals = 0
        try store.recordGameMisses([word, word], now: now)
        var expected = activity
        expected.gameMissedIDs = [word.persistentModelID]
        XCTAssertEqual(repository.stored, expected)
        XCTAssertEqual(status(), statusBefore)
        XCTAssertEqual(srsFields(word), fields)
        XCTAssertEqual(word.updatedAt, updatedAt)
        XCTAssertEqual(word.knowledgeTier, tier)
        XCTAssertEqual(signals, 0)
        try store.recordGameMisses([], now: now)
        XCTAssertEqual(repository.stored, expected)
    }

    func testTodayBatchLeadsWithMissesInOrderCappedAtTenAndDedupesPending() throws {
        addDue(14)
        try pin(goal: 30)
        // The least overdue words would not be in the first ten without the lead.
        let missed = [words[1], words[0], words[2]]
        // One missed word is also pending: it must appear once.
        try store.recordPracticeAnswer(word: words[0], answer: .choice(isCorrect: false), exercise: .quiz,
                                       context: context, now: now)
        try store.recordGameMisses(missed, now: now)
        let plan = batch(goal: 30)
        XCTAssertEqual(plan.words.count, 10)
        XCTAssertEqual(plan.words.prefix(3).map(\.persistentModelID), missed.map(\.persistentModelID))
        XCTAssertEqual(Set(plan.words.map(\.persistentModelID)).count, plan.words.count)
    }

    func testFolderScopeLeadsOnlyWithItsMissesAndTheRestLeadAfterTheFilterIsCleared() throws {
        addDue(8)
        try pin()
        let inFolder = Array(words.prefix(4))
        let outside = words[7]
        try store.recordGameMisses([outside, words[3]], now: now)
        let folder = batch(scope: inFolder)
        XCTAssertEqual(folder.words.first?.persistentModelID, words[3].persistentModelID)
        XCTAssertFalse(folder.words.contains { $0.persistentModelID == outside.persistentModelID })
        let whole = batch()
        XCTAssertEqual(whole.words.prefix(2).map(\.persistentModelID), [outside, words[3]].map(\.persistentModelID),
                       "the whole workspace always leads with all misses")
    }

    func testMissesTurnBatchKindFromNoneToOffPlan() throws {
        let learned = addLearned(2)
        func kind() -> DailyPlan.BatchKind {
            store.batchKind(scopeWords: words, workspaceWords: words,
                            scopePlan: status(goal: nil).plan, slots: nil, includesCatalog: false,
                            catalogEntries: { _ in [] }, now: now)
        }
        XCTAssertEqual(kind(), .none)
        try store.recordGameMisses([learned[0]], now: now)
        XCTAssertEqual(kind(), .offPlan)
    }

    func testPlanAffectingAnswersClearTheMissButReinforcementDoesNot() throws {
        let list = addDue(4)
        try store.recordGameMisses(list, now: now)
        try store.review(.good, to: list[0], context: context, now: now)
        XCTAssertEqual(repository.stored?.gameMissedIDs?.count, 3)
        try store.recordPracticeAnswer(word: list[1], answer: .choice(isCorrect: true), exercise: .quiz,
                                       context: context, now: now)
        XCTAssertEqual(repository.stored?.gameMissedIDs?.count, 2)
        try store.recordPracticeAnswer(word: list[2], answer: .choice(isCorrect: true), exercise: .quiz,
                                       context: context, affectsPlan: false, now: now)
        XCTAssertEqual(repository.stored?.gameMissedIDs?.count, 2, "reinforcement leaves the list alone")
        try store.recordPracticeAnswer(word: list[2], answer: .choice(isCorrect: false), exercise: .listeningChoice,
                                       context: context, now: now)
        try store.recordPracticeAnswer(word: list[3], answer: .choice(isCorrect: false), exercise: .listeningChoice,
                                       context: context, now: now)
        XCTAssertNil(repository.stored?.gameMissedIDs, "an emptied list is stored as nil")
    }

    func testAMissedDueWordAnsweredGoodStillFillsAReviewSlot() throws {
        addDue(2)
        addNew(3)
        try pin()
        let word = words[0]
        try store.recordGameMisses([word], now: now)
        try store.review(.good, to: word, context: context, now: now)
        XCTAssertEqual(repository.stored?.dueTodayAnsweredIDs, [word.persistentModelID])
        XCTAssertEqual(status().progress.completed, 1)
    }

    func testActivityJSONWithoutGameListsDecodes() throws {
        let json = Data(#"{"day":0,"completedIDs":[],"pendingIDs":[]}"#.utf8)
        let activity = try JSONDecoder().decode(DailyActivity.self, from: json)
        XCTAssertNil(activity.gameMissedIDs)
        XCTAssertNil(activity.gameMasteredIDs)
    }

    func testANewDayClearsTheListsAndCredits() throws {
        let list = addDue(2)
        primeGreen(list[0])
        try green([list[0]])
        try store.recordGameMisses([list[1]], now: now)
        store.refresh(now: tomorrow)
        let later = store.batchKind(scopeWords: words, workspaceWords: words, scopePlan: status(goal: nil, at: tomorrow).plan,
                                    slots: nil, includesCatalog: false, catalogEntries: { _ in [] }, now: tomorrow)
        XCTAssertEqual(later, .plan, "both words are plain due reviews again")
        XCTAssertEqual(batch(at: tomorrow).words.count, 2)
    }
}
