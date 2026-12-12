import XCTest
@testable import Remember

/// Scriptable backend for failure and cancellation paths.
@MainActor
private final class ScriptedAuthBackend: AuthBackend {
    struct Cancelled: Error {}
    struct Failed: LocalizedError { var errorDescription: String? { "server said: user@example.com" } }

    var signInError: Error?
    var signOutError: Error?
    var deleteAccountError: Error?
    private(set) var signInCalls: [AuthProvider] = []
    private(set) var signOutCalls = 0
    private(set) var deleteAccountCalls = 0
    var onDeleteAccount: (() -> Void)?
    /// Lets the store consume the events published by `onDeleteAccount` before the call returns.
    var yieldsDuringDelete = false
    var signInGate: CheckedContinuation<Void, Never>?
    var onSignOut: (() -> Void)?
    var holdSignIn = false
    private var continuation: AsyncStream<AuthUpdate>.Continuation?
    private let initial: AuthAccount?
    private let emitsInitial: Bool

    init(initial: AuthAccount? = nil, emitsInitial: Bool = true) {
        self.initial = initial
        self.emitsInitial = emitsInitial
    }

    func accountUpdates() -> AsyncStream<AuthUpdate> {
        AsyncStream { continuation in
            self.continuation = continuation
            if emitsInitial { continuation.yield(.account(initial)) }
        }
    }

    func signIn(with provider: AuthProvider) async throws {
        signInCalls.append(provider)
        if holdSignIn { await withCheckedContinuation { signInGate = $0 } }
        if let signInError { throw signInError }
        continuation?.yield(.account(AuthAccount(userID: UUID(), email: "a@b.c", provider: provider)))
    }

    func signOut() async throws {
        signOutCalls += 1
        onSignOut?()
        if let signOutError { throw signOutError }
        continuation?.yield(.account(nil))
    }

    func deleteAccount() async throws {
        deleteAccountCalls += 1
        onDeleteAccount?()
        if yieldsDuringDelete { await Task.yield(); await Task.yield() }
        if let deleteAccountError { throw deleteAccountError }
    }

    func isCancellation(_ error: Error) -> Bool { error is Cancelled }

    func emit(_ account: AuthAccount?) { continuation?.yield(.account(account)) }
    func emit(_ update: AuthUpdate) { continuation?.yield(update) }
}

/// A logger whose uploads hang until released.
@MainActor
private final class GatedFlushLogger: AppLogging {
    private(set) var flushesStarted = 0
    private(set) var flushesFinished = 0
    private(set) var flushesCancelled = 0
    private var gates: [UUID: CheckedContinuation<Void, Never>] = [:]

    func log(_ event: LogEvent, level: LogLevel, properties: [LogKey: LogValue]) {}

    /// Hangs until released, or until cancelled (like AppLogQueue.flush).
    func flush() async {
        flushesStarted += 1
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { gates[id] = $0 }
        } onCancel: {
            Task { @MainActor in self.resume(id) }
        }
        if Task.isCancelled { flushesCancelled += 1 } else { flushesFinished += 1 }
    }

    private func resume(_ id: UUID) {
        gates.removeValue(forKey: id)?.resume()
    }

    func release() {
        gates.values.forEach { $0.resume() }
        gates.removeAll()
    }
}

@MainActor
final class AuthStoreTests: XCTestCase {
    private let account = AuthAccount(userID: UUID(), email: "me@example.com", provider: .apple)

    /// Polls until `condition` holds (fails after `timeout`). A fixed number of `Task.yield()`s
    /// was not enough for the session stream on a loaded CI runner (flaked on CI).
    private func waitUntil(_ what: String, timeout: Duration = .seconds(5),
                           file: StaticString = #filePath, line: UInt = #line,
                           _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else {
                return XCTFail("timed out waiting for \(what)", file: file, line: line)
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Only a fresh sign-in closes the account sheet; a restored session or refresh does not.
    func testCompletesSignInOnlyFromSignedOut() {
        let signedIn = AuthStore.State.signedIn(account)
        XCTAssertTrue(signedIn.completesSignIn(from: .signedOut))
        XCTAssertFalse(signedIn.completesSignIn(from: .unknown), "session restored at launch")
        XCTAssertFalse(signedIn.completesSignIn(from: signedIn), "token refresh")
        XCTAssertFalse(AuthStore.State.signedOut.completesSignIn(from: signedIn))
        XCTAssertFalse(AuthStore.State.signedOut.completesSignIn(from: .unknown))
    }

    func testStartsUnknownThenFollowsSession() async {
        let store = AuthStore(backend: StaticAuthBackend())
        XCTAssertEqual(store.state, .unknown)
        store.start()
        await waitUntil("session") { store.state != .unknown }
        XCTAssertEqual(store.state, .signedOut)

        let signedIn = AuthStore(backend: StaticAuthBackend(account: account))
        signedIn.start()
        await waitUntil("session") { signedIn.state != .unknown }
        XCTAssertEqual(signedIn.state, .signedIn(account))
        XCTAssertTrue(signedIn.isSignedIn)
    }

    /// F4: an expired session being refreshed keeps `.unknown`; the account then arrives without an
    /// intermediate `.signedOut`.
    func testRestoringKeepsUnknownThenSignsIn() async throws {
        let backend = ScriptedAuthBackend(emitsInitial: false)
        let store = AuthStore(backend: backend, restoreTimeout: .seconds(30))
        var changes: [AuthAccount?] = []
        store.onAccountChange = { changes.append($0) }
        store.start()
        await Task.yield()
        backend.emit(.restoring)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(store.state, .unknown)
        XCTAssertTrue(changes.isEmpty, "no account change while restoring")
        let account = AuthAccount(userID: UUID(), email: "a@b.c", provider: .google)
        backend.emit(account)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(store.state, .signedIn(account))
        XCTAssertEqual(changes, [account], "never an intermediate signed-out")
    }

    func testRestoringTimesOutToSignedOut() async throws {
        let backend = ScriptedAuthBackend(emitsInitial: false)
        let store = AuthStore(backend: backend, restoreTimeout: .milliseconds(100))
        store.start()
        await Task.yield()
        backend.emit(.restoring)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(store.state, .signedOut)
    }

    func testStartIsIdempotent() async {
        let backend = ScriptedAuthBackend()
        let store = AuthStore(backend: backend)
        store.start()
        store.start()
        await waitUntil("session") { store.state != .unknown }
        await store.signIn(with: .google)
        await waitUntil("signed in") { store.isSignedIn }
        XCTAssertEqual(store.account?.provider, .google)
    }

    func testSignInSuccessUpdatesStateLogsAndFlushes() async {
        let spy = AppLogSpy()
        let store = AuthStore(backend: StaticAuthBackend(), logger: spy)
        store.start()
        await waitUntil("session") { store.state != .unknown }
        await store.signIn(with: .google)
        await waitUntil("signed in") { store.isSignedIn }
        XCTAssertEqual(store.account?.provider, .google)
        XCTAssertNil(store.errorMessage)
        XCTAssertNil(store.pendingProvider)
        XCTAssertEqual(spy.events, [.authSignedIn])
        XCTAssertEqual(spy.entries[0].properties[.provider], .name("google"))
        XCTAssertEqual(spy.flushCount, 1, "pending logs go out right after sign-in")
    }

    func testCancelledSignInIsQuiet() async {
        let backend = ScriptedAuthBackend()
        backend.signInError = ScriptedAuthBackend.Cancelled()
        let spy = AppLogSpy()
        let store = AuthStore(backend: backend, logger: spy)
        store.start()
        await waitUntil("session") { store.state != .unknown }
        await store.signIn(with: .apple)
        XCTAssertEqual(store.state, .signedOut)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(spy.events, [.authSignInCancelled])
    }

    func testFailedSignInShowsCalmMessageAndLogsCodeOnly() async {
        let backend = ScriptedAuthBackend()
        backend.signInError = ScriptedAuthBackend.Failed()
        let spy = AppLogSpy()
        let store = AuthStore(backend: backend, logger: spy)
        store.start()
        await waitUntil("session") { store.state != .unknown }
        await store.signIn(with: .google)
        XCTAssertEqual(store.state, .signedOut)
        XCTAssertEqual(store.errorMessage, "Couldn’t sign in. Try again.")
        XCTAssertEqual(spy.events, [.authFailed])
        XCTAssertEqual(spy.entries[0].level, .error)
        XCTAssertFalse(spy.loggedNames.contains { $0.contains("@") || $0.contains("server") })
    }

    func testRetryClearsPreviousError() async {
        let backend = ScriptedAuthBackend()
        backend.signInError = ScriptedAuthBackend.Failed()
        let store = AuthStore(backend: backend)
        store.start()
        await waitUntil("session") { store.state != .unknown }
        await store.signIn(with: .google)
        backend.signInError = nil
        await store.signIn(with: .google)
        await waitUntil("signed in") { store.isSignedIn }
        XCTAssertNil(store.errorMessage)
        XCTAssertTrue(store.isSignedIn)
    }

    func testSecondSignInWhileBusyIsIgnored() async {
        let backend = ScriptedAuthBackend()
        backend.holdSignIn = true
        let store = AuthStore(backend: backend)
        store.start()
        await waitUntil("session") { store.state != .unknown }
        let first = Task { await store.signIn(with: .apple) }
        await waitUntil("sign-in pending") { store.pendingProvider != nil }
        XCTAssertEqual(store.pendingProvider, .apple)
        XCTAssertTrue(store.isBusy)
        await store.signIn(with: .google)
        await store.signOut()
        XCTAssertEqual(backend.signInCalls, [.apple])
        XCTAssertEqual(backend.signOutCalls, 0)
        backend.signInGate?.resume()
        await first.value
        XCTAssertNil(store.pendingProvider)
    }

    func testSignOutFlushesFirstThenSignsOut() async {
        let spy = AppLogSpy()
        let store = AuthStore(backend: StaticAuthBackend(account: account), logger: spy)
        store.start()
        await waitUntil("launch flush") { spy.flushCount >= 1 }
        XCTAssertEqual(spy.flushCount, 1, "an existing session at launch uploads pending logs")
        await store.signOut()
        await waitUntil("signed out") { store.state == .signedOut }
        XCTAssertEqual(store.state, .signedOut)
        XCTAssertEqual(spy.flushCount, 2, "sign-out uploads while the session still exists")
        XCTAssertEqual(spy.events, [.authSignedOut])
    }

    /// Review finding: the SDK clears the local session before the server call, so a failed
    /// server logout is not shown to the user (they are signed out) and only logged.
    func testServerSignOutFailureIsLoggedNotShown() async {
        let backend = ScriptedAuthBackend(initial: account)
        backend.signOutError = ScriptedAuthBackend.Failed()
        let spy = AppLogSpy()
        let store = AuthStore(backend: backend, logger: spy)
        store.start()
        await waitUntil("session") { store.state != .unknown }
        await store.signOut()
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.isSigningOut)
        XCTAssertEqual(spy.events, [.authSignedOut, .authFailed])
        XCTAssertEqual(spy.entries[1].properties[.operation], .name("sign_out"))
    }

    /// Review finding: an old error must not resurface after closing the sheet or a state change.
    func testErrorIsClearedOnDismissAndOnStateChange() async {
        let backend = ScriptedAuthBackend()
        backend.signInError = ScriptedAuthBackend.Failed()
        let store = AuthStore(backend: backend)
        store.start()
        await waitUntil("session") { store.state != .unknown }
        await store.signIn(with: .google)
        XCTAssertNotNil(store.errorMessage)
        store.dismissError()
        XCTAssertNil(store.errorMessage)

        await store.signIn(with: .google)
        XCTAssertNotNil(store.errorMessage)
        backend.signInError = nil
        backend.emit(account)
        await waitUntil("signed in") { store.isSignedIn }
        XCTAssertTrue(store.isSignedIn)
        XCTAssertNil(store.errorMessage, "a session arriving later clears the stale failure")
    }

    /// Review finding: sign-out and session updates must not wait for a log upload.
    func testSignOutWaitsForAHangingUploadOnlyUntilTimeout() async {
        let logger = GatedFlushLogger()
        let store = AuthStore(backend: StaticAuthBackend(account: account), logger: logger,
                              signOutFlushTimeout: .milliseconds(50))
        store.start()
        await waitUntil("session") { store.state != .unknown }
        XCTAssertTrue(store.isSignedIn, "the session update was not blocked by the hanging flush")
        await store.signOut()
        await waitUntil("signed out") { store.state == .signedOut }
        XCTAssertEqual(store.state, .signedOut)
        XCTAssertGreaterThanOrEqual(logger.flushesStarted, 2)
        XCTAssertEqual(logger.flushesFinished, 0, "uploads were still in flight")
        XCTAssertEqual(logger.flushesCancelled, 1, "sign-out cancelled its own flush after the timeout")
        logger.release()
    }

    /// Review finding: with the real queue, sign-in's uncancelled flush was still uploading, and
    /// sign-out's flush waited for it past the timeout (cancellation did not reach the wait).
    func testSignOutIsNotHeldByAnotherRunningFlush() async throws {
        let uploader = HangingUploader()
        let queue = AppLogQueue(fileURL: nil, persistDelay: .seconds(60))
        queue.uploader = uploader
        let backend = ScriptedAuthBackend(initial: account)
        let store = AuthStore(backend: backend, logger: queue, signOutFlushTimeout: .milliseconds(50))
        queue.currentAccountID = { [weak store] in store?.account?.userID }
        queue.log(.appLaunched)
        store.start()
        for _ in 0..<100 where uploader.uploads == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(uploader.uploads, 1, "sign-in started a flush that is now stuck")

        let started = ContinuousClock.now
        await store.signOut()
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2), "bounded by the 50 ms timeout")
        XCTAssertEqual(backend.signOutCalls, 1)
        XCTAssertEqual(uploader.uploads, 1, "sign-out did not start a second upload meanwhile")
        uploader.release()
    }

    /// Review finding: a quick upload finishes before the SDK removes the session, so the
    /// sign-out row goes out under the account instead of being stranded.
    func testSignOutUploadsBeforeRemovingSession() async {
        let backend = ScriptedAuthBackend(initial: account)
        let spy = AppLogSpy()
        let store = AuthStore(backend: backend, logger: spy)
        store.start()
        await waitUntil("launch flush") { spy.flushCount >= 1 }
        let flushesBefore = spy.flushCount
        var flushesAtSignOut = -1
        backend.onSignOut = { flushesAtSignOut = spy.flushCount }
        await store.signOut()
        XCTAssertEqual(flushesAtSignOut, flushesBefore + 1)
    }

    /// Review finding: the sign-out event is logged while the account is still current.
    func testSignOutEventIsLoggedBeforeBackendSignOut() async {
        let backend = ScriptedAuthBackend(initial: account)
        let spy = AppLogSpy()
        let store = AuthStore(backend: backend, logger: spy)
        store.start()
        await waitUntil("session") { store.state != .unknown }
        var eventsAtSignOut: [LogEvent] = []
        backend.onSignOut = { eventsAtSignOut = spy.events }
        await store.signOut()
        XCTAssertEqual(eventsAtSignOut, [.authSignedOut])
    }

    // MARK: UI-test configuration

    func testUITestAuthStateParsing() throws {
        XCTAssertEqual(try UITestLaunchConfiguration.parse(["UITEST_AUTH": "signedIn"])?.auth, .signedIn)
        XCTAssertEqual(try UITestLaunchConfiguration.parse(["UITEST_AUTH": "signedIn"])?.fixture, .empty)
        XCTAssertEqual(try UITestLaunchConfiguration.parse(["UITEST_AUTH": "deleteFailing"])?.auth, .deleteFailing)
        XCTAssertEqual(try UITestLaunchConfiguration.parse(["UITEST_AUTH": "deleteReauthCancelled"])?.auth,
                       .deleteReauthCancelled)
        XCTAssertEqual(try UITestLaunchConfiguration.parse(["UITEST_FIXTURE": "empty"])?.auth, .signedOut)
        XCTAssertThrowsError(try UITestLaunchConfiguration.parse(["UITEST_AUTH": "admin"])) { error in
            XCTAssertEqual(error as? UITestLaunchConfiguration.ParseError, .unknownAuthState("admin"))
        }
    }

    // MARK: Account deletion

    func testDeleteAccountSignsOutAndShowsNotice() async {
        let backend = ScriptedAuthBackend(initial: account)
        let spy = AppLogSpy()
        let store = AuthStore(backend: backend, logger: spy, signOutFlushTimeout: .seconds(5))
        var order: [String] = []
        var changes: [AuthAccount?] = []
        store.onAccountChange = { changes.append($0) }
        store.beforeSignOut = { order.append("beforeSignOut") }
        store.beforeAccountDeletion = { order.append("before") }
        backend.onDeleteAccount = { order.append("backend.delete") }
        store.afterAccountDeletion = { deleted in order.append("after(\(deleted))") }
        store.start()
        await waitUntil("session") { store.isSignedIn }
        let flushesAtStart = spy.flushCount
        await waitUntil("restored change") { changes.count == 1 }

        await store.deleteAccount()
        await waitUntil("stream nil") { changes.count >= 2 }
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(order, ["before", "backend.delete", "after(true)"])
        XCTAssertEqual(backend.signOutCalls, 1)
        XCTAssertEqual(store.state, .signedOut)
        XCTAssertTrue(store.showsAccountDeletedNotice)
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.isDeletingAccount)
        XCTAssertEqual(changes.count, 2, "onAccountChange(nil) fires exactly once for the deletion")
        XCTAssertNil(changes[1])
        XCTAssertEqual(spy.flushCount, flushesAtStart, "no log flush for the deleted account")
        XCTAssertEqual(spy.discardedAccounts, [account.userID])
        XCTAssertEqual(spy.events, [.authAccountDeleted])
    }

    func testDeleteAccountFailureKeepsAccountAndLogsCodeOnly() async {
        let backend = ScriptedAuthBackend(initial: account)
        backend.deleteAccountError = AccountDeletionFailure(errorCode: 500)
        let spy = AppLogSpy()
        let store = AuthStore(backend: backend, logger: spy)
        var afterResults: [Bool] = []
        store.afterAccountDeletion = { afterResults.append($0) }
        store.start()
        await waitUntil("session") { store.isSignedIn }
        await store.deleteAccount()

        XCTAssertEqual(store.state, .signedIn(account))
        XCTAssertEqual(store.errorMessage,
                       "Couldn’t delete the account. Check the connection and try again. If it keeps failing, sign out and sign in again.")
        XCTAssertFalse(store.showsAccountDeletedNotice)
        XCTAssertFalse(store.isDeletingAccount)
        XCTAssertEqual(afterResults, [false])
        XCTAssertEqual(backend.signOutCalls, 0)
        XCTAssertEqual(spy.events, [.authFailed])
        XCTAssertEqual(spy.entries[0].properties[.operation], .name("delete_account"))
        XCTAssertEqual(spy.entries[0].properties[.errorDomain], .name("AccountDeletion"))
        XCTAssertEqual(spy.entries[0].properties[.errorCode], .int(500))
        XCTAssertTrue(spy.discardedAccounts.isEmpty)

        backend.deleteAccountError = nil
        await store.deleteAccount()
        XCTAssertEqual(store.state, .signedOut, "the retry succeeds")
        XCTAssertNil(store.errorMessage)
    }

    func testDeleteAccountReauthCancelledKeepsAccountSilently() async {
        let backend = ScriptedAuthBackend(initial: account)
        backend.deleteAccountError = ScriptedAuthBackend.Cancelled()
        let spy = AppLogSpy()
        let store = AuthStore(backend: backend, logger: spy)
        var afterResults: [Bool] = []
        store.afterAccountDeletion = { afterResults.append($0) }
        store.start()
        await waitUntil("session") { store.isSignedIn }
        await store.deleteAccount()

        XCTAssertEqual(store.state, .signedIn(account))
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.isDeletingAccount)
        XCTAssertEqual(afterResults, [false])
        XCTAssertEqual(spy.events, [.authSignInCancelled])
        XCTAssertEqual(spy.entries[0].properties[.operation], .name("delete_account"))
    }

    func testDeleteAccountAppleMismatchSignsOutAndKeepsMessage() async {
        let backend = ScriptedAuthBackend(initial: account)
        backend.deleteAccountError = AppleAccountMismatch()
        backend.yieldsDuringDelete = true
        // The re-auth publishes the other account (B), then the local sign-out, before throwing.
        backend.onDeleteAccount = {
            backend.emit(AuthAccount(userID: UUID(), email: "b@b.c", provider: .apple))
        }
        let spy = AppLogSpy()
        let store = AuthStore(backend: backend, logger: spy)
        var afterResults: [Bool] = []
        var order: [String] = []
        store.onAccountChange = { order.append($0 == nil ? "change(nil)" : "change(account)") }
        store.afterAccountDeletion = { order.append("after(\($0))"); afterResults.append($0) }
        store.start()
        await waitUntil("session") { store.isSignedIn }
        order.removeAll()
        await store.deleteAccount()
        backend.emit(nil as AuthAccount?)
        await Task.yield()

        XCTAssertEqual(store.state, .signedOut)
        XCTAssertEqual(store.errorMessage, "Sign in with the same Apple ID this account uses, then try again.")
        XCTAssertEqual(afterResults, [false])
        XCTAssertEqual(order, ["change(nil)", "after(false)"], "the foreign account never reaches onAccountChange")
        XCTAssertEqual(spy.events, [.authFailed])
        XCTAssertEqual(spy.entries[0].properties[.errorDomain], .name("AppleAccountMismatch"))
        XCTAssertEqual(spy.entries[0].properties[.errorCode], .int(1))
    }

    func testDeleteAccountSucceedsEvenIfServerSignOutFails() async {
        let backend = ScriptedAuthBackend(initial: account)
        backend.signOutError = ScriptedAuthBackend.Failed()
        let store = AuthStore(backend: backend, logger: AppLogSpy())
        store.start()
        await waitUntil("session") { store.isSignedIn }
        await store.deleteAccount()
        XCTAssertEqual(store.state, .signedOut)
        XCTAssertTrue(store.showsAccountDeletedNotice)
        XCTAssertNil(store.errorMessage)
    }

    func testDeleteAccountIgnoredWhenSignedOutOrBusy() async {
        let signedOutBackend = ScriptedAuthBackend()
        let signedOut = AuthStore(backend: signedOutBackend)
        signedOut.start()
        await waitUntil("session") { signedOut.state != .unknown }
        await signedOut.deleteAccount()
        XCTAssertEqual(signedOutBackend.deleteAccountCalls, 0)

        let backend = ScriptedAuthBackend(initial: account)
        backend.holdSignIn = true
        let busy = AuthStore(backend: backend)
        busy.start()
        await waitUntil("session") { busy.isSignedIn }
        let pending = Task { await busy.signIn(with: .apple) }
        await waitUntil("sign-in pending") { busy.pendingProvider != nil }
        await busy.deleteAccount()
        XCTAssertEqual(backend.deleteAccountCalls, 0)
        backend.signInGate?.resume()
        await pending.value
    }

    func testDeleteAccountMarksBusyWhileTheRequestRuns() async {
        let backend = ScriptedAuthBackend(initial: account)
        let store = AuthStore(backend: backend)
        var busyDuringRequest: Bool?
        backend.onDeleteAccount = { busyDuringRequest = store.isBusy && store.isDeletingAccount }
        store.start()
        await waitUntil("session") { store.isSignedIn }
        await store.deleteAccount()
        XCTAssertEqual(busyDuringRequest, true)
        XCTAssertFalse(store.isBusy)
    }

    func testDeletedNoticeClearedOnDismissAndByNewAttempts() async {
        func deletedStore() async -> (AuthStore, ScriptedAuthBackend) {
            let backend = ScriptedAuthBackend(initial: account)
            let store = AuthStore(backend: backend)
            store.start()
            await waitUntil("session") { store.isSignedIn }
            await store.deleteAccount()
            XCTAssertTrue(store.showsAccountDeletedNotice)
            return (store, backend)
        }

        var (store, _) = await deletedStore()
        store.dismissError()
        XCTAssertFalse(store.showsAccountDeletedNotice)

        // A cancelled sign-in after the deletion must not keep the notice.
        var backend: ScriptedAuthBackend
        (store, backend) = await deletedStore()
        backend.signInError = ScriptedAuthBackend.Cancelled()
        await store.signIn(with: .google)
        XCTAssertFalse(store.showsAccountDeletedNotice)

        // A session arriving later (signed-out state change) clears it too.
        (store, backend) = await deletedStore()
        backend.emit(account)
        await waitUntil("signed in") { store.isSignedIn }
        XCTAssertFalse(store.showsAccountDeletedNotice)
    }

    func testSignOutClearsTheDeletedNotice() async {
        // signOut() is only reachable signed in, where the notice is already cleared by the state change.
        let backend = ScriptedAuthBackend(initial: account)
        let store = AuthStore(backend: backend)
        store.start()
        await waitUntil("session") { store.isSignedIn }
        await store.deleteAccount()
        backend.emit(account)
        await waitUntil("signed in") { store.isSignedIn }
        await store.signOut()
        XCTAssertFalse(store.showsAccountDeletedNotice)
    }

    func testStaticBackendDeleteFailureIsReported() async {
        let store = AuthStore(backend: UITestAuthState.deleteFailing.makeBackend())
        store.start()
        await waitUntil("session") { store.isSignedIn }
        await store.deleteAccount()
        XCTAssertTrue(store.isSignedIn)
        XCTAssertNotNil(store.errorMessage)
    }

    func testUITestBackendsMatchStates() async {
        let failing = AuthStore(backend: UITestAuthState.failing.makeBackend())
        failing.start()
        await waitUntil("session") { failing.state != .unknown }
        await failing.signIn(with: .apple)
        XCTAssertNotNil(failing.errorMessage)

        let signedIn = AuthStore(backend: UITestAuthState.signedIn.makeBackend())
        signedIn.start()
        await waitUntil("session") { signedIn.state != .unknown }
        XCTAssertEqual(signedIn.account, StaticAuthBackend.testAccount)
    }

    func testOnAccountChangeFiresForSignInAndSignOutButNotForTokenRefresh() async {
        let backend = ScriptedAuthBackend()
        let store = AuthStore(backend: backend)
        var changes: [AuthAccount?] = []
        store.onAccountChange = { changes.append($0) }
        store.start()
        await waitUntil("session") { store.state != .unknown }
        XCTAssertEqual(changes.count, 1, "the restored (signed-out) session is reported once")
        XCTAssertNil(changes[0])

        backend.emit(account)
        await waitUntil("signed in") { changes.count == 2 }
        backend.emit(account)  // token refresh of the same account
        backend.emit(nil)
        await waitUntil("signed out") { changes.count == 3 }
        XCTAssertEqual(changes.compactMap { $0 }.count, 1)
        XCTAssertNil(changes[2])
    }

    func testBeforeSignOutRunsWhileTheSessionExists() async {
        let backend = ScriptedAuthBackend(initial: account)
        let store = AuthStore(backend: backend, signOutFlushTimeout: .seconds(5))
        var signOutCallsWhenRun: Int?
        store.beforeSignOut = { signOutCallsWhenRun = backend.signOutCalls }
        store.start()
        await waitUntil("session") { store.isSignedIn }
        await store.signOut()
        XCTAssertEqual(signOutCallsWhenRun, 0, "the final sync ran before the backend signed out")
        XCTAssertEqual(backend.signOutCalls, 1)
    }

    func testBeforeSignOutIsCutAtTheTimeoutTogetherWithTheFlush() async {
        let backend = ScriptedAuthBackend(initial: account)
        let store = AuthStore(backend: backend, signOutFlushTimeout: .milliseconds(50))
        var cancelled = false
        store.beforeSignOut = {
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            cancelled = true
        }
        store.start()
        await waitUntil("session") { store.isSignedIn }
        let started = ContinuousClock.now
        await store.signOut()
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2))
        XCTAssertTrue(cancelled, "the hanging final sync was cancelled at the timeout")
        XCTAssertEqual(backend.signOutCalls, 1)
    }
}
