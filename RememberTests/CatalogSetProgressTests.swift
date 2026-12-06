import XCTest
@testable import Remember

final class CatalogSetProgressTests: XCTestCase {
    private typealias F = CatalogFixtures

    private let food = CatalogSetKey(level: .a1, topic: .food)
    private let home = CatalogSetKey(level: .a1, topic: .home)

    private var catalog: PairCatalog {
        F.catalog([F.entry("water", topic: .food, rank: 1, term: "woda"),
                   F.entry("house", topic: .home, rank: 2, term: "dom"),
                   F.entry("bread", topic: .food, rank: 3, term: "chleb"),
                   F.entry("misc", topic: .other, rank: 4, term: "rzecz"),
                   F.entry("apple", topic: .food, rank: 5, term: "jabłko")])
    }

    private func word(_ term: String, entryID: String? = nil, interval: Double = 0, repetitions: Int = 0,
                      graded: Bool = false, deleted: Bool = false, age: TimeInterval = 0) -> Word {
        let word = catalogWord(term, entryID: entryID, deleted: deleted)
        word.createdAt = word.createdAt.addingTimeInterval(age)
        word.intervalDays = interval
        word.repetitions = repetitions
        if graded { word.lastReviewGradeRawValue = ReviewGrade.good.rawValue }
        if interval >= StudyProgress.learnedThresholdDays { word.knowledgeTier = KnowledgeProgressService.maximumTier }
        return word
    }

    private func status(_ words: [Word], entry: String, set: CatalogSetKey = CatalogSetKey(level: .a1, topic: .food))
        -> CatalogSetStatus? {
        CatalogSetProgress.items(catalog, set: set, workspaceWords: words).first { $0.id == entry }?.status
    }

    // MARK: items

    func testItemsAreTheSetsEntriesInRankOrder() {
        let items = CatalogSetProgress.items(catalog, set: food, workspaceWords: [])
        XCTAssertEqual(items.map(\.id), ["water", "bread", "apple"])
        XCTAssertTrue(items.allSatisfy { $0.status == .new && $0.word == nil })
    }

    func testAnEntryMatchesByCatalogEntryID() {
        let owned = word("something else", entryID: "water", interval: 30)
        let item = CatalogSetProgress.items(catalog, set: food, workspaceWords: [owned]).first
        XCTAssertEqual(item?.word, owned)
        XCTAssertEqual(item?.status, .known)
    }

    func testAManualWordMatchesByTerm() {
        XCTAssertEqual(status([word("Woda", interval: 30)], entry: "water"), .known)
        XCTAssertEqual(status([word("woda", repetitions: 1, graded: true)], entry: "water"), .learning)
    }

    func testGermanTermsMatchWithoutTheArticle() {
        let german = F.catalog([F.entry("haus", topic: .home, term: "das Haus"),
                                F.entry("hund", topic: .home, term: "Hund")], term: "de")
        let words = [word("Haus", interval: 30), word("der Hund", interval: 30)]
        let items = CatalogSetProgress.items(german, set: home, workspaceWords: words)
        XCTAssertEqual(items.map(\.status), [.known, .known])
    }

    func testAnIDMatchBeatsATermMatch() {
        let manual = word("woda", interval: 30, age: -100)
        let owned = word("other", entryID: "water", repetitions: 1, graded: true)
        let item = CatalogSetProgress.items(catalog, set: food, workspaceWords: [manual, owned]).first
        XCTAssertEqual(item?.word, owned)
        XCTAssertEqual(item?.status, .learning)
    }

    func testTheOldestTermMatchWinsWhenSeveralMatch() {
        let older = word("woda", interval: 30, age: -100)
        let newer = word("woda", repetitions: 1, graded: true, age: -10)
        XCTAssertEqual(CatalogSetProgress.items(catalog, set: food, workspaceWords: [newer, older]).first?.word, older)
    }

    func testASoftDeletedWordGivesNewStatus() {
        let deleted = word("woda", entryID: "water", interval: 30, deleted: true)
        XCTAssertEqual(status([deleted], entry: "water"), .new)
        XCTAssertEqual(CatalogSetProgress.summaries(catalog, workspaceWords: [deleted]).first { $0.set == food }?.met, 0)
    }

    func testALearnedButNeverGradedWordIsLearning() {
        XCTAssertEqual(status([word("woda", entryID: "water")], entry: "water"), .learning)
    }

    func testTheKnownThresholdIsTwentyOneDays() {
        XCTAssertEqual(status([word("woda", entryID: "water", interval: 21, repetitions: 3)], entry: "water"), .known)
        XCTAssertEqual(status([word("woda", entryID: "water", interval: 20, repetitions: 3)], entry: "water"), .learning)
    }

    // MARK: summaries and sets

    func testSummariesCountMetKnownAndLearning() throws {
        let words = [word("woda", entryID: "water", interval: 30, repetitions: 3),
                     word("chleb", entryID: "bread", repetitions: 1, graded: true)]
        let summary = try XCTUnwrap(CatalogSetProgress.summaries(catalog, workspaceWords: words).first { $0.set == food })
        XCTAssertEqual([summary.total, summary.met, summary.known, summary.learning, summary.new], [3, 2, 1, 1, 1])
    }

    func testMetEqualsThePlannersMetCountForEveryTopic() {
        let words = [word("woda", entryID: "water"), word("dom"), word("zzz", entryID: "bread", deleted: true),
                     word("rzecz", interval: 30)]
        let presence = CatalogPlanner.presence(workspaceWords: words, termCode: "pl")
        for summary in CatalogSetProgress.summaries(catalog, workspaceWords: words) {
            XCTAssertEqual(summary.met, CatalogPlanner.metCount(catalog, topic: summary.set.topic, presence: presence),
                           summary.set.rawValue)
        }
    }

    func testSetsListOnlyTopicsWithEntriesAndOtherLast() {
        XCTAssertEqual(CatalogSetProgress.sets(catalog).map(\.rawValue),
                       ["a1.food", "a1.home", "a1.other"])
        let twoLevels = F.catalog([F.entry("a", topic: .other, level: .a1), F.entry("b", topic: .home, level: .a1),
                                   F.entry("c", topic: .food, level: .a2)])
        XCTAssertEqual(CatalogSetProgress.sets(twoLevels).map(\.rawValue), ["a1.food", "a1.home", "a1.other"])
    }

    func testLevelsShareTheTopicSetWithA1First() {
        let mixed = F.catalog([F.entry("a2low", topic: .food, rank: 1, level: .a2),
                               F.entry("a1high", topic: .food, rank: 50, level: .a1),
                               F.entry("a2home", topic: .home, rank: 2, level: .a2)])
        let food = CatalogSetKey(topic: .food)
        XCTAssertEqual(CatalogSetProgress.sets(mixed).map(\.rawValue), ["a1.food", "a1.home"])
        XCTAssertEqual(CatalogSetProgress.items(mixed, set: food, workspaceWords: []).map(\.entry.id), ["a1high", "a2low"])
        XCTAssertEqual(CatalogPlanner.next(mixed, presence: .init(), topics: [], set: food, limit: 5).map(\.id),
                       ["a1high", "a2low"])
    }

    // MARK: carousel order

    private func summary(_ topic: WordCategory, met: Int = 0) -> CatalogSetSummary {
        CatalogSetSummary(set: CatalogSetKey(level: .a1, topic: topic), total: 5, met: met, known: 0, learning: met)
    }

    func testCarouselOrdersSelectedThenStartedThenTheRestKeepingInputOrder() {
        let input = [summary(.food), summary(.home, met: 2), summary(.travel), summary(.nature, met: 1),
                     summary(.people)]
        XCTAssertEqual(CatalogSetProgress.carouselOrder(input, selected: [.travel]).map(\.set.topic),
                       [.travel, .home, .nature, .food, .people])
        XCTAssertEqual(CatalogSetProgress.carouselOrder(input, selected: []).map(\.set.topic),
                       [.home, .nature, .food, .travel, .people], "an empty selection ranks started sets first")
    }

    func testOtherIsAlwaysLastEvenWhenSelectedOrStarted() {
        let input = [summary(.other, met: 3), summary(.food), summary(.home, met: 1)]
        XCTAssertEqual(CatalogSetProgress.carouselOrder(input, selected: [.food]).map(\.set.topic),
                       [.food, .home, .other])
        XCTAssertEqual(CatalogSetProgress.carouselOrder(input, selected: [.other]).map(\.set.topic).last, .other)
    }

    // MARK: action

    func testActionPrefersLearnThenReviewThenDone() {
        XCTAssertEqual(CatalogSetProgress.action(availableEntries: 2, dueWords: 4), .learn)
        XCTAssertEqual(CatalogSetProgress.action(availableEntries: 0, dueWords: 4), .review(4))
        XCTAssertEqual(CatalogSetProgress.action(availableEntries: 0, dueWords: 0), .done)
    }
}
