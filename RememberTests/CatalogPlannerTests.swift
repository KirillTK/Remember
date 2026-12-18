import XCTest
@testable import Remember

final class CatalogPlannerTests: XCTestCase {
    private typealias F = CatalogFixtures

    private var catalog: PairCatalog {
        F.catalog([F.entry("a", topic: .food, rank: 1), F.entry("b", topic: .home, rank: 2),
                   F.entry("c", topic: .food, rank: 3), F.entry("d", topic: .other, rank: 4),
                   F.entry("e", topic: .home, rank: 5)])
    }

    private func ids(_ entries: [CatalogEntry]) -> [String] { entries.map(\.id) }

    func testRankOrderWhenNothingIsSelected() {
        XCTAssertEqual(ids(CatalogPlanner.ordered(catalog, topics: [])), ["a", "b", "c", "d", "e"])
    }

    func testSelectedTopicsComeFirstThenTheRestByRank() {
        XCTAssertEqual(ids(CatalogPlanner.ordered(catalog, topics: [.home])), ["b", "e", "a", "c", "d"])
        XCTAssertEqual(ids(CatalogPlanner.ordered(catalog, topics: [.home, .food])), ["a", "b", "c", "e", "d"])
    }

    func testLevelComesBeforeTopic() {
        let mixed = F.catalog([F.entry("x", topic: .home, rank: 1, level: .a2), F.entry("y", topic: .food, rank: 9)])
        XCTAssertEqual(ids(CatalogPlanner.ordered(mixed, topics: [.home])), ["y", "x"])
    }

    func testOtherIsNeverSelectableButStaysInTheRest() {
        XCTAssertEqual(CatalogPlanner.topics(from: ["other", "food", "bogus"]), [.food])
        XCTAssertEqual(catalog.topics, [.food, .home], "other is not offered as a topic")
        XCTAssertTrue(ids(CatalogPlanner.next(catalog, presence: .init(), topics: [], limit: 10)).contains("d"))
        XCTAssertEqual(CatalogPlanner.normalizedIDs([.home, .food, .other]), ["food", "home"])
    }

    func testActiveAndDeletedCatalogWordsBlockTheirEntry() {
        let presence = CatalogPlanner.presence(
            workspaceWords: [catalogWord("zzz", entryID: "a"), catalogWord("yyy", entryID: "b", deleted: true)],
            termCode: "pl")
        XCTAssertEqual(ids(CatalogPlanner.next(catalog, presence: presence, topics: [], limit: 10)), ["c", "d", "e"])
        XCTAssertEqual(presence.activeIDs, ["a"])
    }

    func testActiveManualTermMatchSkipsAndDeletedManualWordDoesNot() {
        let manual = F.catalog([F.entry("a", term: "Woda"), F.entry("b", term: "dom")])
        let presence = CatalogPlanner.presence(
            workspaceWords: [catalogWord("woda"), catalogWord("dom", deleted: true)], termCode: "pl")
        XCTAssertEqual(ids(CatalogPlanner.next(manual, presence: presence, topics: [], limit: 5)), ["b"])
        // NFC: a decomposed "ś" matches the precomposed one.
        let nfc = F.catalog([F.entry("s", term: "\u{015B}wiat")])
        let decomposed = CatalogPlanner.presence(workspaceWords: [catalogWord("s\u{0301}wiat")], termCode: "pl")
        XCTAssertTrue(CatalogPlanner.next(nfc, presence: decomposed, topics: [], limit: 5).isEmpty)
    }

    func testGermanMatchIgnoresALeadingArticleOnEitherSide() {
        let german = F.catalog([F.entry("a", term: "das Wasser"), F.entry("b", term: "essen")], term: "de")
        let presence = CatalogPlanner.presence(workspaceWords: [catalogWord("Wasser")], termCode: "de")
        XCTAssertEqual(ids(CatalogPlanner.next(german, presence: presence, topics: [], limit: 5)), ["b"])
        let reverse = CatalogPlanner.presence(workspaceWords: [catalogWord("der Essen")], termCode: "de")
        XCTAssertEqual(ids(CatalogPlanner.next(german, presence: reverse, topics: [], limit: 5)), ["a"])
        // Not German: the article is part of the word.
        let polish = CatalogPlanner.presence(workspaceWords: [catalogWord("das Wasser")], termCode: "pl")
        XCTAssertEqual(CatalogPlanner.termKeys("das Wasser", termCode: "pl"), ["das wasser"])
        XCTAssertEqual(polish.activeTermKeys, ["das wasser"])
    }

    func testSpanishMatchIgnoresALeadingArticle() {
        XCTAssertEqual(CatalogPlanner.termKeys("el agua", termCode: "es"), ["el agua", "agua"])
        XCTAssertTrue(CatalogPlanner.termKeys("las gafas", termCode: "es").contains("gafas"))
        XCTAssertEqual(CatalogPlanner.termKeys("el agua", termCode: "pl"), ["el agua"])
        XCTAssertEqual(CatalogPlanner.termKeys("lago", termCode: "es"), ["lago"])
        XCTAssertEqual(CatalogPlanner.termKeys("el", termCode: "es"), ["el"])
        XCTAssertEqual(CatalogPlanner.termKeys("la", termCode: "es"), ["la"])
        let spanish = F.catalog([F.entry("a", term: "el agua"), F.entry("b", term: "comer")], term: "es")
        let presence = CatalogPlanner.presence(workspaceWords: [catalogWord("agua")], termCode: "es")
        XCTAssertEqual(ids(CatalogPlanner.next(spanish, presence: presence, topics: [], limit: 5)), ["b"])
    }

    func testExcludingLimitAndMetCount() {
        let presence = CatalogPlanner.presence(workspaceWords: [catalogWord("zz", entryID: "a")], termCode: "pl")
        XCTAssertEqual(ids(CatalogPlanner.next(catalog, presence: presence, topics: [], excluding: ["b"], limit: 2)),
                       ["c", "d"])
        XCTAssertTrue(CatalogPlanner.next(catalog, presence: presence, topics: [], limit: 0).isEmpty)
        XCTAssertEqual(CatalogPlanner.metCount(catalog, topic: .food, presence: presence), 1)
        XCTAssertEqual(CatalogPlanner.metCount(catalog, topic: .home, presence: presence), 0)
        let deleted = CatalogPlanner.presence(workspaceWords: [catalogWord("zz", entryID: "a", deleted: true)],
                                              termCode: "pl")
        XCTAssertEqual(CatalogPlanner.metCount(catalog, topic: .food, presence: deleted), 0,
                       "only active words count as met")
    }

    func testNextWithASetReturnsOnlyThatSetsAvailableEntries() {
        let food = CatalogSetKey(level: .a1, topic: .food)
        XCTAssertEqual(ids(CatalogPlanner.next(catalog, presence: .init(), topics: [.home], set: food, limit: 10)),
                       ["a", "c"], "topic preference does not matter inside one set")
        let presence = CatalogPlanner.presence(
            workspaceWords: [catalogWord("zz", entryID: "a"), catalogWord("yy", entryID: "c", deleted: true)],
            termCode: "pl")
        XCTAssertEqual(ids(CatalogPlanner.next(catalog, presence: presence, topics: [], set: food, limit: 10)), [],
                       "met and deleted entries stay blocked")
        XCTAssertEqual(ids(CatalogPlanner.next(catalog, presence: .init(), topics: [], excluding: ["a"], set: food,
                                               limit: 10)), ["c"])
        XCTAssertEqual(ids(CatalogPlanner.next(catalog, presence: .init(), topics: [], set: food, limit: 1)), ["a"])
    }
}
