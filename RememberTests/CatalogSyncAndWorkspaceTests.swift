import Supabase
import SwiftData
import XCTest
@testable import Remember

/// Catalog columns on the wire (validation, decoding, upserts), their merge into SwiftData, and the
/// per-pair topic preference.
@MainActor
final class CatalogSyncAndWorkspaceTests: XCTestCase {
    private typealias Kit = SyncTestKit
    private let t0 = SyncTestKit.t0
    private var container: ModelContainer!
    private var store: SwiftDataSyncStore!
    private var spy: AppLogSpy!
    private let legacy = WorkspaceID.legacy

    override func setUpWithError() throws {
        container = try Kit.makeContainer()
        store = SwiftDataSyncStore(container: container, now: { self.t0 })
        spy = AppLogSpy()
        try Kit.insertWorkspace(container)
    }

    private func setFolderID(_ raw: String = "a1.food", workspace: UUID = WorkspaceID.legacy) -> UUID {
        CatalogFolderID.make(workspaceID: workspace, setRawValue: raw)
    }

    private func remoteFolder(id: UUID, set: String?, name: String = "a1.food", updatedAt: Date,
                              deletedAt: Date? = nil) -> RemoteFolderRecord {
        var record = Kit.remoteFolder(id: id, name: name, updatedAt: updatedAt, deletedAt: deletedAt)
        record.catalogSet = set
        return record
    }

    // MARK: Validation

    func testWorkspaceTopicsValidation() throws {
        var record = Kit.remoteWorkspace(updatedAt: t0)
        XCTAssertEqual(try Kit.validated(record).catalogTopicIDs, [], "a missing key means none")
        record.catalogTopics = ["food", "home", "food", "future_topic"]
        XCTAssertEqual(try Kit.validated(record).catalogTopicIDs, ["food", "home", "future_topic"],
                       "duplicates dropped, unknown well-formed ids kept verbatim")
        for bad: [String?] in [[nil], ["food", nil], ["Food"], ["a,b"], [""], Array(repeating: "food", count: 17)] {
            record.catalogTopics = bad
            XCTAssertThrowsError(try Kit.validated(record), "\(bad)") {
                XCTAssertEqual($0 as? RemoteRecordError, .invalidPlan)
            }
        }
    }

    func testANullTopicElementStillDecodesTheWholePage() throws {
        let json = """
        [{"id":"\(UUID())","user_id":"\(UUID())","term_language":"pl","translation_language":"ru","sort_order":0,
          "created_at":"2026-11-17T22:50:00.123Z","updated_at":"2026-11-17T22:50:00.123Z","deleted_at":null,
          "catalog_topics":[null]},
         {"id":"\(UUID())","user_id":"\(UUID())","term_language":"de","translation_language":"ru","sort_order":1,
          "created_at":"2026-11-17T22:50:00.123Z","updated_at":"2026-11-17T22:50:00.123Z","deleted_at":null}]
        """
        let rows = try RemoteRecordDecoder.workspaces(from: Data(json.utf8))
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].catalogTopics?.count, 1)
        XCTAssertNil(rows[1].catalogTopics)
    }

    func testCatalogEntryIDValidation() throws {
        var record = Kit.remoteWord(updatedAt: t0)
        XCTAssertNil(try Kit.validated(record).catalogEntryID)
        for good in ["water.noun", "brand_new.id", "a", "future.thing.v2"] {
            record.catalogEntryID = good
            XCTAssertEqual(try Kit.validated(record).catalogEntryID, good, "an unknown well-formed id is accepted")
        }
        for bad in ["Water", "has space", "a..b", "1a", String(repeating: "a", count: 65), ""] {
            record.catalogEntryID = bad
            XCTAssertThrowsError(try Kit.validated(record), bad) {
                XCTAssertEqual($0 as? RemoteRecordError, .invalidCatalogEntry)
            }
        }
        XCTAssertEqual(SwiftDataSyncStore.reason(for: RemoteRecordError.invalidCatalogEntry), "catalog_entry")
    }

    func testTrailingNewlinesAreRejectedInEveryCatalogPattern() {
        var word = Kit.remoteWord(updatedAt: t0)
        word.catalogEntryID = "water.noun\n"
        XCTAssertThrowsError(try Kit.validated(word)) { XCTAssertEqual($0 as? RemoteRecordError, .invalidCatalogEntry) }
        var workspace = Kit.remoteWorkspace(updatedAt: t0)
        workspace.catalogTopics = ["food\n"]
        XCTAssertThrowsError(try Kit.validated(workspace)) { XCTAssertEqual($0 as? RemoteRecordError, .invalidPlan) }
        XCTAssertThrowsError(try Kit.validated(remoteFolder(id: setFolderID(), set: "a1.food\n", updatedAt: t0))) {
            XCTAssertEqual($0 as? RemoteRecordError, .invalidText)
        }
    }

    func testAPullNeverClearsTheSetKeyOfALocalSetFolder() async throws {
        let folderID = setFolderID()
        let synced = t0.addingTimeInterval(-600)
        let context = ModelContext(container)
        let folder = WordFolder(name: "a1.food")
        folder.id = folderID
        folder.workspaceID = legacy
        folder.catalogSetRawValue = "a1.food"
        folder.updatedAt = synced
        folder.serverUpdatedAt = synced
        context.insert(folder)
        try context.save()
        // A server row (or an update) with the derived id but a null catalog_set.
        _ = try await store.applyFolders([try Kit.validated(Kit.remoteFolder(id: folderID, name: "a1.food", updatedAt: t0))])
        XCTAssertEqual(try Kit.folders(container).first { $0.id == folderID }?.catalogSetRawValue, "a1.food")
    }

    func testCatalogSetValidationAndDeterministicID() throws {
        let id = setFolderID()
        XCTAssertEqual(try Kit.validated(remoteFolder(id: id, set: "a1.food", updatedAt: t0)).catalogSet, "a1.food")
        XCTAssertNil(try Kit.validated(remoteFolder(id: UUID(), set: nil, updatedAt: t0)).catalogSet)
        for bad in ["food", "A1.food", "a1.", "a1.Food"] {
            XCTAssertThrowsError(try Kit.validated(remoteFolder(id: id, set: bad, updatedAt: t0)), bad) {
                XCTAssertEqual($0 as? RemoteRecordError, .invalidText)
            }
        }
        XCTAssertThrowsError(try Kit.validated(remoteFolder(id: UUID(), set: "a1.food", updatedAt: t0))) {
            XCTAssertEqual($0 as? RemoteRecordError, .invalidID, "a set folder's id must be derived")
        }
    }

    func testRowsWithAndWithoutTheNewColumnsDecodeAndUpsertsEncodeThem() throws {
        let words = try RemoteRecordDecoder.words(from: Data("""
        [{"id":"\(UUID())","user_id":"\(UUID())","workspace_id":"\(legacy)","term":"a","translation":"b",
          "entered_side":"term","category":"other","created_at":"2026-11-17T22:50:00.123Z",
          "updated_at":"2026-11-17T22:50:00.123Z","deleted_at":null,"ease_factor":2.5,"interval_days":0,
          "repetitions":0,"due_date":"2026-11-17T22:50:00.123Z","last_review_grade":null,"knowledge_tier":null,
          "consecutive_soft_misses":0,"catalog_entry_id":"water.noun"}]
        """.utf8))
        XCTAssertEqual(words[0].catalogEntryID, "water.noun")
        let folders = try RemoteRecordDecoder.folders(from: Data("""
        [{"id":"\(UUID())","user_id":"\(UUID())","workspace_id":"\(legacy)","name":"x","sort_order":0,
          "created_at":"2026-11-17T22:50:00.123Z","updated_at":"2026-11-17T22:50:00.123Z","deleted_at":null}]
        """.utf8))
        XCTAssertNil(folders[0].catalogSet)
        let upsert = RemoteWorkspaceUpsert(id: UUID(), userID: UUID(), termLanguage: "pl", translationLanguage: "ru",
                                           sortOrder: 0, createdAt: t0, deletedAt: nil, dailyMinutes: nil,
                                           catalogTopics: ["food"])
        let data = try PostgrestClient.Configuration.jsonEncoder.encode(upsert)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["catalog_topics"] as? [String], ["food"])
        XCTAssertEqual(Set(RemoteWorkspaceUpsert.selectColumns.split(separator: ",").map(String.init)),
                       Set(object.keys).union(["updated_at"]))
        XCTAssertTrue(RemoteFolderUpsert.selectColumns.contains("catalog_set"))
        XCTAssertTrue(RemoteWordUpsert.selectColumns.contains("catalog_entry_id"))
    }

    // MARK: Merge and push

    func testApplyAndPushCarryTopicsEntryIDAndSet() async throws {
        let owner = Kit.owner
        let german = WorkspaceID.make(term: "de", translation: "ru")
        let workspace = try Kit.validated(Kit.remoteWorkspace(term: "de", updatedAt: t0, userID: owner)
            .withTopics(["food", "home"]))
        _ = try await store.applyWorkspaces([workspace])
        XCTAssertEqual(try Kit.workspaces(container).first { $0.id == german }?.catalogTopicIDs, ["food", "home"])

        let wordID = UUID()
        var remoteWord = Kit.remoteWord(id: wordID, updatedAt: t0)
        remoteWord.catalogEntryID = "water.noun"
        _ = try await store.applyWords([try Kit.validated(remoteWord)])
        XCTAssertEqual(try Kit.word(container, wordID)?.catalogEntryID, "water.noun")

        let folderID = setFolderID()
        _ = try await store.applyFolders([try Kit.validated(remoteFolder(id: folderID, set: "a1.food", updatedAt: t0))])
        XCTAssertEqual(try Kit.folders(container).first { $0.id == folderID }?.catalogSetRawValue, "a1.food")

        // Local edits push the same fields.
        try Kit.edit(container, wordID, at: t0.addingTimeInterval(5)) { $0.repetitions = 1 }
        let words = try await store.pendingWords(ownerID: owner, now: t0.addingTimeInterval(10), excluding: [])
        XCTAssertEqual(words.rows.first?.payload.catalogEntryID, "water.noun")
        let context = ModelContext(container)
        let workspaces = try context.fetch(FetchDescriptor<Workspace>()).filter { $0.id == legacy }
        workspaces.forEach { $0.catalogTopicIDs = ["travel"]; $0.updatedAt = t0.addingTimeInterval(20) }
        try context.save()
        let pending = try await store.pendingWorkspaces(ownerID: owner, now: t0.addingTimeInterval(30), excluding: [])
        XCTAssertEqual(pending.rows.first { $0.id == legacy }?.payload.catalogTopics, ["travel"])
    }

    func testPushCarriesTheSetKeyOfALocalSetFolder() async throws {
        let folderID = setFolderID()
        let context = ModelContext(container)
        let folder = WordFolder(name: "a1.food")
        folder.id = folderID
        folder.workspaceID = legacy
        folder.catalogSetRawValue = "a1.food"
        context.insert(folder)
        try context.save()
        _ = try await store.applyWorkspaces([try Kit.validated(Kit.remoteWorkspace(updatedAt: t0))])
        let batch = try await store.pendingFolders(ownerID: Kit.owner, now: t0, excluding: [])
        XCTAssertEqual(batch.rows.first?.payload.catalogSet, "a1.food")
    }

    func testALocalSetFolderAndARemoteSetRowMergeIntoOne() async throws {
        let folderID = setFolderID()
        let context = ModelContext(container)
        let folder = WordFolder(name: "a1.food")
        folder.id = folderID
        folder.workspaceID = legacy
        folder.catalogSetRawValue = "a1.food"
        context.insert(folder)
        try context.save()
        _ = try await store.applyFolders([try Kit.validated(remoteFolder(id: folderID, set: "a1.food", updatedAt: t0))])
        XCTAssertEqual(try Kit.folders(container).count, 1)
    }

    func testAUserFolderIsNeverAdoptedForARemoteSetWithTheSameName() async throws {
        let user = try Kit.insertFolder(container, name: "a1.food")
        _ = try await store.applyFolders([try Kit.validated(remoteFolder(id: setFolderID(), set: "a1.food", updatedAt: t0))])
        let folders = try Kit.folders(container)
        XCTAssertEqual(folders.count, 2, "the user folder keeps its own row")
        XCTAssertNil(folders.first { $0.id == user }?.catalogSetRawValue)
        XCTAssertEqual(folders.first { $0.id == setFolderID() }?.catalogSetRawValue, "a1.food")
    }

    func testARemoteTombstoneNeverDeletesAnActiveSetFolder() async throws {
        let folderID = setFolderID()
        let synced = t0.addingTimeInterval(-600)
        let context = ModelContext(container)
        let folder = WordFolder(name: "a1.food")
        folder.id = folderID
        folder.workspaceID = legacy
        folder.catalogSetRawValue = "a1.food"
        folder.updatedAt = synced
        folder.serverUpdatedAt = synced
        context.insert(folder)
        try context.save()
        let wordID = try Kit.insertWord(container, polish: "woda", syncedAt: synced)
        _ = try Kit.insertMembership(container, wordID: wordID, folderID: folderID, syncedAt: synced)

        _ = try await store.applyFolders([try Kit.validated(remoteFolder(id: folderID, set: "a1.food", updatedAt: t0,
                                                                    deletedAt: t0))])
        let row = try XCTUnwrap(Kit.folders(container).first { $0.id == folderID })
        XCTAssertTrue(row.isActive, "the set folder stays")
        XCTAssertTrue(row.isSyncDirty, "so the next push writes deleted_at = null back")
        XCTAssertTrue(try Kit.memberships(container).allSatisfy(\.isActive), "memberships are not cascaded")
        XCTAssertTrue(try XCTUnwrap(Kit.word(container, wordID)).isActive)
        let pending = try await store.pendingFolders(ownerID: Kit.owner, now: t0, excluding: [])
        XCTAssertNil(pending.rows.first?.payload.deletedAt)
    }

    func testARemoteSetTombstoneWithNoLocalRowInsertsNothingAndAUserTombstoneStillApplies() async throws {
        let result = try await store.applyFolders([try Kit.validated(remoteFolder(id: setFolderID(), set: "a1.food",
                                                                            updatedAt: t0, deletedAt: t0))])
        XCTAssertEqual(try Kit.folders(container).count, 0)
        XCTAssertFalse(result.changedAnything)

        let synced = t0.addingTimeInterval(-600)
        let user = try Kit.insertFolder(container, name: "Mine", syncedAt: synced)
        _ = try await store.applyFolders([try Kit.validated(Kit.remoteFolder(id: user, name: "Mine", updatedAt: t0,
                                                                       deletedAt: t0))])
        XCTAssertFalse(try XCTUnwrap(Kit.folders(container).first { $0.id == user }).isActive)
    }

    // MARK: Workspace topics

    func testSetCatalogTopicsNormalizesPersistsAndIsANoOpWhenUnchanged() throws {
        try WorkspaceCatalog.ensure(term: "pl", translation: "ru", container: container, now: t0)
        let id = WorkspaceID.legacy
        try WorkspaceCatalog.setCatalogTopics(["home", "food"], id: id, container: container, now: t0)
        XCTAssertEqual(try workspaceRow().catalogTopicIDs, ["food", "home"])
        let updated = try workspaceRow().updatedAt
        try WorkspaceCatalog.setCatalogTopics(["food", "home"], id: id, container: container,
                                              now: t0.addingTimeInterval(99))
        XCTAssertEqual(try workspaceRow().updatedAt, updated, "no change, no save")
        for bad in [["sport"], ["other"], ["food", "bogus"]] {
            XCTAssertThrowsError(try WorkspaceCatalog.setCatalogTopics(bad, id: id, container: container, now: t0)) {
                XCTAssertEqual($0 as? WorkspaceCatalog.StoreError, .invalidTopics)
            }
        }
        try WorkspaceCatalog.setCatalogTopics([], id: id, container: container, now: t0)
        XCTAssertEqual(try workspaceRow().catalogTopicIDs, [])
        XCTAssertThrowsError(try WorkspaceCatalog.setCatalogTopics([], id: UUID(), container: container, now: t0))
    }

    private func workspaceRow() throws -> Workspace {
        try XCTUnwrap(Kit.workspaces(container).first)
    }

    func testWorkspaceStoreLogsTopicChangesWithCountAndSource() throws {
        let defaults = UserDefaults(suiteName: "CatalogTopics.\(UUID().uuidString)")!
        let workspaces = WorkspaceStore(repository: SwiftDataWorkspaceRepository(container: container),
                                        activeRepository: UserDefaultsActiveWorkspaceRepository(defaults: defaults),
                                        logger: spy)
        try workspaces.load()
        let id = WorkspaceID.legacy
        try workspaces.setCatalogTopics([.home, .food], for: id, source: .account)
        XCTAssertEqual(workspaces.active?.catalogTopics, [.home, .food])
        XCTAssertEqual(workspaces.active?.catalogTopicIDs, ["food", "home"])
        XCTAssertEqual(spy.events, [.studyPlanTopicsChanged])
        XCTAssertEqual(spy.entries[0].properties, [.count: .int(2), .source: .name("account")])
        try workspaces.setCatalogTopics([.home, .food], for: id, source: .account)
        XCTAssertEqual(spy.events.count, 1, "unchanged: no log")
    }

    func testCreateSetsTopicsOnNewAndRevivedWorkspacesAndNilLeavesThem() throws {
        let defaults = UserDefaults(suiteName: "CatalogTopics.\(UUID().uuidString)")!
        let workspaces = WorkspaceStore(repository: SwiftDataWorkspaceRepository(container: container),
                                        activeRepository: UserDefaultsActiveWorkspaceRepository(defaults: defaults),
                                        logger: spy)
        try workspaces.load()
        let de = try workspaces.create(term: "de", translation: "ru", dailyMinutes: 10, catalogTopics: [.travel])
        XCTAssertEqual(workspaces.options.first { $0.id == de }?.catalogTopicIDs, ["travel"])
        let topicsLog = try XCTUnwrap(spy.entries.last { $0.event == .studyPlanTopicsChanged })
        XCTAssertEqual(topicsLog.properties, [.count: .int(1), .source: .name("wizard")])
        try workspaces.create(term: "de", translation: "ru", dailyMinutes: 10)
        XCTAssertEqual(workspaces.options.first { $0.id == de }?.catalogTopicIDs, ["travel"], "nil leaves them")
        try workspaces.delete(id: de)
        try workspaces.create(term: "de", translation: "ru", dailyMinutes: 10, catalogTopics: [.work])
        XCTAssertEqual(workspaces.options.first { $0.id == de }?.catalogTopicIDs, ["work"], "a revived row too")
    }

    // MARK: Gate, labels, logging, script

    func testWizardStepsWithAndWithoutTopics() {
        XCTAssertEqual(WorkspaceWizardSteps.steps(offersSignIn: true, includesTopics: true),
                       [.signIn, .studied, .translation, .topics, .dailyLoad])
        XCTAssertEqual(WorkspaceWizardSteps.steps(offersSignIn: false, includesTopics: true),
                       [.studied, .translation, .topics, .dailyLoad])
        XCTAssertEqual(WorkspaceWizardSteps.steps(offersSignIn: false, includesTopics: false),
                       [.studied, .translation, .dailyLoad])
        XCTAssertEqual(WorkspaceWizardSteps.steps(offersSignIn: true, includesTopics: false).count, 4)
    }

    func testWizardStepsWithOfflinePack() {
        XCTAssertEqual(WorkspaceWizardSteps.steps(offersSignIn: true, includesOfflinePack: true, includesTopics: true),
                       [.signIn, .studied, .translation, .offlinePack, .topics, .dailyLoad])
        XCTAssertEqual(WorkspaceWizardSteps.steps(offersSignIn: false, includesOfflinePack: true),
                       [.studied, .translation, .offlinePack, .dailyLoad])
        let steps = WorkspaceWizardSteps.steps(offersSignIn: false, includesOfflinePack: true)
        XCTAssertEqual(WorkspaceWizardSteps.position(of: .offlinePack, in: steps).index, 3)
        XCTAssertTrue(WorkspaceWizardSteps.includesOfflinePack(.notDownloaded, onStep: false))
        XCTAssertFalse(WorkspaceWizardSteps.includesOfflinePack(.downloaded, onStep: false))
        XCTAssertFalse(WorkspaceWizardSteps.includesOfflinePack(.hidden, onStep: false))
        XCTAssertTrue(WorkspaceWizardSteps.includesOfflinePack(.downloaded, onStep: true), "no renumbering after a download")
    }

    func testPaywallStepIsLastAndOnlyForAFreeFirstLaunchWithPlans() {
        XCTAssertEqual(WorkspaceWizardSteps.steps(offersSignIn: false, includesPaywall: true),
                       [.studied, .translation, .dailyLoad, .paywall])
        XCTAssertEqual(WorkspaceWizardSteps.steps(offersSignIn: true, includesOfflinePack: true, includesTopics: true,
                                                  includesPaywall: true).last, .paywall)
        XCTAssertTrue(WorkspaceGate.includesPaywall(firstLaunch: true, isPremium: false, hasPlans: true, onStep: false))
        XCTAssertFalse(WorkspaceGate.includesPaywall(firstLaunch: false, isPremium: false, hasPlans: true, onStep: true),
                       "the sheet never has it")
        XCTAssertFalse(WorkspaceGate.includesPaywall(firstLaunch: true, isPremium: true, hasPlans: true, onStep: false))
        XCTAssertFalse(WorkspaceGate.includesPaywall(firstLaunch: true, isPremium: false, hasPlans: false, onStep: false))
        XCTAssertTrue(WorkspaceGate.includesPaywall(firstLaunch: true, isPremium: true, hasPlans: false, onStep: true),
                      "stays counted once the user is on it")
    }

    func testTopicsValueLabels() {
        XCTAssertEqual(WorkspaceLabels.topicsValue([]), "All topics")
        XCTAssertEqual(WorkspaceLabels.topicsValue([.home]), "Home")
        XCTAssertEqual(WorkspaceLabels.topicsValue([.home, .food]), "Food & drinks, Home")
        XCTAssertEqual(WorkspaceLabels.topicsValue([.home, .food, .work]), "3 topics")
        XCTAssertEqual(WorkspaceLabels.topicsValue([.other]), "All topics")
        let ru = { (n: Int) in String(localized: "\(n) topics", bundle: LocalizationTestSupport.ruBundle,
                                      locale: LocalizationTestSupport.ruLocale) }
        XCTAssertEqual([ru(1), ru(3), ru(5)], ["1 тема", "3 темы", "5 тем"])
        XCTAssertEqual(LocalizationTestSupport.ru("All topics"), "Все темы")
    }

    func testAddCatalogWordLogsSourceAndKnownWithoutText() throws {
        let repository = RecordingVocabularyRepository()
        let entry = CatalogFixtures.entry("water.noun", topic: .food, term: "woda")
        repository.catalogResult = .success(CatalogAddResult(wordID: UUID(), modelID: try anyModelID(), folderChanged: true))
        let vocabulary = VocabularyStore(repository: repository, logger: spy)
        vocabulary.workspace = .legacy
        var reloads = 0
        vocabulary.onFoldersChanged = { reloads += 1 }
        try vocabulary.addCatalogWord(entry, known: true)
        XCTAssertEqual(spy.events, [.wordAdded])
        XCTAssertEqual(spy.entries[0].properties, [.source: .name("catalog"), .language: .name("pl"),
                                                   .category: .name("food"), .inFolder: .bool(true),
                                                   .known: .bool(true)])
        XCTAssertFalse(spy.loggedNames.contains { $0.contains("woda") || $0.contains("water") })
        XCTAssertEqual(reloads, 1)
        repository.catalogResult = .success(CatalogAddResult(wordID: UUID(), modelID: try anyModelID(), folderChanged: false))
        try vocabulary.addCatalogWord(entry, known: false)
        XCTAssertEqual(reloads, 1, "no folder change, no reload")
    }

    private func anyModelID() throws -> PersistentIdentifier {
        let word = catalogWord("x")
        container.mainContext.insert(word)
        try container.mainContext.save()
        return word.persistentModelID
    }

    func testScriptAllowListsMatchTheSwiftEnums() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/check-catalog.sh")
        let text = try String(contentsOf: url, encoding: .utf8)
        func list(_ name: String) throws -> [String] {
            let line = try XCTUnwrap(text.components(separatedBy: "\n").first { $0.hasPrefix("\(name)=\"") }, name)
            return line.dropFirst(name.count + 2).dropLast().split(separator: " ").map(String.init)
        }
        XCTAssertEqual(try list("LEVELS"), CatalogLevel.allCases.map(\.rawValue))
        XCTAssertEqual(try list("TOPICS"), WordCategory.allCases.map(\.stableID))
        XCTAssertEqual(try list("POS"), PartOfSpeech.allCases.map(\.rawValue))
        XCTAssertEqual(Set(try list("TERM_LANGUAGES")), CatalogLoader.termLanguages)
        XCTAssertEqual(Set(try list("GLOSS_LANGUAGES")), CatalogLoader.glossLanguages)
    }
}

private extension RemoteWorkspaceRecord {
    func withTopics(_ topics: [String?]) -> RemoteWorkspaceRecord {
        var copy = self
        copy.catalogTopics = topics
        return copy
    }
}
