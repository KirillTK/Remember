import SwiftData
import XCTest
@testable import Remember

@MainActor
final class SwiftDataSyncStoreTests: XCTestCase {
    private typealias Kit = SyncTestKit
    private let t0 = SyncTestKit.t0
    private var container: ModelContainer!
    private var store: SwiftDataSyncStore!

    override func setUpWithError() throws {
        container = try Kit.makeContainer()
        store = SwiftDataSyncStore(container: container, now: { self.t0 })
        // The pl ← ru workspace every legacy-shaped test row belongs to (dirty: never synced).
        try Kit.insertWorkspace(container)
    }

    // MARK: localSummary and replaceAllLocalData

    /// Makes the setUp workspace clean (it starts dirty).
    private func cleanWorkspaces() throws {
        let context = ModelContext(container)
        for workspace in try context.fetch(FetchDescriptor<Workspace>()) {
            workspace.serverUpdatedAt = workspace.lastModifiedAt
        }
        try context.save()
    }

    func testLocalSummaryCountsActiveWordsAndDetectsEveryUnsyncedKind() throws {
        let synced = t0.addingTimeInterval(-600)
        try cleanWorkspaces()
        try Kit.insertWord(container, polish: "clean", syncedAt: synced)
        try Kit.insertWord(container, polish: "gone", syncedAt: synced, deletedAt: synced)
        var summary = try store.localSummary()
        XCTAssertEqual(summary.activeWords, 1, "tombstones are not counted")
        XCTAssertTrue(summary.fullySynced)

        let dirty = try Kit.insertWord(container, polish: "new")
        XCTAssertFalse(try store.localSummary().fullySynced, "never synced")
        try Kit.edit(container, dirty, at: t0) { $0.serverUpdatedAt = .distantPast }
        XCTAssertFalse(try store.localSummary().fullySynced, "sentinel")
        try Kit.edit(container, dirty, at: t0) { $0.serverUpdatedAt = synced }
        XCTAssertFalse(try store.localSummary().fullySynced, "edited since the server version")
        try Kit.edit(container, dirty, at: synced) { $0.serverUpdatedAt = synced }
        summary = try store.localSummary()
        XCTAssertEqual(summary.activeWords, 2)
        XCTAssertTrue(summary.fullySynced)

        let log = ReviewLogEntry(wordID: dirty, workspaceID: WorkspaceID.legacy, mode: .flashcards,
                                 transition: SRSEngine.transition(.good, from: SRSState(word: try XCTUnwrap(Kit.word(container, dirty))), now: t0),
                                 rating: .good, affectsSchedule: true, reviewedAt: t0)
        let context = ModelContext(container)
        context.insert(log)
        try context.save()
        XCTAssertFalse(try store.localSummary().fullySynced, "a review log not uploaded")
    }

    func testReplaceAllLocalDataRefusesUnsyncedRowsUnlessAllowed() throws {
        try Kit.insertWord(container, polish: "new")
        XCTAssertFalse(try store.replaceAllLocalData(allowingUnsynced: false))
        XCTAssertEqual(try Kit.words(container).count, 1, "nothing deleted")

        XCTAssertTrue(try store.replaceAllLocalData(allowingUnsynced: true))
        let context = ModelContext(container)
        XCTAssertTrue(try context.fetch(FetchDescriptor<Word>()).isEmpty)
        XCTAssertTrue(try context.fetch(FetchDescriptor<Workspace>()).isEmpty)
    }

    func testReplaceAllLocalDataDeletesTombstonesOfAFullySyncedStore() throws {
        let synced = t0.addingTimeInterval(-600)
        try cleanWorkspaces()
        try Kit.insertWord(container, syncedAt: synced)
        try Kit.insertWord(container, polish: "gone", syncedAt: synced, deletedAt: synced)
        XCTAssertTrue(try store.replaceAllLocalData(allowingUnsynced: false))
        XCTAssertTrue(try ModelContext(container).fetch(FetchDescriptor<Word>()).isEmpty)
    }

    // MARK: prepareLink

    func testPrepareLinkGivesSentinelToCleanSyncedRowsAndNilToTheRest() throws {
        let synced = t0.addingTimeInterval(-600)
        let clean = try Kit.insertWord(container, polish: "clean", syncedAt: synced)
        let cleanTombstone = try Kit.insertWord(container, polish: "gone", syncedAt: synced, deletedAt: synced)
        let neverSynced = try Kit.insertWord(container, polish: "new")
        let edited = try Kit.insertWord(container, polish: "edited", syncedAt: synced)
        try Kit.edit(container, edited, at: t0) { $0.repetitions = 7 }
        let sentinel = try Kit.insertWord(container, polish: "sentinel")
        try Kit.edit(container, sentinel, at: t0) { $0.serverUpdatedAt = .distantPast }
        let cleanFolder = try Kit.insertFolder(container, name: "A", syncedAt: synced)
        let newFolder = try Kit.insertFolder(container, name: "B")

        try store.prepareLink()

        XCTAssertEqual(try Kit.word(container, clean)?.serverUpdatedAt, .distantPast)
        XCTAssertEqual(try Kit.word(container, cleanTombstone)?.serverUpdatedAt, .distantPast)
        XCTAssertNil(try Kit.word(container, neverSynced)?.serverUpdatedAt)
        XCTAssertNil(try Kit.word(container, edited)?.serverUpdatedAt, "a real local change keeps last-write-wins")
        XCTAssertEqual(try Kit.word(container, sentinel)?.serverUpdatedAt, .distantPast, "an existing sentinel stays")
        let folders = try Kit.folders(container)
        XCTAssertEqual(folders.first { $0.id == cleanFolder }?.serverUpdatedAt, .distantPast)
        XCTAssertNil(folders.first { $0.id == newFolder }?.serverUpdatedAt)
        // Linking never touches content or modification times.
        XCTAssertEqual(try Kit.word(container, clean)?.updatedAt, synced)
        XCTAssertEqual(try Kit.words(container).count, 5)
    }

    // MARK: Concurrent edits and by-id fetches

    /// A user edit that lands (through its own context) right before the step saves.
    private func editBeforeSave(_ id: UUID) async {
        let container = self.container!
        let edited = t0.addingTimeInterval(9)
        await store.setBeforeSaveForTesting {
            let context = ModelContext(container)
            let word = try? context.fetch(FetchDescriptor<Word>()).first { $0.uuid == id }
            word?.repetitions = 42
            word?.updatedAt = edited
            try? context.save()
        }
    }

    private func assertEditKept(_ id: UUID, file: StaticString = #filePath, line: UInt = #line) throws {
        let word = try XCTUnwrap(Kit.word(container, id), file: file, line: line)
        XCTAssertEqual(word.repetitions, 42, "the user's edit stays", file: file, line: line)
        XCTAssertTrue(word.isSyncDirty, "and stays dirty", file: file, line: line)
    }

    func testEditDuringMarkPushedStaysDirty() async throws {
        let id = try Kit.insertWord(container, polish: "a")
        let snapshot = try XCTUnwrap(Kit.word(container, id)).lastModifiedAt
        await editBeforeSave(id)
        do {
            try await store.markPushed([RemoteAck(id: id, updatedAt: t0.addingTimeInterval(5))],
                                       snapshots: [id: snapshot], kind: .words)
            XCTFail("a step whose row was edited meanwhile must not save")
        } catch is CancellationError {}
        try assertEditKept(id)
    }

    func testEditDuringApplyWordsIsNotOverwritten() async throws {
        let id = try Kit.insertWord(container, polish: "a", syncedAt: t0.addingTimeInterval(-600))
        await editBeforeSave(id)
        let remote = try Kit.validated(Kit.remoteWord(id: id, term: "pulled", updatedAt: t0.addingTimeInterval(-60)))
        do {
            _ = try await store.applyWords([remote])
            XCTFail("a step whose row was edited meanwhile must not save")
        } catch is CancellationError {}
        try assertEditKept(id)
        XCTAssertEqual(try Kit.word(container, id)?.polish, "a")
    }

    func testBackgroundSaveIsVisibleInTheMainContext() async throws {
        let id = UUID()
        _ = try await store.applyWords([try Kit.validated(Kit.remoteWord(id: id, updatedAt: t0.addingTimeInterval(-60)))])
        let main = try container.mainContext.fetch(FetchDescriptor<Word>())
        XCTAssertTrue(main.contains { $0.uuid == id })
    }

    func testEmptyApplyPagesDoNotFetchOrSave() async throws {
        var saves = 0
        let token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil,
                                                           queue: nil) { _ in saves += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        let builds = SwiftDataSyncStore.adoptionIndexBuilds

        _ = try await store.applyWorkspaces([])
        _ = try await store.applyFolders([])
        _ = try await store.applyWords([])
        _ = try await store.applyMemberships([])
        _ = try await store.applyStudyDays([])

        XCTAssertEqual(SwiftDataSyncStore.adoptionIndexBuilds, builds)
        XCTAssertEqual(saves, 0)
    }

    func testApplyWordsFindsLocalRowsByIDAndAdoptsUnsynced() async throws {
        let synced = t0.addingTimeInterval(-600)
        let known = try Kit.insertWord(container, russian: "знакомый", polish: "known", syncedAt: synced)
        let unrelated = try Kit.insertWord(container, russian: "другой", polish: "other", syncedAt: synced)
        let local = try Kit.insertWord(container, russian: "кот", polish: "kot")
        let sentinelRow = try Kit.insertWord(container, russian: "пёс", polish: "pies")
        try Kit.edit(container, sentinelRow, at: t0) { $0.serverUpdatedAt = .distantPast }
        let deleted = try Kit.insertWord(container, russian: "дом", polish: "dom", deletedAt: t0)
        let (adoptID, sentinelID, deletedID) = (UUID(), UUID(), UUID())
        let at = t0.addingTimeInterval(-60)

        let result = try await store.applyWords([
            try Kit.validated(Kit.remoteWord(id: known, term: "known", translation: "новый", updatedAt: at)),
            try Kit.validated(Kit.remoteWord(id: adoptID, term: "kot", translation: "кот", updatedAt: at)),
            try Kit.validated(Kit.remoteWord(id: sentinelID, term: "pies", translation: "пёс", updatedAt: at)),
            try Kit.validated(Kit.remoteWord(id: deletedID, term: "dom", translation: "дом", updatedAt: at)),
        ])

        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(result.adopted, 2)
        XCTAssertEqual(result.inserted, 1, "a deleted local word is not adopted")
        XCTAssertEqual(try Kit.word(container, known)?.russian, "новый")
        XCTAssertNil(try Kit.word(container, local), "adopted: the id moved to the server's")
        XCTAssertNotNil(try Kit.word(container, adoptID))
        XCTAssertNotNil(try Kit.word(container, sentinelID))
        XCTAssertNotNil(try Kit.word(container, deleted))
        XCTAssertEqual(try Kit.word(container, unrelated)?.serverUpdatedAt, synced, "unrelated clean words untouched")
        XCTAssertEqual(try Kit.words(container).count, 6)
    }

    func testMarkPushedByIDStampsOnlyMatchingSnapshots() async throws {
        let server = t0.addingTimeInterval(5)
        let word = try Kit.insertWord(container, polish: "a")
        let edited = try Kit.insertWord(container, polish: "b")
        let untouched = try Kit.insertWord(container, polish: "c")
        let snapshots = [word: try XCTUnwrap(Kit.word(container, word)).lastModifiedAt,
                         edited: try XCTUnwrap(Kit.word(container, edited)).lastModifiedAt]
        try Kit.edit(container, edited, at: t0) { $0.repetitions = 3 }
        try await store.markPushed([RemoteAck(id: word, updatedAt: server), RemoteAck(id: edited, updatedAt: server)],
                                   snapshots: snapshots, kind: .words)
        XCTAssertEqual(try Kit.word(container, word)?.serverUpdatedAt, server)
        XCTAssertNil(try Kit.word(container, edited)?.serverUpdatedAt)
        XCTAssertNil(try Kit.word(container, untouched)?.serverUpdatedAt)

        let folder = try Kit.insertFolder(container, id: UUID())
        let first = try Kit.insertMembership(container, wordID: word, folderID: folder)
        let second = try Kit.insertMembership(container, wordID: edited, folderID: folder)
        let rows = try Kit.memberships(container)
        let times = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.lastModifiedAt) })
        try await store.markPushed([RemoteAck(id: first, updatedAt: server)], snapshots: times, kind: .memberships)
        let stamped = try Kit.memberships(container)
        XCTAssertEqual(stamped.first { $0.id == first }?.serverUpdatedAt, server)
        XCTAssertNil(stamped.first { $0.id == second }?.serverUpdatedAt)

        let logs = ModelContext(container)
        let entry = ReviewLogEntry(wordID: word, workspaceID: WorkspaceID.legacy, mode: .flashcards,
                                   transition: SRSEngine.transition(.good, from: SRSState(word: try XCTUnwrap(Kit.word(container, word))),
                                                                    now: t0),
                                   rating: .good, affectsSchedule: true, reviewedAt: t0)
        let other = ReviewLogEntry(wordID: word, workspaceID: WorkspaceID.legacy, mode: .flashcards,
                                   transition: SRSEngine.transition(.good, from: SRSState(word: try XCTUnwrap(Kit.word(container, word))),
                                                                    now: t0),
                                   rating: .good, affectsSchedule: true, reviewedAt: t0.addingTimeInterval(1))
        logs.insert(entry)
        logs.insert(other)
        try logs.save()
        try await store.markPushed([RemoteAck(id: entry.id, updatedAt: server)], snapshots: [entry.id: t0], kind: .reviewLogs)
        let saved = try ModelContext(container).fetch(FetchDescriptor<ReviewLogEntry>())
        XCTAssertEqual(saved.first { $0.id == entry.id }?.uploadedAt, server)
        XCTAssertNil(saved.first { $0.id == other.id }?.uploadedAt)
    }

    // MARK: Dirty prefilters and push preparation

    private func insertLegacyWords() throws -> [UUID] {
        let context = ModelContext(container)
        var ids: [UUID] = []
        // Legacy shapes: no updatedAt, clean (server time = createdAt) and never synced.
        for (index, clean) in [true, false].enumerated() {
            let word = Word(russian: "р\(index)", polish: "legacy\(index)", side: .term,
                            createdAt: t0.addingTimeInterval(-7_200))
            word.uuid = UUID()
            word.updatedAt = nil
            word.serverUpdatedAt = clean ? word.createdAt : nil
            context.insert(word)
            ids.append(word.uuid!)
        }
        try context.save()
        return ids
    }

    func testPendingPredicatesMatchTheFullScan() async throws {
        let synced = t0.addingTimeInterval(-600)
        let held = try Kit.insertWord(container, polish: "held")
        try Kit.insertWord(container, polish: "dirty")
        try Kit.insertWord(container, polish: "clean", syncedAt: synced)
        try Kit.insertWord(container, polish: "gone", deletedAt: t0)
        let sentinel = try Kit.insertWord(container, polish: "sentinel", syncedAt: synced)
        try Kit.edit(container, sentinel, at: synced.addingTimeInterval(1)) { $0.serverUpdatedAt = .distantPast }
        _ = try insertLegacyWords()
        let cleanFolder = try Kit.insertFolder(container, name: "A", syncedAt: synced)
        let dirtyFolder = try Kit.insertFolder(container, name: "B")
        let heldFolder = try Kit.insertFolder(container, name: "C")
        let word = try Kit.insertWord(container, polish: "w", syncedAt: synced)
        try Kit.insertMembership(container, wordID: word, folderID: cleanFolder, syncedAt: synced)
        try Kit.insertMembership(container, wordID: word, folderID: dirtyFolder, syncedAt: synced)
        try Kit.insertMembership(container, wordID: word, folderID: heldFolder, syncedAt: synced, deletedAt: synced)
        let excluding: Set<UUID> = [held, heldFolder]

        let words = try await store.pendingWords(ownerID: Kit.owner, now: t0, excluding: excluding)
        let expectedWords = try Kit.words(container).filter { word in
            word.uuid.map { word.isSyncDirty && !excluding.contains($0) } ?? false
        }.compactMap(\.uuid)
        XCTAssertEqual(Set(words.rows.map(\.id)), Set(expectedWords))
        XCTAssertEqual(words.rows.count + words.invalid.values.reduce(0, +), expectedWords.count)

        let folders = try await store.pendingFolders(ownerID: Kit.owner, now: t0, excluding: excluding)
        let expectedFolders = try Kit.folders(container).filter { $0.isSyncDirty && !excluding.contains($0.id) }.map(\.id)
        XCTAssertEqual(Set(folders.rows.map(\.id)), Set(expectedFolders))

        let workspaces = try await store.pendingWorkspaces(ownerID: Kit.owner, now: t0, excluding: [])
        XCTAssertEqual(Set(workspaces.rows.map(\.id)),
                       Set(try Kit.workspaces(container).filter(\.isSyncDirty).map(\.id)))

        let memberships = try await store.pendingMemberships(ownerID: Kit.owner, now: t0, excluding: excluding)
        let blocked = excluding
        let syncedFolders = Set(try Kit.folders(container).filter { $0.serverUpdatedAt != nil && $0.serverUpdatedAt != .distantPast }.map(\.id))
        let expectedMemberships = try Kit.memberships(container).filter {
            $0.isSyncDirty && !blocked.contains($0.folderID) && syncedFolders.contains($0.folderID)
        }.map(\.id)
        XCTAssertEqual(Set(memberships.rows.map(\.id)), Set(expectedMemberships))

        let day = StudyDay(day: "2026-12-01", values: StudyDayValues(planDone: true, newWords: 1, reviewedWords: 1,
                                                                    gamesFinished: 0), createdAt: synced)
        let cleanDay = StudyDay(day: "2026-12-02", values: StudyDayValues(planDone: false, newWords: 0,
                                                                         reviewedWords: 0, gamesFinished: 0),
                                createdAt: synced)
        cleanDay.serverUpdatedAt = cleanDay.updatedAt
        let context = ModelContext(container)
        context.insert(day)
        context.insert(cleanDay)
        try context.save()
        let days = try await store.pendingStudyDays(ownerID: Kit.owner, now: t0, excluding: [])
        XCTAssertEqual(days.rows.map(\.id), [day.id])
    }

    func testPendingMembershipsWithoutDirtyRowsSkipWordAndFolderLoads() async throws {
        let synced = t0.addingTimeInterval(-600)
        let word = try Kit.insertWord(container, polish: "w", syncedAt: synced)
        let folder = try Kit.insertFolder(container, syncedAt: synced)
        try Kit.insertMembership(container, wordID: word, folderID: folder, syncedAt: synced)
        let batch = try await store.pendingMemberships(ownerID: Kit.owner, now: t0, excluding: [])
        XCTAssertTrue(batch.rows.isEmpty)
        XCTAssertTrue(batch.invalid.isEmpty)
    }

    private func pushFixture() throws -> (excluding: Set<UUID>, rejected: Set<UUID>) {
        let synced = t0.addingTimeInterval(-600)
        let folderSynced = try Kit.insertFolder(container, name: "S", syncedAt: synced)
        let folderUnsynced = try Kit.insertFolder(container, name: "U")
        let folderDeleted = try Kit.insertFolder(container, name: "D", syncedAt: synced)
        let wordSynced = try Kit.insertWord(container, polish: "synced", syncedAt: synced)
        let wordUnsynced = try Kit.insertWord(container, polish: "unsynced")
        let wordSentinel = try Kit.insertWord(container, polish: "sentinel", syncedAt: synced)
        try Kit.edit(container, wordSentinel, at: t0) { $0.serverUpdatedAt = .distantPast }
        let wordDeleted = try Kit.insertWord(container, polish: "deleted", syncedAt: synced, deletedAt: synced)
        let orphan = try Kit.insertWord(container, polish: "orphan", workspace: UUID())
        _ = orphan
        let pairs: [(UUID, UUID, Bool)] = [(wordSynced, folderSynced, false), (wordSynced, folderUnsynced, false),
                                          (wordUnsynced, folderSynced, false), (wordSentinel, folderSynced, false),
                                          (wordDeleted, folderDeleted, false), (wordSynced, folderDeleted, true)]
        var ids: [UUID] = []
        for (word, folder, clean) in pairs {
            ids.append(try Kit.insertMembership(container, wordID: word, folderID: folder,
                                                syncedAt: clean ? synced : nil))
        }
        return ([wordUnsynced], [folderDeleted])
    }

    func testPushPreparationMatchesFullKnownIDsForPushedRows() async throws {
        let (excluding, rejected) = try pushFixture()
        let known = try await store.pushPreparation()

        let foldersNew = try await store.pendingFolders(ownerID: Kit.owner, now: t0, excluding: excluding, known: known)
        let foldersOld = try await store.pendingFolders(ownerID: Kit.owner, now: t0, excluding: excluding)
        XCTAssertEqual(foldersNew.rows.map(\.id), foldersOld.rows.map(\.id))
        XCTAssertEqual(foldersNew.invalid, foldersOld.invalid)

        let wordsNew = try await store.pendingWords(ownerID: Kit.owner, now: t0, excluding: excluding, known: known)
        let wordsOld = try await store.pendingWords(ownerID: Kit.owner, now: t0, excluding: excluding)
        XCTAssertEqual(wordsNew.rows.map(\.id), wordsOld.rows.map(\.id))
        XCTAssertEqual(wordsNew.invalid, wordsOld.invalid)
        XCTAssertEqual(wordsNew.invalid["unknown_workspace"], 1, "the word of an unknown workspace")

        let membersNew = try await store.pendingMemberships(ownerID: Kit.owner, now: t0, excluding: excluding,
                                                            rejected: rejected, known: known)
        let membersOld = try await store.pendingMemberships(ownerID: Kit.owner, now: t0, excluding: excluding,
                                                            rejected: rejected)
        XCTAssertEqual(membersNew.rows.map(\.id), membersOld.rows.map(\.id))
        XCTAssertEqual(membersNew.invalid, membersOld.invalid)
        XCTAssertFalse(membersNew.rows.isEmpty)
    }

    func testPendingMembershipsByIDsMatchesFullScan() async throws {
        let synced = t0.addingTimeInterval(-600)
        let folder = try Kit.insertFolder(container, name: "Many", syncedAt: synced)
        let context = ModelContext(container)
        var expected = Set<UUID>()
        // More than one chunk of referenced words; every third word is not yet synced.
        for index in 0..<1_100 {
            let word = Word(russian: "р\(index)", polish: "w\(index)", side: .term, createdAt: synced)
            word.uuid = UUID()
            if index % 3 != 0 {
                word.updatedAt = synced
                word.serverUpdatedAt = synced
            }
            context.insert(word)
            let membership = FolderMembership(wordID: word.uuid!, folderID: folder, workspaceID: WorkspaceID.legacy,
                                              createdAt: synced)
            context.insert(membership)
            if index % 3 != 0 { expected.insert(membership.id) }
        }
        try context.save()

        let batch = try await store.pendingMemberships(ownerID: Kit.owner, now: t0, excluding: [])
        XCTAssertEqual(Set(batch.rows.map(\.id)), expected)
        let blocked = try await store.pendingMemberships(ownerID: Kit.owner, now: t0, excluding: [],
                                                         rejected: [try XCTUnwrap(expected.first)])
        XCTAssertEqual(blocked.rows.count, expected.count - 1, "a rejected membership id is held back")
    }

    func testBackfillRunsOnlyWhenAWordLacksAUUID() async throws {
        var saves = 0
        let token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil,
                                                           queue: nil) { _ in saves += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        try Kit.insertWord(container, polish: "has")
        saves = 0
        _ = try await store.pushPreparation()
        XCTAssertEqual(saves, 0, "every word has a uuid")

        let context = ModelContext(container)
        let legacyWord = Word(russian: "р", polish: "legacy", side: .term, createdAt: t0.addingTimeInterval(-60))
        legacyWord.uuid = nil
        context.insert(legacyWord)
        try context.save()
        XCTAssertNil(try Kit.words(container).first { $0.polish == "legacy" }?.uuid)
        let known = try await store.pushPreparation()
        let legacy = try XCTUnwrap(Kit.words(container).first { $0.polish == "legacy" })
        let batch = try await store.pendingWords(ownerID: Kit.owner, now: t0, excluding: [], known: known)
        XCTAssertNotNil(legacy.uuid)
        XCTAssertTrue(batch.rows.contains { $0.id == legacy.uuid })
    }

    // MARK: markPushed

    func testMarkPushedSetsBothFieldsOnlyWhenSnapshotMatches() async throws {
        let matching = try Kit.insertWord(container, polish: "a")
        let edited = try Kit.insertWord(container, polish: "b")
        let snapshots = [matching: try XCTUnwrap(Kit.word(container, matching)).lastModifiedAt,
                         edited: try XCTUnwrap(Kit.word(container, edited)).lastModifiedAt]
        try Kit.edit(container, edited, at: t0) { $0.repetitions = 3 }
        let server = t0.addingTimeInterval(5)

        try await store.markPushed([RemoteAck(id: matching, updatedAt: server), RemoteAck(id: edited, updatedAt: server),
                              RemoteAck(id: UUID(), updatedAt: server)],
                             snapshots: snapshots, kind: .words)

        let a = try XCTUnwrap(Kit.word(container, matching))
        XCTAssertEqual(a.updatedAt, server)
        XCTAssertEqual(a.serverUpdatedAt, server)
        XCTAssertFalse(a.isSyncDirty)
        let b = try XCTUnwrap(Kit.word(container, edited))
        XCTAssertEqual(b.updatedAt, t0, "an edit made during the request is kept")
        XCTAssertNil(b.serverUpdatedAt)
        XCTAssertTrue(b.isSyncDirty)
    }

    func testMarkPushedForFolders() async throws {
        let id = try Kit.insertFolder(container)
        let snapshot = try XCTUnwrap(Kit.folders(container).first).lastModifiedAt
        let server = t0.addingTimeInterval(5)
        try await store.markPushed([RemoteAck(id: id, updatedAt: server)], snapshots: [id: snapshot], kind: .folders)
        let folder = try XCTUnwrap(Kit.folders(container).first)
        XCTAssertEqual(folder.serverUpdatedAt, server)
        XCTAssertEqual(folder.updatedAt, server)
    }

    // MARK: apply

    func testApplyWordsInsertUpdateSoftDeleteAndAcknowledge() async throws {
        let synced = t0.addingTimeInterval(-600)
        let updated = try Kit.insertWord(container, polish: "u", syncedAt: synced)
        let deleted = try Kit.insertWord(container, polish: "d", syncedAt: synced)
        let alreadyDeleted = try Kit.insertWord(container, polish: "x", syncedAt: synced, deletedAt: synced)
        try Kit.edit(container, alreadyDeleted, at: synced) { $0.serverUpdatedAt = .distantPast }
        let newer = t0.addingTimeInterval(-60)
        let insertedID = UUID()

        let result = try await store.applyWords([
            try Kit.validated(Kit.remoteWord(id: updated, term: "u2", translation: "ю", category: "food", updatedAt: newer)),
            try Kit.validated(Kit.remoteWord(id: deleted, term: "d", updatedAt: newer, deletedAt: newer)),
            try Kit.validated(Kit.remoteWord(id: alreadyDeleted, term: "x", updatedAt: newer, deletedAt: newer)),
            try Kit.validated(Kit.remoteWord(id: insertedID, term: "NEW", translation: "Новый", updatedAt: newer)),
        ])

        XCTAssertEqual(result.inserted, 1)
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(result.softDeleted, 1)
        XCTAssertEqual(result.adopted, 0)
        XCTAssertTrue(result.changedAnything)
        XCTAssertEqual(try Kit.words(container).count, 4, "the row count never decreases")
        let u = try XCTUnwrap(Kit.word(container, updated))
        XCTAssertEqual(u.polish, "u2")
        XCTAssertEqual(u.russian, "ю")
        XCTAssertEqual(u.category, .food)
        XCTAssertEqual(u.serverUpdatedAt, newer)
        XCTAssertEqual(u.updatedAt, newer)
        XCTAssertFalse(u.isSyncDirty)
        let d = try XCTUnwrap(Kit.word(container, deleted))
        XCTAssertEqual(d.deletedAt, newer)
        XCTAssertFalse(d.isSyncDirty)
        let ack = try XCTUnwrap(Kit.word(container, alreadyDeleted))
        XCTAssertEqual(ack.deletedAt, synced, "acknowledge keeps the local tombstone time")
        XCTAssertEqual(ack.serverUpdatedAt, newer)
        XCTAssertFalse(ack.isSyncDirty)
        let inserted = try XCTUnwrap(Kit.word(container, insertedID))
        XCTAssertEqual(inserted.polish, "new", "the Word.init lowercase invariant holds")
        XCTAssertEqual(inserted.russian, "новый")
        XCTAssertFalse(inserted.isSyncDirty)
        XCTAssertTrue(inserted.isActive)
    }

    func testPulledLongScheduleIsClampedAndTheRowStaysClean() async throws {
        let synced = t0.addingTimeInterval(-600)
        let existing = try Kit.insertWord(container, polish: "e", syncedAt: synced)
        let newer = t0.addingTimeInterval(-60)
        let insertedID = UUID()
        let far = t0.addingTimeInterval(400 * 86_400)

        _ = try await store.applyWords([
            try Kit.validated(Kit.remoteWord(id: existing, term: "e", updatedAt: newer, intervalDays: 400, dueDate: far)),
            try Kit.validated(Kit.remoteWord(id: insertedID, term: "n", updatedAt: newer, intervalDays: 400, dueDate: far)),
        ])

        for id in [existing, insertedID] {
            let word = try XCTUnwrap(Kit.word(container, id))
            XCTAssertLessThanOrEqual(word.intervalDays, SRSEngine.maxLibraryIntervalDays)
            XCTAssertLessThanOrEqual(word.dueDate, t0.addingTimeInterval(33 * 86_400))
            XCTAssertFalse(word.isSyncDirty, "the clamp must not make the pulled row dirty")
            XCTAssertEqual(word.serverUpdatedAt, newer)
        }
    }

    func testLapseCountRoundTripsThroughApplyAndPending() async throws {
        let id = UUID()
        _ = try await store.applyWords([try Kit.validated(Kit.remoteWord(id: id, updatedAt: t0.addingTimeInterval(-60),
                                                                   lapseCount: 7))])
        XCTAssertEqual(try Kit.word(container, id)?.lapseCount, 7)
        try Kit.edit(container, id, at: t0) { $0.repetitions = 2 }
        let pendingBatch = try await store.pendingWords(ownerID: Kit.owner, now: t0, excluding: [])
        let row = try XCTUnwrap(pendingBatch.rows.first)
        XCTAssertEqual(row.payload.lapseCount, 7)
        // A server row without the column reads as 0.
        let legacy = UUID()
        _ = try await store.applyWords([try Kit.validated(Kit.remoteWord(id: legacy, updatedAt: t0.addingTimeInterval(-50)))])
        XCTAssertEqual(try Kit.word(container, legacy)?.lapseCount, 0)
    }

    func testApplyWordsRestoresALocalTombstone() async throws {
        let synced = t0.addingTimeInterval(-600)
        let id = try Kit.insertWord(container, syncedAt: synced, deletedAt: synced)
        let result = try await store.applyWords([try Kit.validated(Kit.remoteWord(id: id, updatedAt: t0))])
        XCTAssertEqual(result.updated, 1)
        XCTAssertTrue(try XCTUnwrap(Kit.word(container, id)).isActive)
    }

    func testApplyFoldersInsertUpdateAndSoftDelete() async throws {
        let synced = t0.addingTimeInterval(-600)
        let renamed = try Kit.insertFolder(container, name: "Old", syncedAt: synced)
        let removed = try Kit.insertFolder(container, name: "Gone", syncedAt: synced)
        let word = try Kit.insertWord(container, folders: [removed], syncedAt: synced)
        let insertedID = UUID()
        let newer = t0.addingTimeInterval(-60)

        let result = try await store.applyFolders([
            try Kit.validated(Kit.remoteFolder(id: renamed, name: "New", updatedAt: newer)),
            try Kit.validated(Kit.remoteFolder(id: removed, name: "Gone", updatedAt: newer, deletedAt: newer)),
            try Kit.validated(Kit.remoteFolder(id: insertedID, name: "Cloud", updatedAt: newer)),
        ])

        XCTAssertEqual([result.inserted, result.updated, result.softDeleted], [1, 1, 1])
        XCTAssertTrue(result.foldersChanged)
        let folders = try Kit.folders(container)
        XCTAssertEqual(folders.count, 3)
        XCTAssertEqual(folders.first { $0.id == renamed }?.name, "New")
        XCTAssertNotNil(folders.first { $0.id == removed }?.deletedAt)
        XCTAssertEqual(folders.first { $0.id == insertedID }?.serverUpdatedAt, newer)
        let member = try XCTUnwrap(Kit.word(container, word))
        XCTAssertTrue(try Kit.folderIDs(container, of: word).isEmpty,
                      "a pulled folder tombstone tombstones the membership, like FolderStore.delete")
        XCTAssertTrue(member.isActive, "removing a folder never deletes words")
        XCTAssertFalse(member.isSyncDirty, "the word row itself is untouched")
        let membership = try XCTUnwrap(Kit.memberships(container).first)
        XCTAssertNotNil(membership.deletedAt)
        XCTAssertTrue(membership.isSyncDirty, "the membership change is pushed")
        let knownFolders = try await store.knownIDs().folders.keys
        XCTAssertEqual(Set(knownFolders), Set([renamed, removed, insertedID]),
                       "tombstones are known")
    }

    func testEchoChangesNothing() async throws {
        let synced = t0.addingTimeInterval(-600)
        let id = try Kit.insertWord(container, polish: "kept", syncedAt: synced)
        let result = try await store.applyWords([try Kit.validated(Kit.remoteWord(id: id, term: "other", updatedAt: synced))])
        XCTAssertFalse(result.changedAnything)
        XCTAssertEqual(try Kit.word(container, id)?.polish, "kept")
    }

    /// Shape guard instead of a wall-clock bound: the adoption index is built once per call and
    /// every unsynced local word is adopted without inserts.
    func testAdoptionBuildsItsIndexOncePerCallForThousandsOfWords() async throws {
        let count = 2_000
        var remote: [ValidatedRemoteWord] = []
        let context = ModelContext(container)
        for index in 0..<count {
            context.insert(Word(russian: "р\(index)", polish: "p\(index)", side: .term,
                                createdAt: t0.addingTimeInterval(-7_200)))
            remote.append(try Kit.validated(Kit.remoteWord(term: "P\(index)", translation: "Р\(index)",
                                                           updatedAt: t0.addingTimeInterval(-60))))
        }
        try context.save()

        let before = SwiftDataSyncStore.adoptionIndexBuilds
        let result = try await store.applyWords(remote)

        XCTAssertEqual(SwiftDataSyncStore.adoptionIndexBuilds - before, 1)
        XCTAssertEqual(result.adopted, count)
        XCTAssertEqual(result.inserted, 0)
        XCTAssertEqual(try Kit.words(container).count, count)
        XCTAssertEqual(Set(try Kit.words(container).compactMap(\.uuid)), Set(remote.map(\.id)))
    }

    func testAdoptedFolderIsAdoptedOnlyOnce() async throws {
        try Kit.insertFolder(container, name: "Урок")
        let first = try Kit.validated(Kit.remoteFolder(name: "урок", updatedAt: t0.addingTimeInterval(-60)))
        let second = try Kit.validated(Kit.remoteFolder(name: "Урок ", updatedAt: t0.addingTimeInterval(-50)))
        let result = try await store.applyFolders([first, second])
        XCTAssertEqual(result.adopted, 1)
        XCTAssertEqual(result.inserted, 1, "the second remote row is a genuine duplicate name")
        XCTAssertEqual(try Kit.folders(container).count, 2)
    }

    // MARK: pending rows

    func testPendingWordsMapsWireFormatAndSkipsHeldAndCleanRows() async throws {
        let dirty = try Kit.insertWord(container, russian: " Кот ", polish: " Kot\n", source: .term,
                                       category: .nature)
        let held = try Kit.insertWord(container, polish: "held")
        _ = try Kit.insertWord(container, polish: "clean", syncedAt: t0.addingTimeInterval(-60))
        let batch = try await store.pendingWords(ownerID: Kit.owner, now: t0, excluding: [held])

        XCTAssertEqual(batch.rows.count, 1)
        XCTAssertTrue(batch.invalid.isEmpty)
        let row = try XCTUnwrap(batch.rows.first)
        XCTAssertEqual(row.id, dirty)
        XCTAssertEqual(row.snapshot, try XCTUnwrap(Kit.word(container, dirty)).lastModifiedAt)
        XCTAssertEqual(row.payload.term, "kot")
        XCTAssertEqual(row.payload.translation, "кот")
        XCTAssertEqual(row.payload.workspaceID, WorkspaceID.legacy)
        XCTAssertEqual(row.payload.enteredSide, "term")
        XCTAssertEqual(row.payload.category, "nature")
        XCTAssertEqual(row.payload.userID, Kit.owner)
        XCTAssertNil(row.payload.deletedAt)
    }

    func testPendingWordsFallsBackToTermForAnUnknownSideCode() async throws {
        let id = try Kit.insertWord(container)
        try Kit.edit(container, id, at: t0) { $0.sourceLanguageCode = "xx" }
        let pendingBatch = try await store.pendingWords(ownerID: Kit.owner, now: t0, excluding: [])
        let row = try XCTUnwrap(pendingBatch.rows.first)
        XCTAssertEqual(row.payload.enteredSide, "term")
    }

    func testPendingWordsBackfillsMissingIdentity() async throws {
        let context = ModelContext(container)
        let legacy = Word(russian: "в", polish: "w", side: .term, createdAt: t0.addingTimeInterval(-60))
        legacy.uuid = nil
        context.insert(legacy)
        try context.save()
        let batch = try await store.pendingWords(ownerID: Kit.owner, now: t0, excluding: [])
        XCTAssertEqual(batch.rows.count, 1)
        XCTAssertNotNil(try Kit.words(container).first?.uuid)
    }

    func testPendingRowsIncludeTombstonesAndCountInvalidRows() async throws {
        let tombstone = try Kit.insertWord(container, polish: "tomb", deletedAt: t0.addingTimeInterval(-60))
        try Kit.insertWord(container, polish: String(repeating: "a", count: 501))
        let folder = try Kit.insertFolder(container, name: "   ")
        let words = try await store.pendingWords(ownerID: Kit.owner, now: t0, excluding: [])
        XCTAssertEqual(words.rows.map(\.id), [tombstone])
        XCTAssertNotNil(words.rows.first?.payload.deletedAt)
        XCTAssertEqual(words.invalid, ["invalid_text": 1])
        let folders = try await store.pendingFolders(ownerID: Kit.owner, now: t0, excluding: [])
        XCTAssertTrue(folders.rows.isEmpty)
        XCTAssertEqual(folders.invalid, ["invalid_text": 1])
        XCTAssertNotNil(try Kit.folders(container).first { $0.id == folder })
    }

    // MARK: workspaces, memberships, scoped adoption (v2)

    func testPrepareLinkCoversWorkspacesAndMemberships() throws {
        let synced = t0.addingTimeInterval(-600)
        let cleanWorkspace = try Kit.insertWorkspace(container, term: "de", translation: "ru", syncedAt: synced)
        let word = try Kit.insertWord(container, syncedAt: synced)
        let folder = try Kit.insertFolder(container, syncedAt: synced)
        let cleanMembership = try Kit.insertMembership(container, wordID: word, folderID: folder, syncedAt: synced)
        let newMembership = try Kit.insertMembership(container, wordID: word, folderID: UUID())

        try store.prepareLink()

        let workspaces = try Kit.workspaces(container)
        XCTAssertEqual(workspaces.first { $0.id == cleanWorkspace }?.serverUpdatedAt, .distantPast)
        XCTAssertNil(workspaces.first { $0.id == WorkspaceID.legacy }?.serverUpdatedAt, "a never-synced row stays nil")
        let memberships = try Kit.memberships(container)
        XCTAssertEqual(memberships.first { $0.id == cleanMembership }?.serverUpdatedAt, .distantPast)
        XCTAssertNil(memberships.first { $0.id == newMembership }?.serverUpdatedAt)
    }

    func testApplyWorkspacesInsertsUpdatesAndMaterializesTombstones() async throws {
        let synced = t0.addingTimeInterval(-600)
        let newer = t0.addingTimeInterval(-60)
        let existing = try Kit.insertWorkspace(container, term: "uk", translation: "ru", syncedAt: synced)

        let result = try await store.applyWorkspaces([
            try Kit.validated(Kit.remoteWorkspace(term: "de", translation: "ru", sortOrder: 4, updatedAt: newer)),
            try Kit.validated(Kit.remoteWorkspace(term: "uk", translation: "ru", sortOrder: 2, updatedAt: newer)),
            try Kit.validated(Kit.remoteWorkspace(term: "fr", translation: "ru", updatedAt: newer, deletedAt: newer)),
        ])

        XCTAssertEqual([result.inserted, result.updated], [2, 1])
        let rows = try Kit.workspaces(container)
        let de = try XCTUnwrap(rows.first { $0.id == WorkspaceID.make(term: "de", translation: "ru") })
        XCTAssertEqual(de.sortOrder, 4)
        XCTAssertEqual(de.serverUpdatedAt, newer)
        XCTAssertFalse(de.isSyncDirty)
        XCTAssertEqual(rows.first { $0.id == existing }?.sortOrder, 2)
        let fr = try XCTUnwrap(rows.first { $0.id == WorkspaceID.make(term: "fr", translation: "ru") })
        XCTAssertEqual(fr.deletedAt, newer, "a remote workspace tombstone is stored")
        XCTAssertFalse(fr.isSyncDirty, "and stays clean (never pushed)")
        XCTAssertEqual(rows.count, 4)
    }

    func testApplyWorkspaceTombstoneHidesAnActiveCleanWorkspace() async throws {
        let synced = t0.addingTimeInterval(-600)
        let id = try Kit.insertWorkspace(container, term: "de", translation: "ru", syncedAt: synced)
        let result = try await store.applyWorkspaces([
            try Kit.validated(Kit.remoteWorkspace(term: "de", translation: "ru", updatedAt: t0, deletedAt: t0))])
        XCTAssertEqual(result.softDeleted, 1)
        XCTAssertEqual(try Kit.workspaces(container).first { $0.id == id }?.deletedAt, t0)
    }

    func testApplyWordsKeepsGermanCaseAndTakesWorkspaceAndSide() async throws {
        let de = WorkspaceID.make(term: "de", translation: "ru")
        try Kit.insertWorkspace(container, term: "de", translation: "ru", syncedAt: t0.addingTimeInterval(-600))
        let known = KnownRemoteIDs(workspaceIDs: [de])
        let id = UUID()
        let result = try await store.applyWords([try Kit.validated(
            Kit.remoteWord(id: id, term: "Haus", translation: "Дом", workspace: de, entered: "term",
                           updatedAt: t0.addingTimeInterval(-60)), known: known)])
        XCTAssertEqual(result.inserted, 1)
        let word = try XCTUnwrap(Kit.word(container, id))
        XCTAssertEqual(word.term, "Haus", "German keeps its case")
        XCTAssertEqual(word.translation, "дом", "the Russian side is lowercased")
        XCTAssertEqual(word.workspaceID, de)
        XCTAssertEqual(word.sourceLanguageCode, "de", "entered_side term = the term language code")
        XCTAssertFalse(word.isSyncDirty)
    }

    func testWordAdoptionIsScopedToTheWorkspace() async throws {
        let de = WorkspaceID.make(term: "de", translation: "ru")
        let known = KnownRemoteIDs(workspaceIDs: [de, WorkspaceID.legacy])
        let local = try Kit.insertWord(container, russian: "кот", polish: "kot")
        let remoteID = UUID()
        // Same texts but another workspace: inserted, not adopted.
        var result = try await store.applyWords([try Kit.validated(
            Kit.remoteWord(id: remoteID, term: "kot", translation: "кот", workspace: de,
                           updatedAt: t0.addingTimeInterval(-60)), known: known)])
        XCTAssertEqual([result.adopted, result.inserted], [0, 1])
        XCTAssertEqual(try Kit.words(container).count, 2)
        // Same workspace: adopted, and the memberships follow the new id.
        let folder = try Kit.insertFolder(container)
        try Kit.insertMembership(container, wordID: local, folderID: folder)
        let adoptedRemote = UUID()
        result = try await store.applyWords([try Kit.validated(
            Kit.remoteWord(id: adoptedRemote, term: "kot", translation: "кот",
                           updatedAt: t0.addingTimeInterval(-50)), known: known)])
        XCTAssertEqual(result.adopted, 1)
        XCTAssertEqual(try Kit.words(container).count, 2)
        let memberships = try Kit.memberships(container)
        XCTAssertEqual(memberships.count, 1)
        XCTAssertEqual(memberships[0].wordID, adoptedRemote)
        XCTAssertEqual(memberships[0].id, MembershipID.make(wordID: adoptedRemote, folderID: folder))
        XCTAssertNil(memberships[0].serverUpdatedAt)
        XCTAssertTrue(memberships[0].isSyncDirty, "the re-keyed membership is pushed")
    }

    func testFolderAdoptionIsScopedAndRekeysMemberships() async throws {
        let de = WorkspaceID.make(term: "de", translation: "ru")
        let known = KnownRemoteIDs(workspaceIDs: [de, WorkspaceID.legacy])
        let localFolder = try Kit.insertFolder(container, name: "Урок")
        let word = try Kit.insertWord(container)
        try Kit.insertMembership(container, wordID: word, folderID: localFolder)
        let otherWorkspaceFolder = UUID()
        var result = try await store.applyFolders([try Kit.validated(
            Kit.remoteFolder(id: otherWorkspaceFolder, name: "урок", workspace: de,
                             updatedAt: t0.addingTimeInterval(-60)), known: known)])
        XCTAssertEqual([result.adopted, result.inserted], [0, 1], "another workspace never adopts")
        let remoteID = UUID()
        result = try await store.applyFolders([try Kit.validated(
            Kit.remoteFolder(id: remoteID, name: "УРОК", updatedAt: t0.addingTimeInterval(-50)), known: known)])
        XCTAssertEqual(result.adopted, 1)
        let membership = try XCTUnwrap(Kit.memberships(container).first)
        XCTAssertEqual(membership.folderID, remoteID)
        XCTAssertEqual(membership.id, MembershipID.make(wordID: word, folderID: remoteID))
        XCTAssertTrue(membership.isSyncDirty)
    }

    func testApplyMembershipsInsertUpdateAndTombstone() async throws {
        let synced = t0.addingTimeInterval(-600)
        let newer = t0.addingTimeInterval(-60)
        let word = try Kit.insertWord(container, syncedAt: synced)
        let folderA = try Kit.insertFolder(container, name: "A", syncedAt: synced)
        let folderB = try Kit.insertFolder(container, name: "B", syncedAt: synced)
        let folderC = try Kit.insertFolder(container, name: "C", syncedAt: synced)
        try Kit.insertMembership(container, wordID: word, folderID: folderB, syncedAt: synced)
        try Kit.insertMembership(container, wordID: word, folderID: folderC, syncedAt: synced)
        var known = try await store.knownIDs()
        known.workspaceIDs.insert(WorkspaceID.legacy)

        let result = try await store.applyMemberships([
            try Kit.validated(Kit.remoteMembership(wordID: word, folderID: folderA, updatedAt: newer), known: known),
            try Kit.validated(Kit.remoteMembership(wordID: word, folderID: folderB, updatedAt: newer,
                                                   deletedAt: newer), known: known),
            // Echo of the synced version: nothing changes.
            try Kit.validated(Kit.remoteMembership(wordID: word, folderID: folderC, updatedAt: synced),
                              known: known),
        ])

        XCTAssertEqual([result.inserted, result.softDeleted], [1, 1])
        XCTAssertEqual(try Kit.folderIDs(container, of: word), [folderA, folderC])
        let memberships = try Kit.memberships(container)
        XCTAssertEqual(memberships.count, 3, "the tombstone row stays")
        XCTAssertTrue(memberships.allSatisfy { !$0.isSyncDirty })
    }

    func testMembershipTombstoneWithoutLocalRowIsNotMaterialized() async throws {
        let word = try Kit.insertWord(container, syncedAt: t0.addingTimeInterval(-600))
        let folder = try Kit.insertFolder(container, syncedAt: t0.addingTimeInterval(-600))
        var known = try await store.knownIDs()
        known.workspaceIDs.insert(WorkspaceID.legacy)
        _ = try await store.applyMemberships([try Kit.validated(
            Kit.remoteMembership(wordID: word, folderID: folder, updatedAt: t0, deletedAt: t0), known: known)])
        XCTAssertTrue(try Kit.memberships(container).isEmpty)
    }

    func testPulledWordTombstoneTombstonesItsMemberships() async throws {
        let synced = t0.addingTimeInterval(-600)
        let word = try Kit.insertWord(container, syncedAt: synced)
        let folder = try Kit.insertFolder(container, syncedAt: synced)
        try Kit.insertMembership(container, wordID: word, folderID: folder, syncedAt: synced)
        _ = try await store.applyWords([try Kit.validated(Kit.remoteWord(id: word, updatedAt: t0, deletedAt: t0))])
        XCTAssertNotNil(try Kit.word(container, word)?.deletedAt, "the word is soft-deleted, never removed")
        let membership = try XCTUnwrap(Kit.memberships(container).first)
        XCTAssertNotNil(membership.deletedAt)
        XCTAssertTrue(membership.isSyncDirty)
    }

    func testPendingWorkspacesAndMemberships() async throws {
        let synced = t0.addingTimeInterval(-600)
        let word = try Kit.insertWord(container, syncedAt: synced)
        let folder = try Kit.insertFolder(container, syncedAt: synced)
        let heldWord = try Kit.insertWord(container, polish: "held", syncedAt: synced)
        let unsyncedWord = try Kit.insertWord(container, polish: "new")
        try Kit.insertMembership(container, wordID: word, folderID: folder)
        try Kit.insertMembership(container, wordID: heldWord, folderID: folder)
        try Kit.insertMembership(container, wordID: unsyncedWord, folderID: folder)

        let workspaces = try await store.pendingWorkspaces(ownerID: Kit.owner, now: t0, excluding: [])
        XCTAssertEqual(workspaces.rows.map(\.id), [WorkspaceID.legacy])
        XCTAssertEqual(workspaces.rows.first?.payload.termLanguage, "pl")

        let batch = try await store.pendingMemberships(ownerID: Kit.owner, now: t0, excluding: [heldWord])
        // Skipped (kept dirty, not invalid): a held word, an unsynced word.
        XCTAssertEqual(Set(batch.rows.map(\.payload.wordID)), [word])
        XCTAssertTrue(batch.invalid.isEmpty)
        XCTAssertEqual(batch.rows.first?.payload.folderID, folder)
        XCTAssertEqual(batch.rows.first?.payload.workspaceID, WorkspaceID.legacy)
        // A session-rejected folder blocks its memberships too.
        let rejected = try await store.pendingMemberships(ownerID: Kit.owner, now: t0, excluding: [], rejected: [folder])
        XCTAssertTrue(rejected.rows.isEmpty)
    }

    func testMarkPushedForWorkspacesAndMemberships() async throws {
        let word = try Kit.insertWord(container)
        let folder = try Kit.insertFolder(container)
        let membershipID = try Kit.insertMembership(container, wordID: word, folderID: folder)
        let membership = try XCTUnwrap(Kit.memberships(container).first)
        let workspace = try XCTUnwrap(Kit.workspaces(container).first)
        let server = t0.addingTimeInterval(5)
        try await store.markPushed([RemoteAck(id: membershipID, updatedAt: server)],
                             snapshots: [membershipID: membership.lastModifiedAt], kind: .memberships)
        try await store.markPushed([RemoteAck(id: workspace.id, updatedAt: server)],
                             snapshots: [workspace.id: workspace.lastModifiedAt], kind: .workspaces)
        XCTAssertEqual(try Kit.memberships(container).first?.serverUpdatedAt, server)
        XCTAssertEqual(try Kit.workspaces(container).first?.serverUpdatedAt, server)
        // An edit during the request keeps the row dirty.
        try await store.markPushed([RemoteAck(id: membershipID, updatedAt: server.addingTimeInterval(1))],
                             snapshots: [membershipID: t0.addingTimeInterval(-99_999)], kind: .memberships)
        XCTAssertEqual(try Kit.memberships(container).first?.serverUpdatedAt, server)
    }

    func testWordPayloadHasExactlyTheV2Keys() async throws {
        try Kit.insertWord(container)
        let pendingBatch = try await store.pendingWords(ownerID: Kit.owner, now: t0, excluding: [])
        let row = try XCTUnwrap(pendingBatch.rows.first)
        let data = try JSONEncoder().encode(row.payload)
        let keys = Set(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
        XCTAssertTrue(keys.isSuperset(of: ["workspace_id", "entered_side", "term", "translation"]))
        XCTAssertTrue(keys.isDisjoint(with: ["term_language", "translation_language", "entered_language",
                                             "folder_ids"]))
    }

    // MARK: save failure

    func testFailedSaveLeavesNoPartialChange() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("dictionary.store")
        let id = UUID()
        try autoreleasepool {
            let seed = try ModelContainer(for: AppSchema.schema,
                                          configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
            let context = ModelContext(seed)
            let word = Word(russian: "в", polish: "w", side: .term, createdAt: t0.addingTimeInterval(-600))
            word.uuid = id
            word.updatedAt = word.createdAt
            word.serverUpdatedAt = word.createdAt
            context.insert(word)
            try context.save()
        }
        let readOnly = try ModelContainer(for: AppSchema.schema,
                                          configurations: ModelConfiguration(url: url, allowsSave: false,
                                                                             cloudKitDatabase: .none))
        let failing = SwiftDataSyncStore(container: readOnly, now: { self.t0 })

        let pulled = [
            try Kit.validated(Kit.remoteWord(id: id, term: "changed", updatedAt: t0.addingTimeInterval(-60))),
            try Kit.validated(Kit.remoteWord(term: "added", updatedAt: t0.addingTimeInterval(-60))),
        ]
        do {
            _ = try await failing.applyWords(pulled)
            XCTFail("a read-only store cannot save")
        } catch {}
        XCTAssertThrowsError(try failing.prepareLink())

        let words = try Kit.words(readOnly)
        XCTAssertEqual(words.count, 1)
        XCTAssertEqual(words.first?.polish, "w")
        XCTAssertEqual(words.first?.serverUpdatedAt, words.first?.createdAt, "prepareLink was rolled back")
    }

    func testWorkspaceDailyMinutesArePulledPushedAndKeptWhenLocalWins() async throws {
        let synced = t0.addingTimeInterval(-600)
        let newer = t0.addingTimeInterval(-60)
        let id = try Kit.insertWorkspace(container, term: "uk", translation: "ru", syncedAt: synced)
        let inserted = try await store.applyWorkspaces([
            try Kit.validated(RemoteWorkspaceRecord(
                id: WorkspaceID.make(term: "de", translation: "ru"), userID: Kit.owner, termLanguage: "de",
                translationLanguage: "ru", sortOrder: 1, createdAt: t0.addingTimeInterval(-7_200), updatedAt: newer,
                deletedAt: nil, dailyMinutes: 20))])
        XCTAssertEqual(inserted.inserted, 1)
        XCTAssertEqual(try Kit.workspaces(container).first { $0.termLanguageCode == "de" }?.dailyMinutes, 20)

        _ = try await store.applyWorkspaces([
            try Kit.validated(Kit.remoteWorkspace(term: "uk", translation: "ru", updatedAt: newer, dailyMinutes: 30))])
        XCTAssertEqual(try Kit.workspaces(container).first { $0.id == id }?.dailyMinutes, 30)
        _ = try await store.applyWorkspaces([
            try Kit.validated(Kit.remoteWorkspace(term: "uk", translation: "ru", updatedAt: t0, dailyMinutes: nil))])
        XCTAssertNil(try Kit.workspaces(container).first { $0.id == id }?.dailyMinutes, "a remote clear arrives")

        // keepLocal: a dirty local row keeps its plan against an older remote.
        let context = ModelContext(container)
        let local = try XCTUnwrap(context.fetch(FetchDescriptor<Workspace>()).first { $0.id == id })
        local.dailyMinutes = 5
        local.updatedAt = t0.addingTimeInterval(100)
        try context.save()
        _ = try await store.applyWorkspaces([
            try Kit.validated(Kit.remoteWorkspace(term: "uk", translation: "ru", updatedAt: t0.addingTimeInterval(50),
                                                  dailyMinutes: 30))])
        XCTAssertEqual(try Kit.workspaces(container).first { $0.id == id }?.dailyMinutes, 5)
        let pending = try await store.pendingWorkspaces(ownerID: Kit.owner, now: t0, excluding: [])
        XCTAssertEqual(pending.rows.first { $0.id == id }?.payload.dailyMinutes, 5)
    }

    func testInvalidPlanReasonAndInvalidLocalValueIsHeldBack() async throws {
        XCTAssertEqual(SwiftDataSyncStore.reason(for: RemoteRecordError.invalidPlan), "invalid_plan")
        let context = ModelContext(container)
        let workspace = Workspace(termLanguageCode: "uk", translationLanguageCode: "ru", dailyMinutes: 15)
        context.insert(workspace)
        try context.save()
        let pending = try await store.pendingWorkspaces(ownerID: Kit.owner, now: t0, excluding: [])
        XCTAssertFalse(pending.rows.contains { $0.id == workspace.id })
        XCTAssertEqual(pending.invalid["invalid_plan"], 1)
    }

    // MARK: Word-game counter

    func testGameCounterRoundTripsThroughPendingAndApplyOnAFreshStore() async throws {
        let id = UUID()
        _ = try await store.applyWords([try Kit.validated(Kit.remoteWord(id: id, updatedAt: t0.addingTimeInterval(-60),
                                                                   tier: 2, gameQuarters: 3, gameBase: 2))])
        XCTAssertEqual(try Kit.word(container, id)?.gameTierQuarters, 3)
        XCTAssertEqual(try Kit.word(container, id)?.gameTierBase, 2)
        try Kit.edit(container, id, at: t0) { $0.repetitions = 2 }
        let pendingBatch = try await store.pendingWords(ownerID: Kit.owner, now: t0, excluding: [])
        let row = try XCTUnwrap(pendingBatch.rows.first)
        XCTAssertEqual(row.payload.gameTierQuarters, 3)
        XCTAssertEqual(row.payload.gameTierBase, 2)

        // Pull the pushed row into a fresh store.
        let other = try Kit.makeContainer()
        try Kit.insertWorkspace(other)
        let fresh = SwiftDataSyncStore(container: other, now: { self.t0 })
        let pushed = RemoteWordRecord(
            id: id, userID: Kit.owner, workspaceID: row.payload.workspaceID, term: row.payload.term,
            translation: row.payload.translation, enteredSide: row.payload.enteredSide, category: row.payload.category,
            createdAt: row.payload.createdAt, updatedAt: t0, deletedAt: nil, easeFactor: row.payload.easeFactor,
            intervalDays: row.payload.intervalDays, repetitions: row.payload.repetitions, dueDate: row.payload.dueDate,
            lastReviewGrade: row.payload.lastReviewGrade, knowledgeTier: row.payload.knowledgeTier,
            consecutiveSoftMisses: row.payload.consecutiveSoftMisses, lapseCount: row.payload.lapseCount,
            gameTierQuarters: row.payload.gameTierQuarters, gameTierBase: row.payload.gameTierBase)
        _ = try await fresh.applyWords([try Kit.validated(pushed)])
        XCTAssertEqual(try Kit.word(other, id)?.gameTierQuarters, 3)
        XCTAssertEqual(try Kit.word(other, id)?.gameTierBase, 2)
        XCTAssertEqual(try Kit.word(other, id)?.knowledgeTier, 2)
    }

    func testAPulledRowReplacesTheLocalTierAndCounterExactlyAndStaysClean() async throws {
        let synced = t0.addingTimeInterval(-600)
        let id = try Kit.insertWord(container, polish: "g", syncedAt: synced)
        try Kit.edit(container, id, at: synced) {
            $0.knowledgeTier = 2
            $0.gameTierQuarters = 3
            $0.gameTierBase = 2
        }
        let newer = t0.addingTimeInterval(-60)
        _ = try await store.applyWords([try Kit.validated(Kit.remoteWord(id: id, term: "g", updatedAt: newer, tier: 3,
                                                                   gameQuarters: 0, gameBase: 3))])
        let word = try XCTUnwrap(Kit.word(container, id))
        XCTAssertEqual(word.knowledgeTier, 3)
        XCTAssertEqual(word.gameTierQuarters, 0)
        XCTAssertEqual(word.gameTierBase, 3)
        XCTAssertFalse(word.isSyncDirty, "a pull does not mark the row dirty")
        XCTAssertEqual(word.serverUpdatedAt, newer)
    }

    func testAPulledRowFromAnOlderClientMakesTheNextGameStepStartFromZero() async throws {
        let id = UUID()
        // An older app moved the tier to 2 and left the counter at 2 quarters on base 1.
        _ = try await store.applyWords([try Kit.validated(Kit.remoteWord(id: id, updatedAt: t0.addingTimeInterval(-60),
                                                                   tier: 2, gameQuarters: 2, gameBase: 1))])
        let context = ModelContext(container)
        let word = try XCTUnwrap(context.fetch(FetchDescriptor<Word>()).first { $0.uuid == id })
        XCTAssertEqual(word.gameTierQuarters, 2)
        KnowledgeProgressService.applyGameStep(1, to: word)
        XCTAssertEqual(word.gameTierQuarters, 1, "the stale quarters restarted from 0")
        XCTAssertEqual(word.gameTierBase, 2)
    }

    func testAnInvalidServerCounterNeverRejectsTheWordAndIsPulledAsDefaults() async throws {
        let id = UUID()
        _ = try await store.applyWords([try Kit.validated(Kit.remoteWord(id: id, updatedAt: t0.addingTimeInterval(-60),
                                                                   tier: 2, gameQuarters: 9, gameBase: 8))])
        let word = try XCTUnwrap(Kit.word(container, id))
        XCTAssertEqual(word.knowledgeTier, 2)
        XCTAssertEqual(word.gameTierQuarters, 0)
        XCTAssertNil(word.gameTierBase)
    }

    func testALocallyCorruptCounterIsPushedAsTheDefaults() async throws {
        let id = try Kit.insertWord(container, polish: "c")
        try Kit.edit(container, id, at: t0) {
            $0.gameTierQuarters = 7
            $0.gameTierBase = 9
        }
        let pendingBatch = try await store.pendingWords(ownerID: Kit.owner, now: t0, excluding: [])
        let row = try XCTUnwrap(pendingBatch.rows.first)
        XCTAssertEqual(row.payload.gameTierQuarters, 0)
        XCTAssertNil(row.payload.gameTierBase)
    }
}
