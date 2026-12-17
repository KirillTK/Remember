import SwiftData
import XCTest
@testable import Remember

@MainActor
final class GuidedSessionTests: XCTestCase {
    private typealias Result = GuidedSession.CardResult
    private var container: ModelContainer!
    private var words: [Word] = []

    override func setUpWithError() throws {
        container = try ModelContainer(for: AppSchema.schema,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        words = (0..<12).map { Word(russian: "слово \($0)", polish: "slowo\($0)", side: .term) }
        words.forEach(container.mainContext.insert)
        try container.mainContext.save()
    }

    private func ids(_ indexes: [Int]) -> [PersistentIdentifier] { indexes.map { words[$0].persistentModelID } }

    private func result(_ index: Int, _ grade: ReviewGrade, new: Bool = false) -> Result {
        Result(wordID: words[index].persistentModelID, grade: grade, wasNew: new)
    }

    // MARK: Reinforcement words

    func testNewWordsComeFirst() {
        let results = [result(0, .again), result(1, .good, new: true), result(2, .easy, new: true)]
        XCTAssertEqual(GuidedSession.reinforcementWords(results), ids([1, 2, 0]))
    }

    func testWorstGradeWinsAndAgainThenGoodOutranksASingleHard() {
        let results = [result(0, .hard), result(1, .again), result(1, .good), result(2, .easy)]
        XCTAssertEqual(GuidedSession.reinforcementWords(results), ids([1, 0, 2]))
    }

    func testWasNewIsOrEdAcrossResultsOfTheSameWord() {
        let results = [result(0, .good), result(1, .good), result(0, .good, new: true)]
        XCTAssertEqual(GuidedSession.reinforcementWords(results), ids([0, 1]))
    }

    func testTiesKeepFirstGradedOrderAndWordsAreDistinct() {
        let results = [result(3, .good), result(1, .good), result(3, .good), result(2, .good)]
        XCTAssertEqual(GuidedSession.reinforcementWords(results), ids([3, 1, 2]))
    }

    func testLimitAndEmptyResults() {
        XCTAssertTrue(GuidedSession.reinforcementWords([]).isEmpty)
        let many = (0..<12).map { result($0, .good) }
        XCTAssertEqual(GuidedSession.reinforcementWords(many).count, 10)
        XCTAssertEqual(GuidedSession.reinforcementWords(many), ids(Array(0..<10)))
        XCTAssertEqual(GuidedSession.reinforcementWords(many, limit: 3).count, 3)
        XCTAssertTrue(GuidedSession.reinforcementWords(many, limit: 0).isEmpty)
    }

    // MARK: Quiz availability

    func testQuizPoolAddsAMissingGradedIDAndNeverCountsDuplicates() {
        XCTAssertEqual(GuidedSession.quizPoolCount(scopeWordIDs: ids([0, 1, 2]), gradedIDs: ids([3])), 4)
        XCTAssertEqual(GuidedSession.quizPoolCount(scopeWordIDs: ids([0, 1, 2]), gradedIDs: ids([0, 1, 1])), 3)
        XCTAssertEqual(GuidedSession.quizPoolCount(scopeWordIDs: ids([0, 0]), gradedIDs: []), 1)
        XCTAssertEqual(GuidedSession.quizPoolCount(scopeWordIDs: [], gradedIDs: []), 0)
    }

    func testQuizNeedsAPoolOfFour() {
        XCTAssertFalse(GuidedSession.isQuizAvailable(poolCount: 3))
        XCTAssertTrue(GuidedSession.isQuizAvailable(poolCount: 4))
        XCTAssertFalse(GuidedSession.estimatedQuizAvailable(scopeWordCount: 2, plannedIntros: 1))
        XCTAssertTrue(GuidedSession.estimatedQuizAvailable(scopeWordCount: 3, plannedIntros: 1))
        XCTAssertTrue(GuidedSession.estimatedQuizAvailable(scopeWordCount: 5, plannedIntros: 0))
    }

    // MARK: Hand-over and stages

    func testCardsHandOverOnlyWhenStartedWithNoCardNoBannerAndNotYetFinished() {
        func can(_ started: Bool = true, card: Bool = false, banner: Bool = false, done: Bool = false) -> Bool {
            GuidedSession.canFinishCards(sessionStarted: started, hasCurrentCard: card,
                                         isUndoBannerVisible: banner, didFinish: done)
        }
        XCTAssertTrue(can())
        XCTAssertFalse(can(false))
        XCTAssertFalse(can(card: true))
        XCTAssertFalse(can(banner: true))
        XCTAssertFalse(can(done: true))
    }

    func testStagesAfterCards() {
        XCTAssertEqual(GuidedSession.stagesAfterCards(wordCount: 0, quizAvailable: true), [.done])
        XCTAssertEqual(GuidedSession.stagesAfterCards(wordCount: 0, quizAvailable: false), [.done])
        XCTAssertEqual(GuidedSession.stagesAfterCards(wordCount: 3, quizAvailable: true),
                       [.quiz, .letters, .listening, .typing, .done])
        XCTAssertEqual(GuidedSession.stagesAfterCards(wordCount: 3, quizAvailable: false),
                       [.letters, .listening, .typing, .done])
    }

    func testHeaderStepsAreFiveOrFour() {
        XCTAssertEqual(GuidedSession.steps(quizAvailable: true), [.cards, .quiz, .letters, .listening, .typing])
        XCTAssertEqual(GuidedSession.steps(quizAvailable: false), [.cards, .letters, .listening, .typing])
        let steps = GuidedSession.steps(quizAvailable: true)
        XCTAssertEqual(steps.firstIndex(of: .quiz).map { $0 + 1 }, 2, "Викторина is step 2 of 5")
        XCTAssertEqual(steps.firstIndex(of: .letters).map { $0 + 1 }, 3)
        XCTAssertEqual(steps.firstIndex(of: .listening).map { $0 + 1 }, 4)
        XCTAssertEqual(GuidedSession.steps(quizAvailable: false).firstIndex(of: .letters).map { $0 + 1 }, 2)
        XCTAssertEqual(GuidedSession.steps(quizAvailable: false).firstIndex(of: .listening).map { $0 + 1 }, 3)
    }
}
