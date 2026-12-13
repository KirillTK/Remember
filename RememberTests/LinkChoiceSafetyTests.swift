import SwiftData
import XCTest
@testable import Remember

/// Data-loss guards around the sign-in link choice (import / don't import), local and server side.
@MainActor
final class LinkChoiceSafetyTests: XCTestCase {
    private typealias Kit = SyncTestKit
    private let t0 = SyncTestKit.t0
    private let accountA = UUID()
    private let accountB = SyncTestKit.owner
    private let synced = SyncTestKit.t0.addingTimeInterval(-600)

    private var container: ModelContainer!
    private var remote: InMemorySyncRemote!
    private var state: UserDefaultsSyncStateRepository!
    private var suite = ""
    private var sut: SwiftDataSyncStore!

    private var accountBAuth: AuthAccount { AuthAccount(userID: accountB, email: nil, provider: .google) }

    override func setUpWithError() throws {
        container = try Kit.makeContainer()
        remote = InMemorySyncRemote(currentUserID: accountB, clock: { self.t0 })
        suite = "LinkChoiceSafetyTests.\(UUID().uuidString)"
        state = UserDefaultsSyncStateRepository(defaults: UserDefaults(suiteName: suite)!)
        sut = SwiftDataSyncStore(container: container, now: { self.t0 })
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func makeStore() throws -> (SyncStore, WorkspaceStore) {
        let workspaces = WorkspaceStore(repository: SwiftDataWorkspaceRepository(container: container),
                                        activeRepository: UserDefaultsActiveWorkspaceRepository(
                                            defaults: UserDefaults(suiteName: suite)!))
        try workspaces.load()
        let folders = FolderLibraryStore.inLegacyWorkspace(repository: SwiftDataFolderRepository(container: container))
        let engine = SyncEngine(remote: remote, local: sut, state: state, now: { self.t0 })
        return (SyncStore(engine: engine, state: state, workspaces: workspaces, folders: folders, achievements: nil,
                          logger: nil, debounce: .milliseconds(20), now: { self.t0 }), workspaces)
    }

    private struct Counts: Equatable {
        var workspaces = 0, folders = 0, words = 0, memberships = 0, studyDays = 0, reviewLogs = 0
    }

    private func counts() throws -> Counts {
        let context = ModelContext(container)
        return Counts(workspaces: try context.fetchCount(FetchDescriptor<Workspace>()),
                      folders: try context.fetchCount(FetchDescriptor<WordFolder>()),
                      words: try context.fetchCount(FetchDescriptor<Word>()),
                      memberships: try context.fetchCount(FetchDescriptor<FolderMembership>()),
                      studyDays: try context.fetchCount(FetchDescriptor<StudyDay>()),
                      reviewLogs: try context.fetchCount(FetchDescriptor<ReviewLogEntry>()))
    }

    /// One row of every synced kind, all clean (as if fully synced to account A).
    private func insertCleanData() throws {
        try Kit.insertWorkspace(container, syncedAt: synced)
        let folder = try Kit.insertFolder(container, syncedAt: synced)
        try Kit.insertWord(container, folders: [folder], syncedAt: synced)
        let context = ModelContext(container)
        let day = StudyDay(day: "2026-12-01", createdAt: synced)
        day.serverUpdatedAt = day.updatedAt
        context.insert(day)
        let word = try XCTUnwrap(Kit.words(container).first)
        let log = ReviewLogEntry(wordID: word.uuid ?? UUID(), workspaceID: WorkspaceID.legacy, mode: .flashcards,
                                 transition: SRSEngine.transition(.good, from: SRSState(word: word), now: t0),
                                 rating: .good, affectsSchedule: true, reviewedAt: synced)
        log.uploadedAt = synced
        context.insert(log)
        try context.save()
    }

    private func seedAccountRows(for user: UUID, word: String) {
        remote.seed(workspaces: [Kit.remoteWorkspace(updatedAt: synced).with(userID: user)],
                    words: [Kit.remoteWord(term: word, updatedAt: synced).with(userID: user)])
    }

    private func pushedNothing() -> Bool {
        remote.upsertedWorkspaceBatches.allSatisfy(\.isEmpty) && remote.upsertedWordBatches.allSatisfy(\.isEmpty)
            && remote.upsertedFolderBatches.allSatisfy(\.isEmpty) && remote.upsertedMembershipBatches.allSatisfy(\.isEmpty)
            && remote.upsertedStudyDayBatches.allSatisfy(\.isEmpty) && remote.insertedReviewLogBatches.allSatisfy(\.isEmpty)
    }

    private func waitForSynced(_ store: SyncStore) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while true {
            if case .synced = store.status { return }
            guard ContinuousClock.now < deadline else { return XCTFail("timed out waiting for synced") }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: 1 and 2: the server is never changed

    func testReplaceNeverPushesAndLeavesBothAccountsServerRowsUntouched() async throws {
        try insertCleanData()
        try state.save(SyncState(linkedAccountID: accountA, capabilityVersion: SyncEngine.capabilityVersion))
        seedAccountRows(for: accountA, word: "ala")
        seedAccountRows(for: accountB, word: "bob")
        let before = remote.server
        let (store, _) = try makeStore()

        store.accountDidChange(accountBAuth)
        XCTAssertEqual(store.linkChoice?.fullySynced, true)
        store.declineImport()
        await waitForSynced(store)

        XCTAssertTrue(pushedNothing(), "replace must not upsert or delete anything on the server")
        XCTAssertEqual(remote.server.words, before.words)
        XCTAssertEqual(remote.server.workspaces, before.workspaces)
        XCTAssertEqual(remote.server.folders, before.folders)
        XCTAssertEqual(remote.server.memberships, before.memberships)
        XCTAssertEqual(remote.server.studyDays, before.studyDays)
        XCTAssertEqual(remote.server.reviewLogs.count, before.reviewLogs.count)
        XCTAssertEqual(try Kit.words(container).map(\.polish), ["bob"], "only B's words are local now")
    }

    func testImportNeverModifiesTheOldAccountsServerRows() async throws {
        try Kit.insertWorkspace(container)
        try Kit.insertWord(container, polish: "new")
        try state.save(SyncState(linkedAccountID: accountA, capabilityVersion: SyncEngine.capabilityVersion))
        seedAccountRows(for: accountA, word: "ala")
        let before = remote.server
        let (store, _) = try makeStore()

        store.accountDidChange(accountBAuth)
        store.confirmLinkToCurrentAccount()
        await waitForSynced(store)

        XCTAssertEqual(remote.server.words.filter { $0.key.userID == accountA }, before.words)
        XCTAssertEqual(remote.server.workspaces.filter { $0.key.userID == accountA }, before.workspaces)
        let sent = remote.upsertedWordBatches.flatMap { $0 }.map(\.userID)
            + remote.upsertedWorkspaceBatches.flatMap { $0 }.map(\.userID)
        XCTAssertFalse(sent.isEmpty)
        XCTAssertTrue(sent.allSatisfy { $0 == accountB }, "every uploaded row belongs to the signed-in account")
    }

    // MARK: 3: replace refuses unsynced rows

    private func assertRefuses(_ what: String, file: StaticString = #filePath, line: UInt = #line,
                               _ spoil: () throws -> Void) throws {
        try insertCleanData()
        XCTAssertTrue(try sut.localSummary().fullySynced, "precondition", file: file, line: line)
        try spoil()
        let before = try counts()
        XCTAssertFalse(try sut.replaceAllLocalData(allowingUnsynced: false), what, file: file, line: line)
        XCTAssertEqual(try counts(), before, "\(what): nothing deleted", file: file, line: line)
    }

    private func mutate<M: PersistentModel>(_ type: M.Type, _ change: (M) -> Void) throws {
        let context = ModelContext(container)
        for row in try context.fetch(FetchDescriptor<M>()) { change(row) }
        try context.save()
    }

    func testReplaceRefusesEveryKindOfUnsyncedRow() throws {
        try assertRefuses("word never synced") { try mutate(Word.self) { $0.serverUpdatedAt = nil } }
        tearDownRows()
        try assertRefuses("word sentinel") { try mutate(Word.self) { $0.serverUpdatedAt = SwiftDataSyncStore.relinkSentinel } }
        tearDownRows()
        try assertRefuses("word edited") { try mutate(Word.self) { $0.updatedAt = self.t0 } }
        tearDownRows()
        try assertRefuses("workspace edited") { try mutate(Workspace.self) { $0.updatedAt = self.t0 } }
        tearDownRows()
        try assertRefuses("folder edited") { try mutate(WordFolder.self) { $0.updatedAt = self.t0 } }
        tearDownRows()
        try assertRefuses("membership edited") { try mutate(FolderMembership.self) { $0.updatedAt = self.t0 } }
        tearDownRows()
        try assertRefuses("study day edited") { try mutate(StudyDay.self) { $0.updatedAt = self.t0 } }
        tearDownRows()
        try assertRefuses("review log not uploaded") { try mutate(ReviewLogEntry.self) { $0.uploadedAt = nil } }
    }

    private func tearDownRows() {
        let context = ModelContext(container)
        try? context.delete(model: Workspace.self)
        try? context.delete(model: WordFolder.self)
        try? context.delete(model: Word.self)
        try? context.delete(model: FolderMembership.self)
        try? context.delete(model: StudyDay.self)
        try? context.delete(model: ReviewLogEntry.self)
        try? context.save()
    }

    func testRowEditedAfterTheSummaryMakesDeclineAskInsteadOfDeleting() async throws {
        try insertCleanData()
        try state.save(SyncState(linkedAccountID: accountA, capabilityVersion: SyncEngine.capabilityVersion))
        let (store, _) = try makeStore()
        store.accountDidChange(accountBAuth)
        XCTAssertEqual(store.linkChoice?.fullySynced, true)
        let before = try counts()

        try mutate(Word.self) { $0.updatedAt = self.t0 }
        store.declineImport()
        await Task.yield()

        XCTAssertTrue(store.isConfirmingDiscard, "a row became dirty: the second confirmation is required")
        XCTAssertEqual(try counts(), before)
        XCTAssertEqual(state.load().linkedAccountID, accountA)
    }

    func testOtherAccountsLeftoversWithoutActiveWordsNeverReachTheNewAccount() async throws {
        // A's copy: a dirty workspace tombstone (same id as B's live workspace), a folder, a study day, a review log.
        let workspaceID = try Kit.insertWorkspace(container, deletedAt: t0)
        try Kit.insertFolder(container)
        let context = ModelContext(container)
        context.insert(StudyDay(day: "2026-12-01", createdAt: synced))
        context.insert(ReviewLogEntry(wordID: UUID(), workspaceID: workspaceID, mode: .flashcards,
                                      transition: SRSEngine.transition(.good, from: SRSState(word: Word(russian: "а", polish: "a", side: .translation, createdAt: synced, category: .other)), now: t0),
                                      rating: .good, affectsSchedule: true, reviewedAt: synced))
        try context.save()
        try state.save(SyncState(linkedAccountID: accountA, capabilityVersion: SyncEngine.capabilityVersion))
        remote.seed(workspaces: [Kit.remoteWorkspace(updatedAt: synced)])
        let (store, _) = try makeStore()

        store.accountDidChange(accountBAuth)
        XCTAssertNil(store.linkChoice, "no active words: no popup")
        await waitForSynced(store)

        XCTAssertTrue(remote.upsertedFolderBatches.allSatisfy(\.isEmpty))
        XCTAssertTrue(remote.upsertedStudyDayBatches.allSatisfy(\.isEmpty))
        XCTAssertTrue(remote.insertedReviewLogBatches.allSatisfy(\.isEmpty))
        XCTAssertTrue(remote.upsertedWorkspaceBatches.allSatisfy(\.isEmpty), "the tombstone must not reach B")
        XCTAssertTrue(remote.server.workspaces.values.allSatisfy { $0.deletedAt == nil }, "B's workspace stays live")
        let rows = try counts()
        XCTAssertEqual([rows.folders, rows.studyDays, rows.reviewLogs], [0, 0, 0])
        XCTAssertEqual(try Kit.workspaces(container).filter { $0.deletedAt != nil }.count, 0)
    }

    // MARK: Import revives a guest pair the account deleted

    private let pairID = WorkspaceID.make(term: "pl", translation: "ru")
    private let setFolderID = CatalogFolderID.make(workspaceID: WorkspaceID.make(term: "pl", translation: "ru"),
                                                   setRawValue: "a1.food")

    private func serverWorkspace(_ id: UUID) -> RemoteWorkspaceRecord? {
        remote.server.workspaces[InMemorySyncRemote.Key(userID: accountB, id: id)]
    }

    func testImportRevivesAPairDeletedInTheAccount() async throws {
        try Kit.insertWorkspace(container)
        try Kit.insertWord(container, russian: "гость", polish: "gosc")
        try Kit.insertFolder(container, name: "a1.food", id: setFolderID)
        try mutate(WordFolder.self) { $0.catalogSetRawValue = "a1.food" }
        let oldLive = UUID(), oldDead = UUID()
        remote.seed(
            workspaces: [Kit.remoteWorkspace(updatedAt: synced, deletedAt: synced)],
            words: [Kit.remoteWord(id: oldLive, term: "old", translation: "старый", updatedAt: synced),
                    Kit.remoteWord(id: oldDead, term: "dead", translation: "мертвый", updatedAt: synced, deletedAt: synced)],
            folders: [RemoteFolderRecord(id: setFolderID, userID: accountB, workspaceID: pairID, name: "a1.food",
                                         sortOrder: 0, createdAt: synced, updatedAt: synced, deletedAt: synced,
                                         catalogSet: "a1.food")])
        let before = remote.server
        let (store, _) = try makeStore()

        store.accountDidChange(accountBAuth)
        store.confirmLinkToCurrentAccount()
        await waitForSynced(store)

        XCTAssertEqual(try Kit.workspaces(container).filter { $0.id == pairID }.map { $0.deletedAt == nil }, [true])
        XCTAssertEqual(try Kit.words(container).filter(\.isActive).map(\.polish).sorted(), ["gosc", "old"])
        XCTAssertEqual(try Kit.folders(container).first { $0.id == setFolderID }?.deletedAt, nil)
        XCTAssertNil(serverWorkspace(pairID)?.deletedAt)
        XCTAssertNotNil(serverWorkspace(pairID))
        XCTAssertNil(remote.server.folders[InMemorySyncRemote.Key(userID: accountB, id: setFolderID)]?.deletedAt)
        XCTAssertTrue(remote.server.words.values.contains { $0.term == "gosc" && $0.deletedAt == nil })
        for id in [oldLive, oldDead] {
            let key = InMemorySyncRemote.Key(userID: accountB, id: id)
            XCTAssertEqual(remote.server.words[key], before.words[key], "old server words are not modified")
        }
        XCTAssertEqual(state.load().importedWorkspaceIDs, [])
    }

    func testImportDoesNotReviveAPairAlreadyDeletedLocally() async throws {
        try Kit.insertWorkspace(container, deletedAt: t0)
        try Kit.insertWorkspace(container, term: "de", translation: "ru")
        try Kit.insertWord(container, polish: "haus", workspace: WorkspaceID.make(term: "de", translation: "ru"))
        remote.seed(workspaces: [Kit.remoteWorkspace(updatedAt: synced, deletedAt: synced)])
        let (store, _) = try makeStore()

        store.accountDidChange(accountBAuth)
        XCTAssertNotNil(store.linkChoice)
        store.confirmLinkToCurrentAccount()
        await waitForSynced(store)

        XCTAssertNotNil(try Kit.workspaces(container).first { $0.id == pairID }?.deletedAt)
        let pushedLive = remote.upsertedWorkspaceBatches.flatMap { $0 }.filter { $0.id == pairID && $0.deletedAt == nil }
        XCTAssertTrue(pushedLive.isEmpty, "a pair deleted before the import is never revived")
    }

    /// Scope decision: only guest (never synced) pairs are covered; a pair linked to another account follows the normal rule.
    func testImportDoesNotReviveAPairLinkedToAnotherAccount() async throws {
        try Kit.insertWorkspace(container, syncedAt: synced)
        try Kit.insertWord(container, polish: "kot", syncedAt: synced)
        try state.save(SyncState(linkedAccountID: accountA, capabilityVersion: SyncEngine.capabilityVersion))
        remote.seed(workspaces: [Kit.remoteWorkspace(updatedAt: synced, deletedAt: synced)])
        let (store, _) = try makeStore()

        store.accountDidChange(accountBAuth)
        store.confirmLinkToCurrentAccount()
        await waitForSynced(store)

        XCTAssertNotNil(try Kit.workspaces(container).first { $0.id == pairID }?.deletedAt)
        XCTAssertEqual(state.load().importedWorkspaceIDs, [])
    }

    func testLinkWithoutPopupRecordsNoImportedWorkspaces() async throws {
        try Kit.insertWorkspace(container)
        let (store, _) = try makeStore()

        store.accountDidChange(accountBAuth)

        XCTAssertNil(store.linkChoice, "no active words: no popup")
        XCTAssertEqual(state.load().linkedAccountID, accountB)
        XCTAssertTrue(state.load().importedWorkspaceIDs.isEmpty)
        await waitForSynced(store)
    }

    func testFailedReplaceKeepsTheChoiceOpen() async throws {
        try unsyncedGuest()
        let flaky = FlakyState(inner: state)
        let workspaces = WorkspaceStore(repository: SwiftDataWorkspaceRepository(container: container),
                                        activeRepository: UserDefaultsActiveWorkspaceRepository(
                                            defaults: UserDefaults(suiteName: suite)!))
        let folders = FolderLibraryStore.inLegacyWorkspace(repository: SwiftDataFolderRepository(container: container))
        let engine = SyncEngine(remote: remote, local: sut, state: flaky, now: { self.t0 })
        let store = SyncStore(engine: engine, state: flaky, workspaces: workspaces, folders: folders, achievements: nil,
                              logger: nil, debounce: .milliseconds(20), now: { self.t0 })
        store.accountDidChange(accountBAuth)
        flaky.failing = true
        store.isPresentingLinkChoice = false // the alert binding resets it on any button
        store.declineImport()
        await Task.yield()
        store.confirmDiscard()
        XCTAssertEqual(store.status, .accountMismatch)
        XCTAssertTrue(store.isPresentingLinkChoice, "the user can choose again")
        XCTAssertNotNil(store.linkChoice)
    }

    // MARK: 4, 5, 6: nothing is lost without an explicit delete

    private func unsyncedGuest() throws {
        try Kit.insertWorkspace(container)
        let folder = try Kit.insertFolder(container)
        try Kit.insertWord(container, folders: [folder])
    }

    func testCancelAndDismissKeepEveryLocalRow() async throws {
        try unsyncedGuest()
        let before = try counts()
        let (store, _) = try makeStore()
        store.accountDidChange(accountBAuth)
        store.declineImport()
        await Task.yield()
        XCTAssertTrue(store.isConfirmingDiscard)
        store.cancelDiscard()
        await Task.yield()
        XCTAssertEqual(try counts(), before)
        store.isPresentingLinkChoice = false // popup dismissed without a choice
        XCTAssertEqual(try counts(), before)
        XCTAssertNil(state.load().linkedAccountID)
    }

    func testSignOutKeepsEveryLocalRowAndTheLink() async throws {
        try unsyncedGuest()
        let before = try counts()
        let (store, _) = try makeStore()
        store.accountDidChange(accountBAuth)
        store.confirmLinkToCurrentAccount()
        await waitForSynced(store)
        let rows = try counts()
        XCTAssertGreaterThanOrEqual(rows.words, before.words)

        store.accountDidChange(nil)
        XCTAssertEqual(try counts(), rows)
        XCTAssertEqual(state.load().linkedAccountID, accountB)
    }

    func testSameAccountAgainNeverAsksOrDeletes() async throws {
        try unsyncedGuest()
        try state.save(SyncState(linkedAccountID: accountB, capabilityVersion: SyncEngine.capabilityVersion))
        let before = try counts()
        let (store, _) = try makeStore()
        store.accountDidChange(accountBAuth)
        XCTAssertNil(store.linkChoice)
        XCTAssertFalse(store.isPresentingLinkChoice)
        XCTAssertNotEqual(store.status, .accountMismatch)
        await waitForSynced(store)
        XCTAssertEqual(try counts().words, before.words)
    }

    func testAccountDeletionNeverAsksOrDeletesLocalRows() async throws {
        try unsyncedGuest()
        try state.save(SyncState(linkedAccountID: accountB, capabilityVersion: SyncEngine.capabilityVersion))
        let before = try counts()
        let (store, _) = try makeStore()
        store.accountDidChange(accountBAuth)
        await waitForSynced(store)
        let rows = try counts()
        XCTAssertGreaterThanOrEqual(rows.words, before.words)

        store.suspendForAccountDeletion()
        store.finishAccountDeletion(deleted: false)
        XCTAssertFalse(store.isPresentingLinkChoice)
        await waitForSynced(store)
        store.suspendForAccountDeletion()
        store.finishAccountDeletion(deleted: true)
        XCTAssertFalse(store.isPresentingLinkChoice)
        XCTAssertFalse(store.isConfirmingDiscard)
        XCTAssertEqual(try counts(), rows)
    }
}

private extension RemoteWordRecord {
    func with(userID: UUID) -> RemoteWordRecord {
        RemoteWordRecord(id: id, userID: userID, workspaceID: workspaceID, term: term, translation: translation,
                         enteredSide: enteredSide, category: category, createdAt: createdAt, updatedAt: updatedAt,
                         deletedAt: deletedAt, easeFactor: easeFactor, intervalDays: intervalDays,
                         repetitions: repetitions, dueDate: dueDate, lastReviewGrade: lastReviewGrade,
                         knowledgeTier: knowledgeTier, consecutiveSoftMisses: consecutiveSoftMisses)
    }
}

private extension RemoteWorkspaceRecord {
    func with(userID: UUID) -> RemoteWorkspaceRecord {
        RemoteWorkspaceRecord(id: id, userID: userID, termLanguage: termLanguage,
                              translationLanguage: translationLanguage, sortOrder: sortOrder, createdAt: createdAt,
                              updatedAt: updatedAt, deletedAt: deletedAt, dailyMinutes: dailyMinutes)
    }
}

private final class FlakyState: SyncStateRepository, @unchecked Sendable {
    let inner: UserDefaultsSyncStateRepository
    var failing = false
    init(inner: UserDefaultsSyncStateRepository) { self.inner = inner }
    func load() -> SyncState { inner.load() }
    func save(_ state: SyncState) throws {
        if failing { throw URLError(.cannotWriteToFile) }
        try inner.save(state)
    }
}
