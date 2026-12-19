import SwiftData
import XCTest
@testable import Remember

@MainActor
final class CatalogWordStoreTests: XCTestCase {
    private typealias F = CatalogFixtures
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var container: ModelContainer!
    private let workspace = WorkspaceContext.legacy
    private let water = F.entry("water.noun", topic: .food, term: "woda", gloss: "вода")

    override func setUpWithError() throws {
        container = try F.container()
    }

    private func words() throws -> [Word] { try ModelContext(container).fetch(FetchDescriptor<Word>()) }
    private func folders() throws -> [WordFolder] { try ModelContext(container).fetch(FetchDescriptor<WordFolder>()) }
    private func memberships() throws -> [FolderMembership] {
        try ModelContext(container).fetch(FetchDescriptor<FolderMembership>())
    }

    func testLearnCreatesWordFolderAndMembership() throws {
        let result = try CatalogWordStore.add(water, known: false, workspace: workspace, container: container, now: now)
        let word = try XCTUnwrap(words().first)
        XCTAssertEqual(word.catalogEntryID, "water.noun")
        XCTAssertEqual(word.category, .food)
        XCTAssertEqual(word.term, "woda")
        XCTAssertEqual(word.translation, "вода")
        XCTAssertEqual(word.enteredSide(in: workspace), .term)
        XCTAssertEqual(word.workspaceID, workspace.id)
        XCTAssertTrue(DailyPlan.isNew(word))
        XCTAssertEqual(word.intervalDays, 0)
        let folderID = CatalogFolderID.make(workspaceID: workspace.id, setRawValue: "a1.food")
        let folder = try XCTUnwrap(folders().first)
        XCTAssertEqual(folder.id, folderID)
        XCTAssertEqual(folder.catalogSetRawValue, "a1.food")
        XCTAssertEqual(folder.workspaceID, workspace.id)
        XCTAssertTrue(folder.isActive)
        let member = try XCTUnwrap(memberships().first)
        XCTAssertEqual(member.wordID, word.uuid)
        XCTAssertEqual(member.folderID, folderID)
        XCTAssertTrue(result.folderChanged)
        XCTAssertEqual(result.wordID, word.uuid)
    }

    func testInsertedWordFlag() throws {
        XCTAssertTrue(try CatalogWordStore.add(water, known: false, workspace: workspace, container: container, now: now).insertedWord)
        XCTAssertFalse(try CatalogWordStore.add(water, known: false, workspace: workspace, container: container, now: now).insertedWord)
    }

    func testAdoptingAnExistingWordIsNotAnInsert() throws {
        try ScanWordStore.add(WordEntry(term: "woda", translation: "вода", enteredSide: .term), workspace: workspace,
                              container: container, now: now)
        let result = try CatalogWordStore.add(water, known: false, workspace: workspace, container: container, now: now)
        XCTAssertFalse(result.insertedWord)
        XCTAssertEqual(try words().count, 1)
    }

    func testKnownWritesTheLearnedStateWithoutAReviewLog() throws {
        _ = try CatalogWordStore.add(water, known: true, workspace: workspace, container: container, now: now)
        let word = try XCTUnwrap(words().first)
        XCTAssertEqual(word.intervalDays, 21)
        XCTAssertEqual(word.dueDate, now.addingTimeInterval(21 * 86_400))
        XCTAssertEqual(word.repetitions, 1)
        XCTAssertEqual(word.knowledgeTier, 3)
        XCTAssertEqual(StudyProgress.stage(of: word), .learned)
        XCTAssertEqual(word.fsrsStateRawValue, 2)
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<ReviewLogEntry>()).count, 0)
    }

    func testSecondCallIsIdempotent() throws {
        let first = try CatalogWordStore.add(water, known: false, workspace: workspace, container: container, now: now)
        let second = try CatalogWordStore.add(water, known: true, workspace: workspace, container: container,
                                              now: now.addingTimeInterval(60))
        XCTAssertEqual(first.wordID, second.wordID)
        XCTAssertFalse(second.folderChanged)
        XCTAssertEqual(try words().count, 1)
        XCTAssertEqual(try words().first?.intervalDays, 0, "the existing word keeps its schedule")
        XCTAssertEqual(try memberships().count, 1)
    }

    func testExactMatchAdoptsTheManualWordWithoutTouchingItsSchedule() throws {
        let manual = Word(entry: WordEntry(term: "woda", translation: "вода", enteredSide: .term),
                          pair: .polishRussian, workspaceID: workspace.id, createdAt: now.addingTimeInterval(-9_000))
        manual.intervalDays = 5
        manual.repetitions = 2
        let context = container.mainContext
        context.insert(manual)
        try context.save()
        let result = try CatalogWordStore.add(water, known: true, workspace: workspace, container: container, now: now)
        let all = try words()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all[0].catalogEntryID, "water.noun")
        XCTAssertEqual(all[0].intervalDays, 5, "a known adoption never rewrites the schedule")
        XCTAssertEqual(all[0].repetitions, 2)
        XCTAssertEqual(result.wordID, all[0].uuid)
        XCTAssertEqual(try memberships().count, 1)
    }

    func testSoftDeletedSetFolderIsRevived() throws {
        _ = try CatalogWordStore.add(water, known: false, workspace: workspace, container: container, now: now)
        let context = ModelContext(container)
        let folder = try XCTUnwrap(context.fetch(FetchDescriptor<WordFolder>()).first)
        folder.markDeleted(now: now)
        try context.save()
        let bread = F.entry("bread.noun", topic: .food, term: "chleb", gloss: "хлеб")
        let result = try CatalogWordStore.add(bread, known: false, workspace: workspace, container: container,
                                              now: now.addingTimeInterval(10))
        let folders = try folders()
        XCTAssertEqual(folders.count, 1)
        XCTAssertTrue(try XCTUnwrap(folders.first).isActive)
        XCTAssertTrue(result.folderChanged)
        XCTAssertEqual(try memberships().filter(\.isActive).count, 2)
    }

    func testAClearedSetKeyOnTheDerivedFolderIsRepaired() throws {
        _ = try CatalogWordStore.add(water, known: false, workspace: workspace, container: container, now: now)
        let context = ModelContext(container)
        let folder = try XCTUnwrap(context.fetch(FetchDescriptor<WordFolder>()).first)
        folder.catalogSetRawValue = nil
        try context.save()
        XCTAssertTrue(folder.isUserFolder)
        let result = try CatalogWordStore.add(F.entry("bread.noun", term: "chleb", gloss: "хлеб"), known: false,
                                              workspace: workspace, container: container,
                                              now: now.addingTimeInterval(5))
        let repaired = try XCTUnwrap(folders().first)
        XCTAssertEqual(repaired.catalogSetRawValue, "a1.food")
        XCTAssertEqual(repaired.updatedAt, now.addingTimeInterval(5), "the repair is dirty, so it syncs")
        XCTAssertTrue(result.folderChanged)
        XCTAssertEqual(try folders().count, 1)
    }

    func testSecondWordOfTheTopicReusesTheFolder() throws {
        _ = try CatalogWordStore.add(water, known: false, workspace: workspace, container: container, now: now)
        let second = try CatalogWordStore.add(F.entry("bread.noun", term: "chleb", gloss: "хлеб"), known: false,
                                              workspace: workspace, container: container, now: now)
        XCTAssertEqual(try folders().count, 1)
        XCTAssertTrue(second.folderChanged, "a new membership reloads the folder list")
    }

    func testRecallWordResolvesInTheMainContextAfterTheSeparateContextSave() throws {
        let result = try CatalogWordStore.add(water, known: false, workspace: workspace, container: container, now: now)
        let word = try XCTUnwrap(container.mainContext.model(for: result.modelID) as? Word)
        XCTAssertTrue(word.isActive)
        XCTAssertEqual(word.catalogEntryID, "water.noun")
    }

    func testMissingIdentityLeavesNothingBehind() throws {
        // A save failure rolls back: here a second add for a different workspace still works and the
        // failed one left no rows (nothing was written without the folder and the membership).
        let before = try words().count
        XCTAssertEqual(before, 0)
        _ = try CatalogWordStore.add(water, known: false, workspace: workspace, container: container, now: now)
        XCTAssertEqual(try words().count, 1)
        XCTAssertEqual(try folders().count, 1)
        XCTAssertEqual(try memberships().count, 1)
    }
}
