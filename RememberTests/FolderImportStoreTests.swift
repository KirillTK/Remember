import SwiftData
import XCTest
@testable import Remember

@MainActor
final class FolderImportStoreTests: XCTestCase {
    private var container: ModelContainer!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        container = try ModelContainer(for: AppSchema.schema,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func shared(_ words: [(String, String)], name: String = "Food") -> SharedFolder {
        SharedFolder(name: name, termCode: "pl", translationCode: "ru",
                     words: words.map { SharedWord(term: $0.0, translation: $0.1, side: .term, topic: .food) })
    }

    private func fetch<T: PersistentModel>(_ type: T.Type) throws -> [T] {
        try ModelContext(container).fetch(FetchDescriptor<T>())
    }

    func testCreatesFolderWithWordsAndMemberships() throws {
        let result = try FolderImportStore.importFolder(shared([("ser", "сыр"), ("ryba", "рыба")]),
                                                        workspace: .legacy, container: container, now: now)
        XCTAssertEqual(result.insertedWords, 2)
        XCTAssertEqual(result.reusedWords, 0)
        let folder = try XCTUnwrap(fetch(WordFolder.self).first)
        XCTAssertEqual(folder.id, result.folderID)
        XCTAssertEqual(folder.name, "Food")
        XCTAssertEqual(try fetch(Word.self).count, 2)
        XCTAssertEqual(try fetch(FolderMembership.self).filter { $0.isActive && $0.folderID == folder.id }.count, 2)
        XCTAssertEqual(try fetch(Word.self).first?.category, .food)
    }

    func testExistingWordIsReusedUntouchedAndKeepsOtherMemberships() throws {
        let context = ModelContext(container)
        let existing = Word(entry: WordEntry(term: "ser", translation: "сыр", enteredSide: .term),
                            pair: .polishRussian, workspaceID: WorkspaceID.legacy, createdAt: now, category: .other)
        existing.repetitions = 4
        existing.dueDate = now.addingTimeInterval(86_400 * 9)
        existing.fsrsStability = 12.5
        context.insert(existing)
        let other = WordFolder(name: "Other")
        other.workspaceID = WorkspaceID.legacy
        context.insert(other)
        context.insert(FolderMembership(wordID: try XCTUnwrap(existing.uuid), folderID: other.id,
                                        workspaceID: WorkspaceID.legacy, createdAt: now))
        try context.save()
        let before = (existing.uuid, existing.dueDate, existing.fsrsStability, existing.updatedAt)

        let result = try FolderImportStore.importFolder(shared([(" SER ", "сыр"), ("ryba", "рыба")]),
                                                        workspace: .legacy, container: container, now: now.addingTimeInterval(5))
        XCTAssertEqual(result.insertedWords, 1)
        XCTAssertEqual(result.reusedWords, 1)
        let words = try fetch(Word.self)
        XCTAssertEqual(words.count, 2)
        let kept = try XCTUnwrap(words.first { $0.uuid == before.0 })
        XCTAssertEqual(kept.dueDate, before.1)
        XCTAssertEqual(kept.fsrsStability, before.2)
        XCTAssertEqual(kept.updatedAt, before.3)
        XCTAssertEqual(kept.category, .other, "the snapshot topic does not overwrite")
        let active = try fetch(FolderMembership.self).filter(\.isActive)
        XCTAssertEqual(active.filter { $0.folderID == other.id }.count, 1)
        XCTAssertEqual(active.filter { $0.folderID == result.folderID }.count, 2)
    }

    func testDuplicatesInsideTheSnapshotCountOnce() throws {
        let result = try FolderImportStore.importFolder(shared([("ser", "сыр"), ("Ser", "Сыр")]),
                                                        workspace: .legacy, container: container, now: now)
        XCTAssertEqual(try fetch(Word.self).count, 1)
        XCTAssertEqual(try fetch(FolderMembership.self).count, 1)
        XCTAssertEqual(result.insertedWords, 1)
    }

    func testSoftDeletedMatchIsNotReused() throws {
        let context = ModelContext(container)
        let gone = Word(entry: WordEntry(term: "ser", translation: "сыр", enteredSide: .term),
                        pair: .polishRussian, workspaceID: WorkspaceID.legacy, createdAt: now)
        gone.markDeleted(now: now)
        context.insert(gone)
        try context.save()
        _ = try FolderImportStore.importFolder(shared([("ser", "сыр")]), workspace: .legacy, container: container, now: now)
        XCTAssertEqual(try fetch(Word.self).filter(\.isActive).count, 1)
        XCTAssertEqual(try fetch(Word.self).count, 2)
    }

    func testNameCollisionsGetTheFirstFreeNumber() throws {
        let words = [("ser", "сыр")]
        for expected in ["Food", "Food 2", "Food 3"] {
            let result = try FolderImportStore.importFolder(shared(words), workspace: .legacy, container: container, now: now)
            XCTAssertEqual(try fetch(WordFolder.self).first { $0.id == result.folderID }?.name, expected)
        }
    }

    func testSetFoldersDoNotCollide() throws {
        let context = ModelContext(container)
        let set = WordFolder(name: "Food")
        set.workspaceID = WorkspaceID.legacy
        set.catalogSetRawValue = "a1.food"
        context.insert(set)
        try context.save()
        let result = try FolderImportStore.importFolder(shared([("ser", "сыр")]), workspace: .legacy,
                                                        container: container, now: now)
        XCTAssertEqual(try fetch(WordFolder.self).first { $0.id == result.folderID }?.name, "Food")
    }

    func testLongNameStaysWithinTheLimit() throws {
        let name = String(repeating: "a", count: 200)
        let existing = [FolderRecord(id: UUID(), name: name)]
        let free = try FolderImportStore.freeName(name, existing: existing)
        XCTAssertEqual(free, String(repeating: "a", count: 198) + " 2")
        XCTAssertLessThanOrEqual(free.count, 200)
    }

    func testWorkspaceMismatchThrowsAndWritesNothing() throws {
        let german = SharedFolder(name: "x", termCode: "de", translationCode: "ru",
                                  words: [SharedWord(term: "Haus", translation: "дом", side: .term, topic: nil)])
        XCTAssertThrowsError(try FolderImportStore.importFolder(german, workspace: .legacy, container: container, now: now))
        XCTAssertTrue(try fetch(WordFolder.self).isEmpty)
        XCTAssertTrue(try fetch(Word.self).isEmpty)
    }

    func testSaveFailureLeavesNoFolderAndNoWords() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("d.store")
        try autoreleasepool {
            _ = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        }
        let readOnly = try ModelContainer(for: AppSchema.schema,
                                          configurations: ModelConfiguration(url: url, allowsSave: false,
                                                                             cloudKitDatabase: .none))
        XCTAssertThrowsError(try FolderImportStore.importFolder(shared([("ser", "сыр")]), workspace: .legacy,
                                                                container: readOnly, now: now))
        XCTAssertTrue(try ModelContext(readOnly).fetch(FetchDescriptor<WordFolder>()).isEmpty)
        XCTAssertTrue(try ModelContext(readOnly).fetch(FetchDescriptor<Word>()).isEmpty)
    }
}
