import SwiftData
import XCTest
@testable import Remember

final class DailyPlanTests: XCTestCase {
    func testOptionsAndDefaults() {
        XCTAssertEqual(DailyPlan.minuteOptions, [5, 10, 20, 30])
        XCTAssertEqual(DailyPlan.defaultMinutes, 10)
        XCTAssertEqual(DailyPlan.typicalMinutes, 10)
        XCTAssertTrue(DailyPlan.minuteOptions.allSatisfy(DailyPlan.isAllowed))
        XCTAssertFalse(DailyPlan.isAllowed(15))
    }

    func testNewWordGoalMapsAllowedMinutesOneToOne() {
        for minutes in DailyPlan.minuteOptions { XCTAssertEqual(DailyPlan.newWordGoal(minutes: minutes), minutes) }
        for invalid in [nil, 0, 15, 31, -5] as [Int?] { XCTAssertNil(DailyPlan.newWordGoal(minutes: invalid)) }
    }

    func testPlannedNewWordsHasNoBacklogRule() {
        XCTAssertNil(DailyPlan.plannedNewWords(goal: nil, introducedToday: 0))
        let planned = [0, 3, 5, 7].map { DailyPlan.plannedNewWords(goal: 5, introducedToday: $0) }
        XCTAssertEqual(planned, [5, 2, 0, 0], "goal 5, whatever the review load (there is no such parameter)")
    }

    func testSlotsSplitTheGoalInHalfWithSpillover() throws {
        func slots(_ goal: Int?, _ reviews: Int, _ available: Int) -> (Int, Int)? {
            DailyPlan.slots(goal: goal, reviewsAtPin: reviews, newAvailable: available).map { ($0.reviews, $0.new) }
        }
        XCTAssertTrue(try XCTUnwrap(slots(10, 40, 50)) == (5, 5))
        XCTAssertTrue(try XCTUnwrap(slots(10, 2, 50)) == (2, 8), "the spare of the review side goes to new words")
        XCTAssertTrue(try XCTUnwrap(slots(10, 0, 50)) == (0, 10))
        XCTAssertTrue(try XCTUnwrap(slots(10, 40, 0)) == (10, 0), "no new words: reviews fill the day")
        XCTAssertTrue(try XCTUnwrap(slots(10, 40, 2)) == (8, 2))
        XCTAssertTrue(try XCTUnwrap(slots(5, 40, 50)) == (2, 3), "the odd slot goes to new words")
        XCTAssertTrue(try XCTUnwrap(slots(30, 80, 100)) == (15, 15))
        XCTAssertTrue(try XCTUnwrap(slots(10, 0, 4)) == (0, 4), "M is below N when nothing else is available")
        XCTAssertTrue(try XCTUnwrap(slots(10, 3, 4)) == (3, 4))
        XCTAssertNil(slots(nil, 5, 5))
    }

    func testSlotProgressCapsEachSide() {
        let capped = DailyPlan.slotProgress(reviewSlots: 10, newSlots: 4, reviewsDone: 15, newDone: 9)
        XCTAssertEqual(capped.completed, 14)
        XCTAssertEqual(capped.total, 14)
        let partial = DailyPlan.slotProgress(reviewSlots: 6, newSlots: 10, reviewsDone: 2, newDone: 3)
        XCTAssertEqual(partial.completed, 5)
        XCTAssertEqual(partial.total, 16)
    }

    func testGrownNewSlotsGrowsOnlyWhileThePlanIsNotComplete() {
        func grown(_ current: Int, reviews: Int = 0, available: Int, completed: Int, total: Int) -> Int {
            DailyPlan.grownNewSlots(current: current, goal: 10, reviewSlots: reviews, newAvailable: available,
                                    completed: completed, total: total)
        }
        XCTAssertEqual(grown(3, available: 20, completed: 2, total: 3), 10)
        XCTAssertEqual(grown(3, reviews: 4, available: 20, completed: 2, total: 7), 6, "capped at N - reviewSlots")
        XCTAssertEqual(grown(3, available: 6, completed: 1, total: 3), 6)
        XCTAssertEqual(grown(3, available: 1, completed: 1, total: 3), 3, "never shrinks")
        XCTAssertEqual(grown(3, available: 20, completed: 3, total: 3), 3, "a complete plan keeps its slots")
        XCTAssertEqual(grown(0, available: 3, completed: 0, total: 0), 3, "an empty day still grows when words appear")
    }

    func testIsNewFollowsTheLearningStage() {
        let word = Word(russian: "кот", polish: "kot", side: .term, createdAt: .now)
        XCTAssertTrue(DailyPlan.isNew(word))
        word.repetitions = 1
        XCTAssertFalse(DailyPlan.isNew(word))
    }

    func testTone() {
        XCTAssertEqual(DailyPlan.tone(minutes: 5), .relaxed)
        XCTAssertEqual(DailyPlan.tone(minutes: 10), .typical)
        XCTAssertEqual(DailyPlan.tone(minutes: 20), .serious)
        XCTAssertEqual(DailyPlan.tone(minutes: 30), .intensive)
    }

    func testOldestFirstSortsByCreatedAtThenUUID() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let late = Word(russian: "a", polish: "a", side: .term, createdAt: base.addingTimeInterval(60))
        let early = Word(russian: "b", polish: "b", side: .term, createdAt: base)
        let tieA = Word(russian: "c", polish: "c", side: .term, createdAt: base)
        let tieB = Word(russian: "d", polish: "d", side: .term, createdAt: base)
        tieA.uuid = UUID(uuidString: "00000000-0000-0000-0000-000000000001")
        tieB.uuid = UUID(uuidString: "00000000-0000-0000-0000-000000000002")
        early.uuid = UUID(uuidString: "00000000-0000-0000-0000-000000000009")
        let sorted = DailyPlan.oldestFirst([late, tieB, early, tieA])
        XCTAssertEqual(sorted.map(\.polish), ["c", "d", "b", "a"])
    }

    // MARK: Guided session review cap

    private func due(_ name: String, daysOverdue: Double, created: Double = 0) -> Word {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let word = Word(russian: name, polish: name, side: .term, createdAt: base.addingTimeInterval(created))
        word.repetitions = 2
        word.dueDate = base.addingTimeInterval(-daysOverdue * 86_400)
        return word
    }

    func testSessionSizeIsTen() {
        XCTAssertEqual(DailyPlan.sessionSize, 10)
    }

    func testBatchCountsTakeReviewsFirstUpToTheSize() {
        XCTAssertEqual(DailyPlan.batchCounts(reviews: 14, own: 5, catalog: 5),
                       DailyPlan.BatchCounts(reviews: 10, own: 0, catalog: 0))
    }

    func testBatchCountsSplitFreeSlotsFiftyFiftyWithTheOddSlotToOwn() {
        XCTAssertEqual(DailyPlan.batchCounts(reviews: 7, own: 5, catalog: 5),
                       DailyPlan.BatchCounts(reviews: 7, own: 2, catalog: 1))
        XCTAssertEqual(DailyPlan.batchCounts(reviews: 0, own: 9, catalog: 9),
                       DailyPlan.BatchCounts(reviews: 0, own: 5, catalog: 5))
    }

    func testBatchCountsShortSideGivesItsSlots() {
        XCTAssertEqual(DailyPlan.batchCounts(reviews: 0, own: 2, catalog: 9),
                       DailyPlan.BatchCounts(reviews: 0, own: 2, catalog: 8))
        XCTAssertEqual(DailyPlan.batchCounts(reviews: 0, own: 9, catalog: 0),
                       DailyPlan.BatchCounts(reviews: 0, own: 9, catalog: 0))
        XCTAssertEqual(DailyPlan.batchCounts(reviews: 3, own: 0, catalog: 0),
                       DailyPlan.BatchCounts(reviews: 3, own: 0, catalog: 0))
        XCTAssertEqual(DailyPlan.batchCounts(reviews: 0, own: 4, catalog: 3).total, 7, "a short batch is not topped up")
    }

    func testBatchCountsClampNegatives() {
        XCTAssertEqual(DailyPlan.batchCounts(reviews: -3, own: -1, catalog: -2),
                       DailyPlan.BatchCounts(reviews: 0, own: 0, catalog: 0))
        XCTAssertEqual(DailyPlan.batchCounts(reviews: 2, own: -4, catalog: 3),
                       DailyPlan.BatchCounts(reviews: 2, own: 0, catalog: 3))
        XCTAssertEqual(DailyPlan.batchCounts(size: -5, reviews: 2, own: 2, catalog: 2).total, 0)
    }

    func testHeroAction() {
        XCTAssertEqual(DailyPlan.heroAction(planDone: false, completedToday: 0, batch: .plan), .start)
        XCTAssertEqual(DailyPlan.heroAction(planDone: false, completedToday: 3, batch: .plan), .continue)
        XCTAssertEqual(DailyPlan.heroAction(planDone: true, completedToday: 5, batch: .plan), .learnMore)
        XCTAssertEqual(DailyPlan.heroAction(planDone: true, completedToday: 5, batch: .extra), .learnMore)
        XCTAssertEqual(DailyPlan.heroAction(planDone: true, completedToday: 5, batch: .none), .freePractice)
        XCTAssertEqual(DailyPlan.heroAction(planDone: false, completedToday: 0, batch: .none), .freePractice)
        XCTAssertEqual(DailyPlan.heroAction(planDone: false, completedToday: 0, batch: .extra), .learnMore,
                       "a folder whose plan words are all elsewhere")
        XCTAssertEqual(DailyPlan.heroAction(planDone: false, completedToday: 4, batch: .extra), .learnMore)
        XCTAssertEqual(DailyPlan.heroAction(planDone: true, completedToday: 5, batch: .offPlan), .continue)
        XCTAssertEqual(DailyPlan.heroAction(planDone: false, completedToday: 0, batch: .offPlan), .continue,
                       "an empty plan with off-plan due words")
    }

    func testDayCardGainedWithinThePlan() {
        let card = DailyPlan.dayCard(beforeCompleted: 14, beforeTotal: 60, afterCompleted: 24, afterTotal: 60,
                                     gradedCorrectly: 10)
        XCTAssertEqual(card.start, 14.0 / 60)
        XCTAssertEqual(card.end, 24.0 / 60)
        XCTAssertEqual(card.result, .gained(10))
    }

    func testDayCardGoalReachedWhenThePlanCompletes() {
        let card = DailyPlan.dayCard(beforeCompleted: 50, beforeTotal: 60, afterCompleted: 60, afterTotal: 60,
                                     gradedCorrectly: 14)
        XCTAssertEqual(card.end, 1)
        XCTAssertEqual(card.result, .goalReached, "goal reached wins over beyond the plan")
    }

    func testDayCardBeyondThePlanOnlyWhenDone() {
        let beyond = DailyPlan.dayCard(beforeCompleted: 20, beforeTotal: 20, afterCompleted: 20, afterTotal: 20,
                                       gradedCorrectly: 10)
        XCTAssertEqual(beyond.start, 1)
        XCTAssertEqual(beyond.end, 1)
        XCTAssertEqual(beyond.result, .beyondPlan(10), "the plan was already done")
        let notDone = DailyPlan.dayCard(beforeCompleted: 3, beforeTotal: 5, afterCompleted: 3, afterTotal: 5,
                                        gradedCorrectly: 4)
        XCTAssertEqual(notDone.result, .none, "off-plan work on an open plan is not reported")
        let none = DailyPlan.dayCard(beforeCompleted: 5, beforeTotal: 5, afterCompleted: 5, afterTotal: 5,
                                     gradedCorrectly: 0)
        XCTAssertEqual(none.result, .none)
    }

    func testDayCardPriority() {
        let gained = DailyPlan.dayCard(beforeCompleted: 8, beforeTotal: 10, afterCompleted: 10, afterTotal: 10,
                                       gradedCorrectly: 5)
        XCTAssertEqual(gained.result, .goalReached)
        let both = DailyPlan.dayCard(beforeCompleted: 9, beforeTotal: 10, afterCompleted: 10, afterTotal: 10,
                                     gradedCorrectly: 6)
        XCTAssertEqual(both.result, .goalReached)
        let gain = DailyPlan.dayCard(beforeCompleted: 4, beforeTotal: 10, afterCompleted: 6, afterTotal: 10,
                                     gradedCorrectly: 9)
        XCTAssertEqual(gain.result, .gained(2), "gained beats beyond the plan")
    }

    func testDayCardAgainMayStepDown() {
        let card = DailyPlan.dayCard(beforeCompleted: 5, beforeTotal: 10, afterCompleted: 4, afterTotal: 10,
                                     gradedCorrectly: 0)
        XCTAssertEqual(card.end, 0.4)
        XCTAssertEqual(card.start, 0.4, "start is clamped to the end")
        XCTAssertEqual(card.result, .none)
    }

    func testDayCardStartNeverExceedsEnd() {
        let card = DailyPlan.dayCard(beforeCompleted: 10, beforeTotal: 10, afterCompleted: 10, afterTotal: 12,
                                     gradedCorrectly: 0)
        XCTAssertEqual(card.start, card.end)
        XCTAssertEqual(card.result, .none)
    }

    func testDayCardNoGainAndEmptyTotals() {
        XCTAssertEqual(DailyPlan.dayCard(beforeCompleted: 3, beforeTotal: 5, afterCompleted: 3, afterTotal: 5,
                                         gradedCorrectly: 0).result, .none)
        let empty = DailyPlan.dayCard(beforeCompleted: 0, beforeTotal: 0, afterCompleted: 0, afterTotal: 0,
                                      gradedCorrectly: 0)
        XCTAssertEqual(empty, DailyPlan.DayCard(start: 0, end: 0, result: .none))
    }

    func testReviewBatchTakesPendingFirstThenTheMostOverdue() {
        let a = due("a", daysOverdue: 1)
        let b = due("b", daysOverdue: 9)
        let c = due("c", daysOverdue: 5)
        let d = due("d", daysOverdue: 2)
        let batch = DailyPlan.reviewBatch([a, b, c, d], pendingIDs: [d.persistentModelID], limit: 3)
        XCTAssertEqual(batch.map(\.polish), ["d", "b", "c"])
    }

    func testReviewBatchBreaksTiesByCreatedAtAndHandlesTheLimits() {
        let newer = due("newer", daysOverdue: 3, created: 60)
        let older = due("older", daysOverdue: 3, created: 0)
        XCTAssertEqual(DailyPlan.reviewBatch([newer, older], pendingIDs: [], limit: 1).map(\.polish), ["older"])
        XCTAssertTrue(DailyPlan.reviewBatch([newer, older], pendingIDs: [], limit: 0).isEmpty)
        XCTAssertTrue(DailyPlan.reviewBatch([newer, older], pendingIDs: [], limit: -2).isEmpty)
        XCTAssertEqual(DailyPlan.reviewBatch([newer, older], pendingIDs: [], limit: 9).map(\.polish),
                       ["older", "newer"])
    }

    func testReviewBatchServesNotLearnedBeforeLearnedAndKeepsPendingFirst() {
        let learned = due("learned", daysOverdue: 9)
        KnowledgeProgressService.markKnown(learned)
        let learning = due("learning", daysOverdue: 2)
        let pendingLearned = due("pending", daysOverdue: 1)
        KnowledgeProgressService.markKnown(pendingLearned)
        XCTAssertEqual(DailyPlan.reviewBatch([learned, learning], pendingIDs: [], limit: 1).map(\.polish), ["learning"])
        XCTAssertEqual(DailyPlan.reviewBatch([learned, learning, pendingLearned],
                                             pendingIDs: [pendingLearned.persistentModelID], limit: 2).map(\.polish),
                       ["pending", "learning"])
    }

    // MARK: Word games

    @MainActor
    func testLeadingGameMissesRules() throws {
        let container = try ModelContainer(for: AppSchema.schema,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let words = (0..<14).map { Word(russian: "r\($0)", polish: "p\($0)", side: .term) }
        words.forEach(container.mainContext.insert)
        let batch = Array(words[0..<6])
        let intros = [CatalogFixtures.entry("a"), CatalogFixtures.entry("b"), CatalogFixtures.entry("c")]

        let untouched = DailyPlan.leadingGameMisses(missed: [], words: batch, intros: intros, kind: .plan)
        XCTAssertEqual(untouched.words, batch)
        XCTAssertEqual(untouched.intros.count, 3)
        XCTAssertEqual(untouched.kind, .plan)

        // Misses lead in their order; a missed word that is in the batch is not repeated.
        let lead = DailyPlan.leadingGameMisses(missed: [words[3], words[10]], words: batch, intros: [], kind: .plan)
        XCTAssertEqual(lead.words.map(\.persistentModelID),
                       [words[3], words[10], words[0], words[1], words[2], words[4], words[5]].map(\.persistentModelID))

        // Capped at the session size; intros fill only the remaining room.
        let capped = DailyPlan.leadingGameMisses(missed: Array(words[6..<14]), words: batch, intros: intros, kind: .plan)
        XCTAssertEqual(capped.words.count, 10)
        XCTAssertEqual(capped.words.prefix(8).map(\.persistentModelID), words[6..<14].map(\.persistentModelID))
        XCTAssertTrue(capped.intros.isEmpty)
        let room = DailyPlan.leadingGameMisses(missed: [words[6]], words: Array(batch.prefix(3)), intros: intros,
                                               kind: .plan)
        XCTAssertEqual(room.words.count, 4)
        XCTAssertEqual(room.intros.count, 3, "10 - 4 leaves room for all three")
        let tight = DailyPlan.leadingGameMisses(missed: [words[6]], words: Array(batch.prefix(3)), intros: intros,
                                                kind: .plan, limit: 5)
        XCTAssertEqual(tight.intros.count, 1)

        // Kind mapping: none becomes offPlan only when misses exist.
        XCTAssertEqual(DailyPlan.leadingGameMisses(missed: [words[1]], words: [], intros: [], kind: .none).kind, .offPlan)
        XCTAssertEqual(DailyPlan.leadingGameMisses(missed: [], words: [], intros: [], kind: .none).kind, .none)
        for kind in [DailyPlan.BatchKind.plan, .offPlan, .extra] {
            XCTAssertEqual(DailyPlan.leadingGameMisses(missed: [words[1]], words: batch, intros: [], kind: kind).kind, kind)
        }
    }

    func testCreditedProgressCapsAtTheTotalAndReportsTheExcess() {
        XCTAssertEqual(DailyPlan.creditedProgress(slotCompleted: 2, total: 10, gameCredits: 1).completed, 3)
        XCTAssertEqual(DailyPlan.creditedProgress(slotCompleted: 2, total: 10, gameCredits: 1).beyondPlan, 0)
        let capped = DailyPlan.creditedProgress(slotCompleted: 4, total: 5, gameCredits: 3)
        XCTAssertEqual(capped.completed, 5)
        XCTAssertEqual(capped.beyondPlan, 2)
        let none = DailyPlan.creditedProgress(slotCompleted: 0, total: 0, gameCredits: 0)
        XCTAssertEqual(none.completed, 0)
        XCTAssertEqual(none.beyondPlan, 0)
    }
}
