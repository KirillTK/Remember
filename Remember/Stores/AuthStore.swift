import Foundation
import Observation

/// Account state for views. Signing in is optional: the dictionary works fully offline and
/// stays local; an account is used for diagnostics upload now and for sync later.
@MainActor
@Observable
final class AuthStore {
    enum State: Equatable {
        case unknown
        case signedOut
        case signedIn(AuthAccount)

        /// A sign-in just completed (signed out → signed in). Restoring a session at launch
        /// (unknown → signed in) and token refreshes do not count.
        func completesSignIn(from previous: State) -> Bool {
            guard case .signedOut = previous, case .signedIn = self else { return false }
            return true
        }
    }

    private(set) var state: State = .unknown
    /// The provider whose sign-in sheet is in progress, if any.
    private(set) var pendingProvider: AuthProvider?
    private(set) var isSigningOut = false
    private(set) var isDeletingAccount = false
    /// The account was just deleted on the server: the sheet shows a calm confirmation.
    /// Cleared by `dismissError()` and by any new sign-in/sign-out attempt or state change.
    private(set) var showsAccountDeletedNotice = false
    /// Calm Russian message for the account screen; never contains server/error text.
    private(set) var errorMessage: String?

    /// The account being deleted: foreign accounts the Apple re-auth publishes meanwhile are ignored.
    @ObservationIgnored private var deletingUserID: UUID?
    @ObservationIgnored private let backend: any AuthBackend
    @ObservationIgnored private let logger: any AppLogging
    @ObservationIgnored private var observation: Task<Void, Never>?
    @ObservationIgnored private let signOutFlushTimeout: Duration
    @ObservationIgnored private let restoreTimeout: Duration
    @ObservationIgnored private var restoreTimer: Task<Void, Never>?
    /// Called when the account changes (sign-in, sign-out, restored session), never for a token
    /// refresh of the same account.
    @ObservationIgnored var onAccountChange: ((AuthAccount?) -> Void)?
    /// Runs while the session still exists, next to the log flush, within the same time bound.
    @ObservationIgnored var beforeSignOut: (@MainActor () async -> Void)?
    /// Account deletion: runs before the request (suspend sync) ...
    @ObservationIgnored var beforeAccountDeletion: (@MainActor () -> Void)?
    /// ... and after it with whether the account was deleted (reset sync state, or resume sync).
    @ObservationIgnored var afterAccountDeletion: (@MainActor (_ deleted: Bool) -> Void)?

    init(backend: any AuthBackend, logger: (any AppLogging)? = nil,
         signOutFlushTimeout: Duration = .seconds(3), restoreTimeout: Duration = .seconds(10)) {
        self.backend = backend
        self.logger = logger ?? NoopAppLogger()
        self.signOutFlushTimeout = signOutFlushTimeout
        self.restoreTimeout = restoreTimeout
    }

    var account: AuthAccount? {
        if case .signedIn(let account) = state { return account }
        return nil
    }

    var isSignedIn: Bool { account != nil }
    var isBusy: Bool { pendingProvider != nil || isSigningOut || isDeletingAccount }

    /// Starts following the backend's session. Idempotent.
    func start() {
        guard observation == nil else { return }
        let updates = backend.accountUpdates()
        observation = Task { [weak self] in
            for await update in updates {
                guard let self else { return }
                let account: AuthAccount?
                switch update {
                case .restoring:
                    // An expired stored session is being refreshed: stay unknown, but never forever.
                    if self.state == .unknown { self.startRestoreTimer() }
                    continue
                case .account(let value):
                    if self.isDeletingAccount, let value, value.userID != self.deletingUserID { continue }
                    account = value
                    self.restoreTimer?.cancel()
                    self.restoreTimer = nil
                }
                let wasSignedIn = self.isSignedIn
                let newState = account.map(State.signedIn) ?? .signedOut
                // Token refreshes repeat the same account: no write, so no view invalidation.
                guard newState != self.state else { continue }
                // A mismatch message set during deletion must survive the account events.
                if !self.isDeletingAccount { self.errorMessage = nil }
                self.showsAccountDeletedNotice = false
                self.state = newState
                self.onAccountChange?(account)
                if self.isSignedIn, !wasSignedIn {
                    // Never block session updates on the network.
                    Task { await self.logger.flush() }
                }
            }
        }
    }

    private func startRestoreTimer() {
        guard restoreTimer == nil else { return }
        restoreTimer = Task { [weak self, restoreTimeout] in
            try? await Task.sleep(for: restoreTimeout)
            guard !Task.isCancelled, let self, self.state == .unknown else { return }
            self.restoreTimer = nil
            self.state = .signedOut
            self.onAccountChange?(nil)
        }
    }

    func signIn(with provider: AuthProvider) async {
        guard !isBusy else { return }
        errorMessage = nil
        showsAccountDeletedNotice = false
        pendingProvider = provider
        defer { pendingProvider = nil }
        do {
            try await backend.signIn(with: provider)
            logger.log(.authSignedIn, [.provider: .name(provider)])
        } catch where backend.isCancellation(error) {
            logger.log(.authSignInCancelled, [.provider: .name(provider)])
        } catch {
            errorMessage = String(localized: "Couldn’t sign in. Try again.")
            logger.log(.authFailed, error: error, [.provider: .name(provider), .operation: .name("sign_in")])
        }
    }

    func signOut() async {
        guard !isBusy else { return }
        errorMessage = nil
        showsAccountDeletedNotice = false
        isSigningOut = true
        defer { isSigningOut = false }
        // Logged while the account is still current, so it is attributed to it, and uploaded
        // while the session still exists. Sign-out waits at most `signOutFlushTimeout`; rows
        // that did not make it stay queued for this account.
        logger.log(.authSignedOut)
        await flushBounded()
        do {
            try await backend.signOut()
        } catch {
            // The SDK removes the local session before calling the server, so the user is
            // signed out here; only the server-side revocation failed. Nothing to retry.
            logger.log(.authFailed, error: error, [.operation: .name("sign_out")])
        }
    }

    /// Deletes the account on the server (and its synced data); the words stay on this device and
    /// the app continues signed out. Failure keeps the account (retry = call again). No final sync
    /// and no log flush run for the deleted account.
    func deleteAccount() async {
        guard !isBusy, let account else { return }
        errorMessage = nil
        isDeletingAccount = true
        deletingUserID = account.userID
        defer { isDeletingAccount = false; deletingUserID = nil }
        beforeAccountDeletion?()
        do {
            try await backend.deleteAccount()
        } catch where backend.isCancellation(error) {
            afterAccountDeletion?(false)
            logger.log(.authSignInCancelled,
                       [.provider: .name(AuthProvider.apple), .operation: .name("delete_account")])
            return
        } catch let mismatch as AppleAccountMismatch {
            if state != .signedOut {
                state = .signedOut
                onAccountChange?(nil)
            }
            afterAccountDeletion?(false)
            errorMessage = String(localized: "Sign in with the same Apple ID this account uses, then try again.")
            logger.log(.authFailed, error: mismatch, [.operation: .name("delete_account")])
            return
        } catch {
            afterAccountDeletion?(false)
            errorMessage = String(localized: "Couldn’t delete the account. Check the connection and try again. If it keeps failing, sign out and sign in again.")
            logger.log(.authFailed, error: error, [.operation: .name("delete_account")])
            return
        }
        // Resets the sync state while sync is still suspended.
        afterAccountDeletion?(true)
        do {
            try await backend.signOut()
        } catch {
            // Expected: the server session is gone; the SDK cleared it locally.
        }
        if state != .signedOut {
            state = .signedOut
            onAccountChange?(nil)
        }
        // After the state is signed out: rows logged during sign-out would stay attributed to the
        // deleted account otherwise. The success event is unattributed.
        logger.discardPending(accountID: account.userID)
        showsAccountDeletedNotice = true
        logger.log(.authAccountDeleted)
    }

    /// Waits until the log flush and `beforeSignOut` (the final sync) both finish, or the
    /// timeout fires, then cancels what is left. The queue's flush stops on cancellation (rows
    /// stay queued for this account).
    private func flushBounded() async {
        let before = beforeSignOut
        await withTaskGroup(of: Bool.self) { group in
            var pending = 1
            group.addTask { @MainActor in
                await self.logger.flush()
                return true
            }
            if let before {
                pending += 1
                group.addTask { @MainActor in
                    await before()
                    return true
                }
            }
            group.addTask { [signOutFlushTimeout] in
                try? await Task.sleep(for: signOutFlushTimeout)
                return false
            }
            while pending > 0, let finishedWork = await group.next() {
                guard finishedWork else { break }
                pending -= 1
            }
            group.cancelAll()
        }
    }

    /// Clears a shown error (e.g. when the account sheet closes) so it never resurfaces later.
    func dismissError() {
        errorMessage = nil
        showsAccountDeletedNotice = false
    }
}
