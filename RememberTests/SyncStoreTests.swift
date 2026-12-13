import SwiftData
import XCTest
@testable import Remember

@MainActor
final class SyncStoreTests: XCTestCase {
    private typealias Kit = SyncTestKit
    private let t0 = SyncTestKit.t0
    private let owner = SyncTestKit.owner

    private var container: ModelContainer!
    private var remote: InMemorySyncRemote!
    private var state: UserDefaultsSyncStateRepository!
    private var folders: FolderLibraryStore!
    private var workspaces: WorkspaceStore!
    private var spy: AppLogSpy!
    private var suite = ""
    private var appNow = SyncTestKit.t0

    private var account: AuthAccount { AuthAccount(userID: owner, email: "secret.person@example.com", provider: .google) }

    override func setUpWithError() throws {
        container = try Kit.makeContainer()
        remote = InMemorySyncRemote(currentUserID: owner, clock: { self.t0 })
        suite = "SyncStoreTests.\(UUID().uuidString)"
        state = UserDefaultsSyncStateRepository(defaults: UserDefaults(suiteName: suite)!)
        folders = FolderLibraryStore.inLegacyWorkspace(repository: SwiftDataFolderRepository(container: container))
        workspaces = WorkspaceStore(repository: SwiftDataWorkspaceRepository(container: container),
                                    activeRepository: UserDefaultsActiveWorkspaceRepository(
                                        defaults: UserDefaults(suiteName: suite)!))
        // The pl ← ru workspace every legacy-shaped row belongs to (not on the server yet: it is pushed).
        try Kit.insertWorkspace(container)
        try workspaces.load()
        spy = AppLogSpy()
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func makeStore(engine: Bool = true, achievements: AchievementStore? = nil,
                           debounce: Duration = .milliseconds(20), foreground: TimeInterval = 30) -> SyncStore {
        let engine = engine ? SyncEngine(remote: remote, local: SwiftDataSyncStore(container: container, now: { self.t0 }),
                                         state: state, now: { self.t0 }) : nil
        return SyncStore(engine: engine, state: state, workspaces: workspaces, folders: folders, achievements: achievements, logger: spy,
                         debounce: debounce, foregroundInterval: foreground, now: { self.appNow })
    }

    private func waitUntil(_ what: String, timeout: Duration = .seconds(10), file: StaticString = #filePath,
                           line: UInt = #line, _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else { return XCTFail("timed out waiting for \(what)", file: file, line: line) }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private func waitForSynced(_ store: SyncStore, file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil("synced", file: file, line: line) {
            if case .synced = store.status { return true }
            return false
        }
    }

    private func count(_ call: String) -> Int { remote.callLog.filter { $0 == call }.count }

    // MARK: Workspaces

    func testWorkspacesReloadAfterAPullAndPullFinishedIsExposed() async throws {
        remote.seed(workspaces: [Kit.remoteWorkspace(term: "de", translation: "ru", sortOrder: 1,
                                                     updatedAt: t0.addingTimeInterval(-60))])
        let store = makeStore()
        XCTAssertFalse(store.workspacePullFinished)
        XCTAssertEqual(workspaces.options.count, 1)

        store.accountDidChange(account)
        await waitForSynced(store)

        XCTAssertTrue(store.workspacePullFinished)
        XCTAssertEqual(workspaces.options.map(\.termCode), ["pl", "de"], "reloaded after the pull")

        store.accountDidChange(nil)
        XCTAssertFalse(store.workspacePullFinished, "reset when the account changes")
    }

    func testPulledWorkspacesAreLoadedBeforePullFinishedIsSet() async throws {
        // A fresh install: no local workspace, the account has one. The gate must never see
        // "pull finished" with an empty workspace list (it would flash the wizard).
        let fresh = try Kit.makeContainer()
        let freshWorkspaces = WorkspaceStore(repository: SwiftDataWorkspaceRepository(container: fresh),
                                             activeRepository: UserDefaultsActiveWorkspaceRepository(
                                                defaults: UserDefaults(suiteName: suite)!))
        try freshWorkspaces.load()
        XCTAssertNil(freshWorkspaces.activeID)
        remote.seed(workspaces: [Kit.remoteWorkspace(term: "de", translation: "ru", updatedAt: t0.addingTimeInterval(-60))])
        let engine = SyncEngine(remote: remote, local: SwiftDataSyncStore(container: fresh, now: { self.t0 }),
                                state: state, now: { self.t0 })
        let store = SyncStore(engine: engine, state: state, workspaces: freshWorkspaces,
                              folders: FolderLibraryStore.inLegacyWorkspace(repository: SwiftDataFolderRepository(container: fresh)),
                              achievements: nil, logger: spy, debounce: .milliseconds(20), now: { self.appNow })

        store.accountDidChange(account)
        await waitUntil("workspace pull finished") { store.workspacePullFinished }

        XCTAssertEqual(freshWorkspaces.options.map(\.termCode), ["de"])
        XCTAssertNotNil(freshWorkspaces.activeID)
    }

    func testGateInputsFollowTheAccountAndTheTransport() async {
        let store = makeStore()
        XCTAssertTrue(store.isAvailable)
        XCTAssertFalse(store.isLinkedToCurrentAccount, "signed out")
        store.accountDidChange(account)
        XCTAssertTrue(store.isLinkedToCurrentAccount)
        await waitForSynced(store)
        XCTAssertTrue(store.isLinkedToCurrentAccount)
        store.accountDidChange(nil)
        XCTAssertFalse(store.isLinkedToCurrentAccount)

        let none = makeStore(engine: false)
        XCTAssertFalse(none.isAvailable)
        XCTAssertFalse(none.isLinkedToCurrentAccount)
    }

    // MARK: Account changes

    func testNoAccountMeansSignedOutAndNoEngineMeansUnavailable() {
        let store = makeStore()
        XCTAssertEqual(store.status, .signedOut)
        store.accountDidChange(nil)
        XCTAssertEqual(store.status, .signedOut)
        XCTAssertFalse(store.canSyncNow)

        let none = makeStore(engine: false)
        XCTAssertEqual(none.status, .unavailable)
        none.accountDidChange(account)
        XCTAssertEqual(none.status, .unavailable)
    }

    func testFirstAccountLinksThenSyncs() async throws {
        let store = makeStore()
        store.accountDidChange(account)
        await waitForSynced(store)
        XCTAssertEqual(state.load().linkedAccountID, owner)
        XCTAssertEqual(spy.events.filter { $0 == .syncLinked }.count, 1)
        XCTAssertEqual(spy.entries.first { $0.event == .syncLinked }?.properties[.relink], .bool(false))
    }

    // MARK: Link choice

    private func makeUnsyncedGuest() throws {
        try workspaces.load()
        try Kit.insertWord(container, polish: "kot")
    }

    func testGuestWithWordsAsksBeforeLinkingAndStartsNoCycle() async throws {
        try makeUnsyncedGuest()
        let store = makeStore()
        store.accountDidChange(account)
        XCTAssertEqual(store.status, .accountMismatch)
        XCTAssertEqual(store.linkChoice, SyncStore.LinkChoice(words: 1, fromOtherAccount: false, fullySynced: false))
        XCTAssertTrue(store.isPresentingLinkChoice)
        XCTAssertNil(state.load().linkedAccountID)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(remote.callCount, 0)
    }

    func testNoWordsLinksAutomaticallyForGuestAndOtherAccount() async throws {
        let guest = makeStore()
        guest.accountDidChange(account)
        await waitForSynced(guest)
        XCTAssertNil(guest.linkChoice)
        XCTAssertEqual(state.load().linkedAccountID, owner)

        try state.save(SyncState(linkedAccountID: UUID(), capabilityVersion: SyncEngine.capabilityVersion))
        let other = makeStore()
        other.accountDidChange(account)
        await waitForSynced(other)
        XCTAssertFalse(other.isPresentingLinkChoice)
        XCTAssertEqual(state.load().linkedAccountID, owner)
    }

    func testImportClearsThePopupAndUploads() async throws {
        try makeUnsyncedGuest()
        let store = makeStore()
        store.accountDidChange(account)
        store.confirmLinkToCurrentAccount()
        XCTAssertFalse(store.isPresentingLinkChoice)
        XCTAssertNil(store.linkChoice)
        await waitForSynced(store)
        XCTAssertEqual(remote.server.words.count, 1)
    }

    // MARK: Import and remote tombstones

    private func pairID() -> UUID { WorkspaceID.make(term: "pl", translation: "ru") }

    /// Ordinary sync keeps the rule "delete wins": no Import choice, no exception.
    func testRemoteTombstoneStillWinsOverConcurrentEditWithoutImport() async throws {
        try state.save(SyncState(linkedAccountID: owner, capabilityVersion: SyncEngine.capabilityVersion))
        remote.seed(workspaces: [Kit.remoteWorkspace(updatedAt: t0.addingTimeInterval(-60),
                                                     deletedAt: t0.addingTimeInterval(-60))])
        let store = makeStore()

        store.accountDidChange(account)
        await waitForSynced(store)

        XCTAssertNotNil(try Kit.workspaces(container).first { $0.id == pairID() }?.deletedAt)
    }

    /// The Import exception ends with the first successful cycle: a later tombstone wins again.
    func testImportExceptionEndsAfterFirstSuccessfulCycle() async throws {
        try makeUnsyncedGuest()
        remote.seed(workspaces: [Kit.remoteWorkspace(updatedAt: t0.addingTimeInterval(-60),
                                                     deletedAt: t0.addingTimeInterval(-60))])
        let store = makeStore()
        store.accountDidChange(account)
        store.confirmLinkToCurrentAccount()
        await waitForSynced(store)
        XCTAssertEqual(try Kit.workspaces(container).first { $0.id == pairID() }?.deletedAt, nil)
        XCTAssertTrue(state.load().importedWorkspaceIDs.isEmpty)

        // A local edit after the cycle, then a newer tombstone on the server.
        let context = ModelContext(container)
        for workspace in try context.fetch(FetchDescriptor<Workspace>()) { workspace.updatedAt = t0.addingTimeInterval(100) }
        try context.save()
        remote.seed(workspaces: [Kit.remoteWorkspace(updatedAt: t0.addingTimeInterval(300),
                                                     deletedAt: t0.addingTimeInterval(300))])
        store.syncNow()

        await waitUntil("tombstone applied") {
            (try? Kit.workspaces(self.container).first { $0.id == self.pairID() }?.deletedAt) != nil
        }
    }

    func testDeclineWithUnsyncedRowsAsksToConfirmAndCancelReturnsToThePopup() async throws {
        try makeUnsyncedGuest()
        let store = makeStore()
        store.accountDidChange(account)
        store.declineImport()
        await Task.yield()
        XCTAssertTrue(store.isConfirmingDiscard)
        XCTAssertEqual(try Kit.words(container).count, 1, "nothing deleted yet")
        store.isPresentingLinkChoice = false
        store.cancelDiscard()
        XCTAssertFalse(store.isConfirmingDiscard)
        await Task.yield()
        XCTAssertTrue(store.isPresentingLinkChoice)
        XCTAssertEqual(try Kit.words(container).count, 1)
        XCTAssertNil(state.load().linkedAccountID)
    }

    func testConfirmDiscardReplacesLocalDataAndLinks() async throws {
        try makeUnsyncedGuest()
        remote.seed(workspaces: [Kit.remoteWorkspace(updatedAt: t0.addingTimeInterval(-60))])
        let store = makeStore()
        store.accountDidChange(account)
        store.declineImport()
        store.confirmDiscard()
        XCTAssertEqual(state.load().linkedAccountID, owner)
        XCTAssertTrue(try Kit.words(container).isEmpty)
        XCTAssertNil(workspaces.activeID, "the gate waits for the account's workspaces")
        XCTAssertFalse(store.isPresentingLinkChoice)
        XCTAssertFalse(store.isConfirmingDiscard)
        await waitForSynced(store)
        XCTAssertEqual(spy.entries.first { $0.event == .syncReplaced }?.properties[.relink], .bool(true))
    }

    func testFullySyncedOtherAccountCopyIsReplacedWithoutConfirmation() async throws {
        try state.save(SyncState(linkedAccountID: UUID(), capabilityVersion: SyncEngine.capabilityVersion))
        let stamp = t0.addingTimeInterval(-600)
        let context = ModelContext(container)
        for workspace in try context.fetch(FetchDescriptor<Workspace>()) { workspace.serverUpdatedAt = workspace.lastModifiedAt }
        try context.save()
        try Kit.insertWord(container, polish: "kot", syncedAt: stamp)
        let store = makeStore()
        store.accountDidChange(account)
        XCTAssertEqual(store.linkChoice, SyncStore.LinkChoice(words: 1, fromOtherAccount: true, fullySynced: true))
        store.declineImport()
        XCTAssertFalse(store.isConfirmingDiscard)
        XCTAssertTrue(try Kit.words(container).isEmpty)
        XCTAssertEqual(state.load().linkedAccountID, owner)
    }

    func testSigningOutClearsThePopup() throws {
        try makeUnsyncedGuest()
        let store = makeStore()
        store.accountDidChange(account)
        store.accountDidChange(nil)
        XCTAssertFalse(store.isPresentingLinkChoice)
        XCTAssertNil(store.linkChoice)
    }

    func testSameAccountAfterRelaunchDoesNotRelink() async throws {
        try state.save(SyncState(linkedAccountID: owner, capabilityVersion: SyncEngine.capabilityVersion))
        let store = makeStore()
        store.accountDidChange(account)
        await waitForSynced(store)
        XCTAssertFalse(spy.events.contains(.syncLinked))
    }

    func testDifferentAccountPausesWithOneMismatchLogAndNoUploads() async throws {
        try Kit.insertWord(container)
        try state.save(SyncState(linkedAccountID: UUID(), capabilityVersion: SyncEngine.capabilityVersion))
        let store = makeStore()
        store.accountDidChange(account)
        XCTAssertEqual(store.status, .accountMismatch)
        store.syncNow()
        store.localDataChanged()
        store.sceneDidBecomeActive()
        await store.syncBeforeLeaving()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(remote.callCount, 0)
        XCTAssertEqual(spy.events.filter { $0 == .syncLinkChoice }.count, 1)
        XCTAssertFalse(store.canSyncNow)
        XCTAssertFalse(store.isLinkedToCurrentAccount, "the gate must not wait for a pull that never runs")
    }

    func testConfirmLinkUploadsAndOnlyWorksFromMismatch() async throws {
        try Kit.insertWord(container, polish: "kot")
        let store = makeStore()
        store.confirmLinkToCurrentAccount()
        XCTAssertEqual(store.status, .signedOut, "ignored outside the mismatch state")

        try state.save(SyncState(linkedAccountID: UUID(), capabilityVersion: SyncEngine.capabilityVersion))
        store.accountDidChange(account)
        XCTAssertEqual(store.status, .accountMismatch)
        store.confirmLinkToCurrentAccount()
        await waitForSynced(store)
        XCTAssertEqual(state.load().linkedAccountID, owner)
        XCTAssertEqual(remote.server.words.count, 1)
        XCTAssertEqual(spy.entries.last { $0.event == .syncLinked }?.properties[.relink], .bool(true))
    }

    // MARK: Triggers

    func testThreeChangesWithinTheDebounceRunOneCycle() async throws {
        let store = makeStore(debounce: .milliseconds(150))
        store.accountDidChange(account)
        await waitForSynced(store)
        let before = count("fetchWords")
        store.localDataChanged()
        store.localDataChanged()
        store.localDataChanged()
        await waitUntil("one debounced cycle") { self.count("fetchWords") == before + 1 }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(count("fetchWords"), before + 1)
    }

    // MARK: Sessions

    private func syncedStore(debounce: Duration = .milliseconds(20)) async -> SyncStore {
        let store = makeStore(debounce: debounce)
        store.accountDidChange(account)
        await waitForSynced(store)
        return store
    }

    private func completedTriggers() -> [LogValue] {
        spy.entries.filter { $0.event == .syncCompleted }.compactMap { $0.properties[.trigger] }
    }

    func testChangesDuringASessionStartNoCycleAndOneRunsAtItsEnd() async throws {
        let store = await syncedStore()
        let before = count("fetchWorkspaces")
        let token = UUID()
        store.sessionDidBegin(token)
        try Kit.insertWord(container, polish: "answer")
        store.localDataChanged()
        store.localDataChanged()
        store.localDataChanged()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(count("fetchWorkspaces"), before, "no cycle and no debounce timer in a session")

        store.sessionDidEnd(token)
        await waitUntil("session-end cycle") { self.completedTriggers().last == .name("session_end") }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(count("fetchWorkspaces"), before + 1)
        XCTAssertEqual(remote.callLog.filter { $0 == "upsertWords" }.count, 1, "the session's change was pushed")
    }

    func testNestedSessionsSyncOnlyAfterTheLast() async throws {
        let store = await syncedStore()
        let before = count("fetchWorkspaces")
        let (a, b) = (UUID(), UUID())
        store.sessionDidBegin(a)
        store.sessionDidBegin(b)
        store.localDataChanged()
        store.sessionDidEnd(a)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(count("fetchWorkspaces"), before)

        store.sessionDidEnd(b)
        await waitUntil("one cycle") { self.count("fetchWorkspaces") == before + 1 }
    }

    func testRepeatedBeginWithOneTokenNeedsOneEnd() async throws {
        let store = await syncedStore()
        let before = count("fetchWorkspaces")
        let token = UUID()
        store.sessionDidBegin(token)
        store.sessionDidBegin(token)
        store.localDataChanged()
        store.sessionDidEnd(token)
        await waitUntil("one cycle") { self.count("fetchWorkspaces") == before + 1 }
        await waitForSynced(store)

        store.sessionDidEnd(token)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(count("fetchWorkspaces"), before + 1, "a second end does nothing")
    }

    func testForegroundDuringASessionStartsNothing() async throws {
        let store = await syncedStore()
        let before = count("fetchWorkspaces")
        let token = UUID()
        store.sessionDidBegin(token)
        appNow = appNow.addingTimeInterval(120)
        store.sceneDidBecomeActive()
        store.sessionDidEnd(token)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(count("fetchWorkspaces"), before)
    }

    func testSessionWithoutChangesStartsNoCycleAtItsEnd() async throws {
        let store = await syncedStore()
        let before = count("fetchWorkspaces")
        let token = UUID()
        store.sessionDidBegin(token)
        store.sessionDidEnd(token)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(count("fetchWorkspaces"), before)
    }

    func testPendingDebounceIsDeferredWhenASessionBegins() async throws {
        let store = await syncedStore(debounce: .milliseconds(100))
        let before = count("fetchWorkspaces")
        store.localDataChanged()
        let token = UUID()
        store.sessionDidBegin(token)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(count("fetchWorkspaces"), before, "the change just before the session waits")

        store.sessionDidEnd(token)
        await waitUntil("one cycle") { self.count("fetchWorkspaces") == before + 1 }
    }

    func testCancelledLeavingWaitStillSyncsAtSessionEnd() async throws {
        let store = await syncedStore()
        let token = UUID()
        store.sessionDidBegin(token)
        store.localDataChanged()
        remote.callDelay = .seconds(30)
        store.syncNow()
        await waitUntil("cycle running") { self.remote.callLog.last == "fetchWorkspaces" }
        let leaving = Task { await store.syncBeforeLeaving() }
        try await Task.sleep(for: .milliseconds(50))
        leaving.cancel()
        await leaving.value
        remote.callDelay = nil
        try await Task.sleep(for: .milliseconds(100))
        let before = count("fetchWorkspaces")

        store.sessionDidEnd(token)

        await waitUntil("session-end cycle") { self.count("fetchWorkspaces") == before + 1 }
    }

    func testSyncBeforeLeavingFlushesMidSession() async throws {
        let store = await syncedStore()
        let token = UUID()
        store.sessionDidBegin(token)
        try Kit.insertWord(container, polish: "answer")
        store.localDataChanged()
        let before = count("fetchWorkspaces")

        await store.syncBeforeLeaving()

        XCTAssertEqual(count("fetchWorkspaces"), before + 1)
        XCTAssertEqual(remote.callLog.filter { $0 == "upsertWords" }.count, 1, "pushed mid-session")
        store.sessionDidEnd(token)
        await waitUntil("session-end cycle") { self.count("fetchWorkspaces") == before + 2 }
        XCTAssertEqual(remote.callLog.filter { $0 == "upsertWords" }.count, 1, "nothing is pushed twice")
    }

    func testFailedLeavingCycleStillSyncsAtSessionEnd() async throws {
        let store = await syncedStore()
        let token = UUID()
        store.sessionDidBegin(token)
        try Kit.insertWord(container, polish: "answer")
        store.localDataChanged()
        remote.failAll = URLError(.notConnectedToInternet)
        await store.syncBeforeLeaving()
        XCTAssertEqual(store.status, .failed)
        remote.failAll = nil
        let before = count("fetchWorkspaces")

        store.sessionDidEnd(token)

        await waitUntil("session-end cycle") { self.count("fetchWorkspaces") == before + 1 }
        await waitUntil("pushed") { self.count("upsertWords") == 1 }
    }

    func testSyncCompletedLogsDurationMs() async throws {
        let store = makeStore()
        store.accountDidChange(account)
        await waitForSynced(store)
        let entry = try XCTUnwrap(spy.entries.first { $0.event == .syncCompleted })
        guard case .int(let ms)? = entry.properties[.durationMs]?.storage else { return XCTFail("duration_ms missing") }
        XCTAssertGreaterThanOrEqual(ms, 0)
    }

    func testTriggerDuringARunSchedulesExactlyOneFollowUp() async throws {
        let store = makeStore()
        var started = 0
        remote.onCall = { name in
            guard name == "fetchFolders" else { return }
            started += 1
            if started == 1 {
                store.syncNow()
                store.syncNow()
                store.syncNow()
            }
        }
        store.accountDidChange(account)
        await waitUntil("two cycles") { self.count("fetchFolders") >= 2 }
        await waitForSynced(store)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(count("fetchFolders"), 2, "the first cycle plus exactly one follow-up")
    }

    func testForegroundIsThrottled() async throws {
        let store = makeStore()
        store.accountDidChange(account)
        await waitForSynced(store)
        let before = count("fetchWords")
        store.sceneDidBecomeActive()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(count("fetchWords"), before, "inside the 30 s window")

        appNow = appNow.addingTimeInterval(31)
        store.sceneDidBecomeActive()
        await waitUntil("foreground cycle") { self.count("fetchWords") == before + 1 }
    }

    func testSyncNowIgnoresTheThrottle() async throws {
        let store = makeStore()
        store.accountDidChange(account)
        await waitForSynced(store)
        let before = count("fetchWords")
        store.syncNow()
        await waitUntil("manual cycle") { self.count("fetchWords") == before + 1 }
    }

    func testSyncBeforeLeavingPullsBeforePushingAndWaitsForCompletion() async throws {
        let store = makeStore()
        store.accountDidChange(account)
        await waitForSynced(store)
        try Kit.insertWord(container, polish: "late")
        remote.seed(words: [Kit.remoteWord(term: "remote", updatedAt: t0.addingTimeInterval(-60))])
        let marker = remote.callLog.count

        await store.syncBeforeLeaving()

        XCTAssertEqual(Array(remote.callLog.dropFirst(marker)),
                       ["fetchWorkspaces", "fetchFolders", "fetchWords", "fetchMemberships", "fetchStudyDays",
                        "upsertWords"],
                       "pull first, then push")
        XCTAssertEqual(remote.server.words.count, 2)
        XCTAssertEqual(try Kit.words(container).count, 2)
    }

    func testSignOutMidRunCancelsWithoutAFailureLog() async throws {
        let store = makeStore()
        remote.onCall = { name in
            if name == "fetchWorkspaces" { store.accountDidChange(nil) }
        }
        store.accountDidChange(account)
        await waitUntil("signed out") { store.status == .signedOut }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(store.status, .signedOut, "the cancelled cycle does not overwrite the status")
        XCTAssertFalse(spy.events.contains(.syncFailed))
    }

    // MARK: Account deletion

    func testSuspendForAccountDeletionStopsCycles() async throws {
        let store = makeStore()
        remote.onCall = { name in
            if name == "fetchWorkspaces" { store.suspendForAccountDeletion() }
        }
        store.accountDidChange(account)
        await waitUntil("suspended") { self.remote.callCount > 0 }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNotEqual(store.status, .syncing, "the cancelled cycle leaves the syncing status")
        let calls = remote.callCount

        store.localDataChanged()
        store.syncNow()
        store.sceneDidBecomeActive()
        await store.syncBeforeLeaving()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(remote.callCount, calls, "nothing starts while the deletion request runs")
        XCTAssertFalse(store.canSyncNow)
        XCTAssertFalse(spy.events.contains(.syncFailed))
    }

    func testFinishedDeletionResetsSyncStateAndNextSignInAsksBeforeUploading() async throws {
        try Kit.insertWord(container, polish: "kot")
        let store = makeStore()
        store.accountDidChange(account)
        store.confirmLinkToCurrentAccount()
        await waitForSynced(store)
        XCTAssertEqual(state.load().linkedAccountID, owner)
        XCTAssertNotNil(state.load().lastSyncedAt)

        store.suspendForAccountDeletion()
        store.finishAccountDeletion(deleted: true)
        // The server deleted everything of the account.
        remote.server = InMemorySyncRemote.Server()
        XCTAssertEqual(state.load(), SyncState())
        XCTAssertEqual(store.status, .signedOut)
        XCTAssertFalse(store.workspacePullFinished)
        XCTAssertEqual(try Kit.words(container).count, 1, "local words are untouched")

        let other = UUID()
        remote.currentUserID = other
        store.accountDidChange(AuthAccount(userID: other, email: nil, provider: .apple))
        XCTAssertEqual(store.status, .accountMismatch, "the words belong to no account now")
        store.confirmLinkToCurrentAccount()
        await waitForSynced(store)
        XCTAssertEqual(state.load().linkedAccountID, other)
        XCTAssertEqual(remote.server.words.count, 1, "the local words are uploaded to the new account")
        XCTAssertEqual(remote.server.words.values.first?.userID, other)
        XCTAssertEqual(try Kit.words(container).count, 1)
        XCTAssertEqual(spy.events.filter { $0 == .syncLinked }.count, 2)
    }

    func testFailedDeletionResumesSyncForTheAccount() async throws {
        try Kit.insertWord(container, polish: "kot")
        let store = makeStore()
        store.accountDidChange(account)
        store.confirmLinkToCurrentAccount()
        await waitForSynced(store)
        let linked = state.load()
        let calls = remote.callCount

        store.suspendForAccountDeletion()
        store.finishAccountDeletion(deleted: false)
        XCTAssertEqual(state.load(), linked, "the sync state is unchanged")
        await waitUntil("a cycle runs again") { self.remote.callCount > calls }
        await waitForSynced(store)
        XCTAssertTrue(store.canSyncNow)
        XCTAssertEqual(state.load().linkedAccountID, owner)
    }

    func testFinishedDeletionWithoutEngineStaysUnavailable() {
        let store = makeStore(engine: false)
        store.suspendForAccountDeletion()
        store.finishAccountDeletion(deleted: true)
        XCTAssertEqual(store.status, .unavailable)
    }

    // MARK: Failures, refresh, logs

    func testRepeatedIdenticalFailuresAreLoggedOnceAndRecoveryWorks() async throws {
        remote.failAll = URLError(.notConnectedToInternet)
        let store = makeStore()
        store.accountDidChange(account)
        await waitUntil("failed") { store.status == .failed }
        store.syncNow()
        await waitUntil("second failure") { self.count("fetchWorkspaces") == 2 }
        await waitUntil("failed again") { store.status == .failed }
        store.syncNow()
        await waitUntil("third attempt") { self.count("fetchWorkspaces") == 3 }
        await waitUntil("failed 3") { store.status == .failed }
        XCTAssertEqual(spy.events.filter { $0 == .syncFailed }.count, 1)
        XCTAssertEqual(spy.entries.first { $0.event == .syncFailed }?.properties[.errorDomain], .name(NSURLErrorDomain))

        remote.failAll = nil
        store.syncNow()
        await waitForSynced(store)
        XCTAssertTrue(store.canSyncNow)
    }

    func testFoldersAreReloadedOnlyWhenFoldersChange() async throws {
        let folder = UUID()
        remote.seed(folders: [Kit.remoteFolder(id: folder, name: "Облако", updatedAt: t0.addingTimeInterval(-60))])
        let store = makeStore()
        XCTAssertTrue(folders.options.isEmpty)
        store.accountDidChange(account)
        await waitForSynced(store)
        XCTAssertEqual(folders.options.map(\.name), ["Облако"], "options refreshed after a pull (Gap A)")
    }

    func testQuietUnlocksAreRequestedOnlyWhenVocabularyChanged() async throws {
        let achievements = AchievementStore(defaults: UserDefaults(suiteName: suite)!, catalog: [
            AchievementDefinition(id: "w1", category: .vocabulary, title: "w1", detail: "w1", symbol: "star",
                                  points: 1, criterion: .threshold(.wordCount, 1))])
        achievements.sync(vocabulary: AchievementMetrics([.wordCount: 0]), now: t0)
        let store = makeStore(achievements: achievements)
        store.accountDidChange(account)
        await waitForSynced(store)
        // Nothing was pulled: the next unlock is announced normally.
        achievements.sync(vocabulary: AchievementMetrics([.wordCount: 1]), now: t0.addingTimeInterval(1))
        XCTAssertEqual(achievements.pendingAnnouncements.map(\.id), ["w1"])
    }

    func testPulledVocabularySilencesTheNextUnlock() async throws {
        let achievements = AchievementStore(defaults: UserDefaults(suiteName: suite)!, catalog: [
            AchievementDefinition(id: "w1", category: .vocabulary, title: "w1", detail: "w1", symbol: "star",
                                  points: 1, criterion: .threshold(.wordCount, 1))])
        achievements.sync(vocabulary: AchievementMetrics([.wordCount: 0]), now: Date())
        remote.seed(words: [Kit.remoteWord(updatedAt: t0.addingTimeInterval(-60))])
        let store = makeStore(achievements: achievements)
        appNow = Date()
        store.accountDidChange(account)
        await waitForSynced(store)
        achievements.sync(vocabulary: AchievementMetrics([.wordCount: 1]), now: Date())
        XCTAssertNotNil(achievements.unlocked["w1"])
        XCTAssertTrue(achievements.pendingAnnouncements.isEmpty, "no banner for a pulled word")
    }

    func testOnCycleSucceededFiresAfterEachSuccess() async throws {
        let store = makeStore()
        var fired = 0
        store.onCycleSucceeded = { fired += 1 }
        store.accountDidChange(account)
        await waitForSynced(store)
        XCTAssertEqual(fired, 1)
    }

    func testStatusTextCoversEveryStatus() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(SyncStore.text(for: .idle), "Not synced yet")
        XCTAssertEqual(SyncStore.text(for: .syncing), "Syncing…")
        XCTAssertEqual(SyncStore.text(for: .failed), "Couldn’t sync. We’ll try again later.")
        XCTAssertEqual(SyncStore.text(for: .accountMismatch),
                       "Choose what to do with the words on this iPhone. Sync is paused.")
        XCTAssertTrue(SyncStore.text(for: .synced(date)).hasPrefix("Synced: "))
        XCTAssertFalse(SyncStore.text(for: .unavailable).isEmpty)
        XCTAssertFalse(SyncStore.text(for: .signedOut).isEmpty)
    }

    func testSyncedDateIsShortAndRelative() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_794_955_800 + 3_600)  // 2026-11-17 23:50 UTC
        let locale = Locale(identifier: "en_GB")
        func time(_ date: Date, in locale: Locale) -> String {
            date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale,
                                            calendar: calendar, timeZone: calendar.timeZone))
        }
        func day(_ date: Date, in locale: Locale) -> String {
            date.formatted(Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar,
                                            timeZone: calendar.timeZone).day().month(.abbreviated))
        }
        func text(_ date: Date, in locale: Locale) -> String {
            SyncStore.text(for: .synced(date), now: now, calendar: calendar, locale: locale)
        }
        let recent = now.addingTimeInterval(-600)
        XCTAssertEqual(text(recent, in: locale), "Synced: today, \(time(recent, in: locale))")
        let yesterday = now.addingTimeInterval(-86_400)
        XCTAssertEqual(text(yesterday, in: locale), "Synced: yesterday, \(time(yesterday, in: locale))")
        let olderDate = now.addingTimeInterval(-5 * 86_400)
        let older = text(olderDate, in: locale)
        XCTAssertEqual(older, "Synced: \(day(olderDate, in: locale)), \(time(olderDate, in: locale))")
        XCTAssertFalse(older.contains("2026"), "no year")
    }

    /// The locale argument decides the date and time formatting (the day part comes from it).
    func testSyncedDateHonorsTheLocale() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_794_955_800 + 3_600)
        let older = now.addingTimeInterval(-5 * 86_400)
        let ru = Locale(identifier: "ru_RU")
        let expectedDay = older.formatted(Date.FormatStyle(date: .omitted, time: .omitted, locale: ru, calendar: calendar,
                                                           timeZone: calendar.timeZone).day().month(.abbreviated))
        let text = SyncStore.whenText(older, now: now, calendar: calendar, locale: ru)
        XCTAssertTrue(text.hasPrefix(expectedDay + ", "), text)
    }

    // MARK: Cancellation and quiet unlocks

    /// Sign-out/background expiry cancels syncBeforeLeaving while it waits for the running
    /// cycle: it returns promptly and never starts a fresh `.leaving` cycle (AC-9).
    func testCancelledSyncBeforeLeavingReturnsPromptlyAndStartsNoNewCycle() async throws {
        try state.save(SyncState(linkedAccountID: owner, capabilityVersion: SyncEngine.capabilityVersion))
        remote.callDelay = .seconds(30)
        let store = makeStore()
        store.accountDidChange(account)
        await waitUntil("cycle started") { self.remote.callLog.count == 1 }

        let leaving = Task { await store.syncBeforeLeaving() }
        try await Task.sleep(for: .milliseconds(50))
        let started = ContinuousClock.now
        leaving.cancel()
        await leaving.value

        XCTAssertLessThan(ContinuousClock.now - started, .seconds(5), "returned promptly")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(count("fetchWorkspaces"), 1, "no new cycle was started")
        XCTAssertNotEqual(store.status, .syncing)
    }

    /// The tracker re-syncs right after pulled words are saved, before the cycle ends: that
    /// unlock must be silent, and the silence must not outlive the cycle.
    func testPulledWordsAreSilentEvenWhenTheTrackerResyncsMidCycleAndSilenceEndsWithTheCycle() async throws {
        let achievements = AchievementStore(defaults: UserDefaults(suiteName: suite)!, catalog: [
            AchievementDefinition(id: "w1", category: .vocabulary, title: "w1", detail: "w1", symbol: "star",
                                  points: 1, criterion: .threshold(.wordCount, 1)),
            AchievementDefinition(id: "w2", category: .vocabulary, title: "w2", detail: "w2", symbol: "star",
                                  points: 1, criterion: .threshold(.wordCount, 2))])
        achievements.sync(vocabulary: AchievementMetrics([.wordCount: 0]), now: Date())
        remote.seed(words: [Kit.remoteWord(updatedAt: t0.addingTimeInterval(-60))])
        try Kit.insertWord(container, polish: "local")
        remote.onCall = { name in
            // After the pull was applied, while the push is still in flight.
            if name == "upsertWords" {
                achievements.sync(vocabulary: AchievementMetrics([.wordCount: 1]), now: Date())
            }
        }
        let store = makeStore(achievements: achievements)
        store.accountDidChange(account)
        store.confirmLinkToCurrentAccount()
        await waitForSynced(store)

        XCTAssertNotNil(achievements.unlocked["w1"])
        XCTAssertTrue(achievements.pendingAnnouncements.isEmpty, "no banner for the pulled word")
        achievements.sync(vocabulary: AchievementMetrics([.wordCount: 2]), now: Date())
        XCTAssertEqual(achievements.pendingAnnouncements.map(\.id), ["w2"],
                       "a genuine unlock after the cycle is announced (no lingering window)")
    }

    /// AC-13: no word, folder name, email or id reaches a log.
    func testLogsNeverContainUserTextEmailOrIDs() async throws {
        let folderID = try Kit.insertFolder(container, name: "СекретнаяПапка")
        let wordID = try Kit.insertWord(container, russian: "секретноеслово", polish: "tajnesłowo", folders: [folderID])
        remote.seed(words: [Kit.remoteWord(term: "zdalnesłowo", translation: "удалённоеслово",
                                           category: "future_cat", updatedAt: t0.addingTimeInterval(-60))])
        let store = makeStore()
        store.accountDidChange(account)
        store.confirmLinkToCurrentAccount()
        await waitForSynced(store)
        remote.failAll = URLError(.timedOut)
        store.syncNow()
        await waitUntil("failed") { store.status == .failed }
        remote.failAll = nil
        try state.save(SyncState(linkedAccountID: UUID(), capabilityVersion: 1))
        store.accountDidChange(account)

        XCTAssertFalse(spy.entries.isEmpty)
        let forbidden = ["секретноеслово", "tajnesłowo", "СекретнаяПапка", "zdalnesłowo", "удалённоеслово",
                         "secret.person@example.com", "example.com", wordID.uuidString, folderID.uuidString,
                         owner.uuidString]
        let encoded = spy.entries.map { entry in
            "\(entry.event.rawValue) " + entry.properties.map { "\($0.key.rawValue)=\($0.value)" }.sorted().joined(separator: ",")
        }.joined(separator: "\n")
        for text in forbidden {
            XCTAssertFalse(encoded.localizedCaseInsensitiveContains(text), "log contains \(text)")
        }
        let uuidPattern = "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"
        XCTAssertNil(encoded.range(of: uuidPattern, options: .regularExpression), "log contains a uuid")
        XCTAssertTrue(spy.events.contains(.syncRowsSkipped))
        XCTAssertTrue(spy.events.contains(.syncLinkChoice))
    }
}
