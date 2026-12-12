import AuthenticationServices
import Foundation
import Supabase

/// Thin adapter over supabase-swift's native auth API; no custom token handling.
/// - `signInWithOAuth` runs the provider's web sign-in in ASWebAuthenticationSession with PKCE
///   (no app entitlement needed, so it works with a free Personal Team).
/// - The SDK stores the session in the Keychain and refreshes tokens itself.
/// - `authStateChanges` is the single source of the signed-in account.
@MainActor
final class SupabaseAuthBackend: AuthBackend {
    private let provider: SupabaseClientProvider

    init(provider: SupabaseClientProvider) {
        self.provider = provider
    }

    func accountUpdates() -> AsyncStream<AuthUpdate> {
        let changes = provider.client.auth.authStateChanges
        return AsyncStream { continuation in
            let task = Task {
                for await (event, session) in changes {
                    continuation.yield(Self.update(for: event, session: session))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func signIn(with provider: AuthProvider) async throws {
        try await self.provider.client.auth.signInWithOAuth(provider: Self.sdkProvider(provider))
    }

    /// `.local`: signs out this device only (revokes this session), never the user's other devices.
    func signOut() async throws {
        try await provider.client.auth.signOut(scope: .local)
    }

    /// Calls the `delete-account` Edge Function; the client adds the session's bearer token (after
    /// refreshing it). The function deletes the auth user, every synced row goes by cascade.
    /// An Apple-identity account first re-runs the Apple web sign-in: its provider refresh token goes
    /// to the function, which revokes it at Apple. A cancelled sheet propagates (see `isCancellation`);
    /// a different Apple ID signs out locally and throws `AppleAccountMismatch`.
    func deleteAccount() async throws {
        do {
            let body = try await appleRevocationBody()
            try await provider.client.functions.invoke("delete-account", options: FunctionInvokeOptions(body: body))
        } catch {
            throw Self.deletionError(error)
        }
    }

    /// Empty for non-Apple accounts; otherwise re-runs the Apple web sign-in for a fresh refresh token.
    private func appleRevocationBody() async throws -> [String: String] {
        let auth = provider.client.auth
        let current = try await auth.user()
        guard current.identities?.contains(where: { $0.provider == "apple" }) == true else { return [:] }
        let fresh = try await auth.signInWithOAuth(provider: .apple)
        guard fresh.user.id == current.id else {
            try? await auth.signOut(scope: .local)
            throw AppleAccountMismatch()
        }
        guard let token = fresh.providerRefreshToken else { throw AccountDeletionFailure(errorCode: 0) }
        return ["apple_refresh_token": token]
    }

    func isCancellation(_ error: Error) -> Bool {
        (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
    }

    /// Maps the Functions errors to `AccountDeletionFailure` (status / 0); anything else is unchanged.
    nonisolated static func deletionError(_ error: Error) -> Error {
        guard let functionsError = error as? FunctionsError else { return error }
        switch functionsError {
        case .httpError(let code, _): return AccountDeletionFailure(errorCode: code)
        case .relayError: return AccountDeletionFailure(errorCode: 0)
        }
    }

    nonisolated static func sdkProvider(_ provider: AuthProvider) -> Provider {
        switch provider {
        case .apple: .apple
        case .google: .google
        }
    }

    /// With `emitLocalSessionAsInitialSession` the stored session is emitted even when expired;
    /// the SDK requires checking `isExpired`. An expired one is `.restoring` (not signed out) until
    /// the SDK emits `tokenRefreshed`/`signedIn` with a valid session.
    nonisolated static func update(for event: AuthChangeEvent, session: Session?) -> AuthUpdate {
        guard let session else { return .account(nil) }
        if event == .initialSession, session.isExpired { return .restoring }
        return .account(account(from: session.user))
    }

    nonisolated static func account(from user: User) -> AuthAccount {
        // Google puts the photo in `avatar_url`/`picture`; Apple has none.
        let avatar = (user.userMetadata["avatar_url"] ?? user.userMetadata["picture"])?.stringValue.flatMap(URL.init(string:))
        return AuthAccount(userID: user.id, email: user.email,
                           provider: user.appMetadata["provider"]?.stringValue.flatMap(AuthProvider.init(rawValue:)),
                           avatarURL: avatar?.scheme == "https" ? avatar : nil)
    }
}
