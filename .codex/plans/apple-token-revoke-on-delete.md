# Revoke the Sign in with Apple token on account deletion

## Goal

When a user with an Apple identity deletes the account, Apple's authorization is revoked via
`POST https://appleid.apple.com/auth/revoke` (App Review guideline 5.1.1(v)). At delete time the app
runs the existing Supabase web sign-in with Apple again (`signInWithOAuth`, PKCE), takes
`session.providerRefreshToken`, checks that the session is still the same user, and sends the token to
`delete-account` as `apple_refresh_token`. The function signs a client_secret JWT (ES256, `.p8`
stored only as function secrets, client_id = the Supabase Services ID), revokes the token, then
deletes the account as it does today.

## Constraints

User instruction (verbatim): "Отзыв токена Sign in with Apple при удалении аккаунта. Это главный
оставшийся блокер. Нужен ключ Apple .p8 и вызов REST /auth/revoke. Без этого Apple может отклонить
приложение из-за того, как удаляются аккаунты, вошедшие через Apple"

- `.p8`, key id, team id and Services ID live only in Edge Function secrets. Nothing ships in the app.
- Only Backend/ imports Supabase. Views are unchanged.
- No entitlements file. Sign-in stays as it is. No DB or SwiftData change.
- Logs carry status codes, enum keys and Bools only. Never log tokens, `sub`, ids or emails.
- Google-only accounts behave as today.

## Decisions

- Token source (user, 2026-12-10): option 2. Re-run the Supabase web sign-in with Apple and use
  `session.providerRefreshToken` (supabase-swift `Session.providerRefreshToken`, Types.swift:78).
  The function revokes it with `token_type_hint=refresh_token` and client_id =
  `APPLE_CLIENT_ID` = the Services ID. The re-auth session's user id must equal the current user's
  id. On a mismatch nothing is deleted. Fall back to option 1 (Appendix A) only if implementation
  step 1 shows Supabase returns no provider refresh token for Apple. Option 1 is not built upfront.
- Revoke failure blocks deletion (502, the user retries).
- A dedicated en+ru message for the account mismatch.
- Critic revision (2026-12-10):
  - On a mismatch the app signs out locally and shows the message.
  - The mismatch uses its own client-side error type, so a gateway 403 can't be mistaken for it.
  - A cancelled re-auth is logged.
  - The store keeps the message when the auth stream reports the account change.
- Deno tests run locally, not in CI.

## Current state (read)

- `Remember/Backend/SupabaseAuthBackend.swift`: `signIn` = `signInWithOAuth(provider:)`. `deleteAccount()` =
  `functions.invoke("delete-account")` with no body. `isCancellation` covers
  `ASWebAuthenticationSessionError.canceledLogin`.
- `supabase/functions/delete-account/index.ts`: validates the bearer token, removes feedback files, then
  `admin.auth.admin.deleteUser`. It reads no body.
- `AuthStore.deleteAccount()`: on error calls `afterAccountDeletion(false)` and shows the generic message.

## Implementation step 1 (gate, before any other change)

Temporary DEBUG-only code, not committed. After `signInWithOAuth(provider: .apple)` in
`SupabaseAuthBackend.signIn`, log
`(try? await provider.client.auth.session)?.providerRefreshToken != nil` as a Bool (print or AppLog
Bool value). Run it once on a simulator or device with a real Apple sign-in.
- `true`: continue with this plan and remove the probe.
- `false`: stop and report back. The implementation switches to Appendix A after the plan is revised.

## Acceptance criteria

- AC-1: For an account with an Apple identity, Delete permanently opens the Apple web sign-in. After
  the user completes it, the account is deleted, the app is signed out, local words stay, and the
  "Account deleted." notice shows. Manual: the app is no longer listed under Settings > Apple ID >
  Sign in with Apple.
- AC-2: If the user cancels the web sign-in, the account and session are kept, no error shows, the
  delete button is enabled again, and sync resumes.
- AC-3: If the re-auth session's user id differs from the account being deleted, nothing is deleted,
  the app ends up signed out and the Account sheet shows "Sign in with the same Apple ID this
  account uses, then try again." (en+ru).
- AC-4: If the session has no provider refresh token, or Apple's revoke fails, nothing is deleted and
  the existing generic deletion error shows.
- AC-5: A Google-only account gets no web sign-in and deletes as today.
- AC-6: For an Apple-identity user without `apple_refresh_token` (missing, not a string, or longer
  than 4096) the function returns 400 `apple_reauth_required` and deletes nothing. An already-deleted
  user still gets 200.
- AC-7: `scripts/check-secrets.sh` passes.

## Changes by file

### Server: `supabase/functions/delete-account/apple.ts` (new)

- `clientSecret(env: {teamId, keyId, clientId, privateKeyPem}, nowSeconds: number): Promise<string>`.
  - Header `{alg:"ES256", kid: keyId}`.
  - Payload `{iss: teamId, iat, exp: iat+300, aud:"https://appleid.apple.com", sub: clientId}`.
  - Key import: strip the PEM armor and whitespace, base64-decode,
    `crypto.subtle.importKey("pkcs8", der, {name:"ECDSA", namedCurve:"P-256"}, false, ["sign"])`.
  - Sign with `{name:"ECDSA", hash:"SHA-256"}`. Encode every part as base64url without padding.
  - Add a one-line comment: WebCrypto already returns raw r||s, which is the JWS ES256 format.
- `revokeAppleToken(refreshToken: string, env, fetchFn = fetch): Promise<number>` returns the HTTP
  status, or 0 on a network error.
  - POST `https://appleid.apple.com/auth/revoke` as form-urlencoded with
    `client_id, client_secret, token, token_type_hint=refresh_token`.
  - Apple answers 200 on success.

### Server: `supabase/functions/delete-account/index.ts`

After `getUser` succeeds and before the feedback cleanup:
- `if (data.user.identities?.some((i) => i.provider === "apple"))`:
  - Parse `await req.json().catch(() => null)` and read `token = body?.apple_refresh_token`. If it
    is not a string of length 1 to 4096, return `json(400, {error:"apple_reauth_required"})`.
  - If any of `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_CLIENT_ID` or `APPLE_PRIVATE_KEY` is missing,
    return `json(500, {error:"misconfigured"})`.
  - Run `status = await revokeAppleToken(...)`. If it is not 200, log
    `console.error("apple_revoke_failed", status)` and return `json(502, {error:"apple_revoke_failed"})`.
    Otherwise log `console.log("apple_revoked")`.
- Update the header comment with the Apple step and its secrets. Add one line explaining the order:
  revoke first, and a retry re-authenticates, so it gets a fresh token.
- No server-side user check: the bearer token and the refresh token come from the same fresh
  re-auth session. The client guards against the wrong account (below).

### Server: `supabase/functions/delete-account/apple_test.ts` (new, run locally with `deno test`)

- `clientSecret`: use a P-256 key from `crypto.subtle.generateKey`, exported to PKCS8 PEM. Check
  that the JWT has 3 segments, the header and payload fields are correct, and the signature verifies
  with the public key.
- `revokeAppleToken` with a fake `fetchFn`:
  - It sends the expected URL and form fields and returns 200.
  - A 400 answer returns 400.
  - A thrown error returns 0.

### App: `Remember/Backend/SupabaseAuthBackend.swift`

- `deleteAccount()`:
  1. `let current = try await provider.client.auth.session`.
  2. If `current.user.identities?.contains { $0.provider == "apple" } != true`, invoke as today.
  3. Otherwise:
     - Run `try await provider.client.auth.signInWithOAuth(provider: .apple)`. A cancellation
       propagates unchanged.
     - Read `let fresh = try await provider.client.auth.session`.
     - If `fresh.user.id != current.user.id`: run `try? await provider.client.auth.signOut(scope: .local)`,
       then throw `AppleAccountMismatch()`.
     - If `fresh.providerRefreshToken` is nil, throw `AccountDeletionFailure(errorCode: 0)`.
     - Run `invoke("delete-account", options: FunctionInvokeOptions(body: ["apple_refresh_token": token]))`
       and map errors with `deletionError` as today.
- Update the doc comment. Nothing else changes; `isCancellation` already covers the web sheet.

### App: `Remember/Services/Account/Auth.swift`

- Extend the `AuthBackend.deleteAccount` doc: it may show the Apple sign-in, throws a cancellation
  (see `isCancellation`) when the user closes it, and throws `AppleAccountMismatch` after signing out
  locally when the user picks a different Apple ID.
- New `struct AppleAccountMismatch: Error, CustomNSError` with domain "AppleAccountMismatch" and code 1.
  Client-side only, so it can't collide with HTTP statuses, and it logs as domain/code.
- `StaticAuthBackend`:
  - Add an init parameter `cancelsDeleteReauth: Bool = false` and `struct ReauthCancelled: Error {}`.
  - `deleteAccount()` throws `ReauthCancelled` when the flag is set.
  - `isCancellation` returns `error is ReauthCancelled`.

### App: `Remember/Stores/AuthStore.swift` (`deleteAccount()` catch block)

- If `backend.isCancellation(error)`: call `afterAccountDeletion?(false)` and log
  `.authSignInCancelled` with `[.provider: .name(AuthProvider.apple), .operation: .name("delete_account")]`.
  No message, then return.
- If `error is AppleAccountMismatch`:
  1. Call `afterAccountDeletion?(false)`.
  2. If `state != .signedOut`, set `state = .signedOut` and call `onAccountChange?(nil)` (the same
     pattern the success path uses).
  3. Race fix in the stream handler (AuthStore.swift:84-87): change `self.errorMessage = nil` to
     `if !self.isDeletingAccount { self.errorMessage = nil }`. Events that arrive later (B, nil)
     either hit the `newState == state` guard or arrive while the store is still deleting, so the
     message survives.
  4. Set the mismatch message and log `.authFailed` with `error: error` and
     `.operation: .name("delete_account")`. The domain and code reach the log through CustomNSError.
- Every other error keeps the current handling. `AccountDeletionFailure` already carries 400, 502
  and 500 as errorCode in `authFailed`.

### App: `Remember/Services/UITestSupport/UITestLaunchConfiguration.swift` + `RememberUITests/E2ETestCase.swift`

- Add the auth case `deleteReauthCancelled`, which maps to
  `StaticAuthBackend(account: .testAccount, cancelsDeleteReauth: true)`.

### Localization (`Localizable.xcstrings`)

- Add "Sign in with the same Apple ID this account uses, then try again."
  - ru: "Войдите с тем же Apple ID, который привязан к этому аккаунту, и попробуйте снова."

### `docs/architecture.md` (Account deletion paragraph)

- One sentence: Apple-identity accounts re-run the web sign-in, the provider refresh token goes to
  `delete-account`, and the function revokes it before deleting. List the secrets.

## Reuse

- Existing pieces: `signInWithOAuth`, `functions.invoke`, the `AccountDeletionFailure` mapping, the
  `isCancellation` path, `StaticAuthBackend` and its launch modes, the `deleteAccountConfirmingDialog`
  E2E helper, and the resume via `afterAccountDeletion(false)`.
- No new dependency: Deno's WebCrypto signs ES256.

## Data compatibility

- No SwiftData or DB change, and local words are never touched.
- Existing Google accounts are unaffected.
- The function stays idempotent for an already-deleted user.

## Verification

- Unit tests in `RememberTests/AuthStoreTests.swift`:
  - Cancellation: no errorMessage, still signed in, `afterAccountDeletion(false)` is called, no
    `authFailed` log.
  - Mismatch race: the fake's `deleteAccount` publishes `.account(B)` and then `.account(nil)` (yield,
    then `await Task.yield()`) before throwing `AppleAccountMismatch`. Afterwards the store is
    `.signedOut`, `errorMessage` is the mismatch text, `afterAccountDeletion(false)` was called and
    `authFailed` was logged.
  - Cancellation is logged as `authSignInCancelled` with operation `delete_account`.
  - The existing tests stay green.
- Deno: `deno test supabase/functions/delete-account/` and `deno check .../index.ts`.
- E2E `AccountFlowTests.testDeleteAccountReauthCancelledKeepsAccount`:
  - Launch `.empty` with auth `.deleteReauthCancelled` and call `deleteAccountConfirmingDialog()`.
  - Assert there is no `accountDeletedNotice`, no deletion error text (the existing failure
    test's error element or text is absent), and that `deleteAccountButton` is enabled again.
  - The real Apple web sheet can't run in XCUITest; the fake backend stands in for both the sheet
    and the server.
  - The existing deletion tests stay as they are.
  - PR label: the shard containing `AccountFlowTests`.
- Build with zero warnings, plus `scripts/check-localization.sh` and `scripts/check-secrets.sh`.
- Manual checks (after the setup below):
  1. Apple account: delete, complete the web sign-in, the app is signed out and the notice shows. The
     function logs `apple_revoked`, and the app is gone from Settings > Apple ID > Sign in with Apple.
  2. Cancel the web sheet: the account is kept and no error shows.
  3. Sign in again with Apple after deleting: Apple asks for consent again, which proves the revoke.
  4. Deleting a Google account shows no sheet.
  5. With a wrong `APPLE_PRIVATE_KEY`, deletion is blocked and shows the error; the account is kept.

## Manual setup (user)

1. Use the Services ID that Supabase's Apple provider already uses (Supabase Dashboard > Auth >
   Providers > Apple > Client IDs). This becomes `APPLE_CLIENT_ID`.
2. Get a `.p8` key enabled for Sign in with Apple whose primary App ID is grouped with that Services
   ID. You can reuse the key behind Supabase's Apple provider secret if you still have the file.
   Otherwise create one under Apple Developer > Keys. Note its Key ID. Team ID is `ZSQBQ4Q3R6`.
3. Set the secrets:
   `supabase secrets set APPLE_TEAM_ID=ZSQBQ4Q3R6 APPLE_KEY_ID=<key id> APPLE_CLIENT_ID=<services id> APPLE_PRIVATE_KEY="$(cat /path/outside/repo/AuthKey_<id>.p8)"`.
   Never put the `.p8` inside the repo.
4. Run `supabase functions deploy delete-account`.

## Risks

- Mismatch side effect: the web re-auth may create account B on the server, and B stays there as an
  empty account. The app signs out locally. Sync state stays linked to A until the next sign-in
  (normal sign-out behavior).
- Late stream events: if the `.account(B)` event is delivered only after `deleteAccount` has
  returned, the sheet briefly shows B and the message clears. The unit test covers in-call
  delivery only. Upgrade if this shows up: ignore the stream events until the following `.account(nil)`.
- Supabase may return no provider refresh token for Apple. Step 1 checks this first, before anything
  else is built.
- The revoke's client_id must equal the Services ID that issued the token. A wrong secret makes
  Apple answer 400, which blocks deletion, and manual check 5 exposes it.
- If the revoke succeeds but `deleteUser` then fails, the retry re-authenticates (creating a new
  grant) and revokes again, so the result is consistent.
- An Apple outage blocks deletion (accepted in Decisions).

## Open decisions

- None. All earlier decisions are settled under Decisions.

## Appendix A: fallback (only if step 1 returns false)

- Native `ASAuthorizationAppleIDProvider` re-auth (`requestedScopes = []`) in the new
  `Backend/AppleReauthorization.swift` returns `authorizationCode`.
- It needs `Remember.entitlements` with `com.apple.developer.applesignin` and
  `CODE_SIGN_ENTITLEMENTS` in `project.yml`.
- The app sends `apple_authorization_code`. The function exchanges it at `/auth/token` with
  client_id = bundle id `com.kirilltk.remember`, compares the `id_token` `sub` with the Apple
  identity's `identity_data.sub` (403 on mismatch, nothing revoked), then revokes the returned
  refresh token.
- `isCancellation` also covers `ASAuthorizationError.canceled`.
- The App ID and the Services ID must be grouped.

## Plan review notes (binding for implementation)

1. Use the `Session` returned by `signInWithOAuth` as `fresh`; no second `auth.session` read.
2. Apple-identity check: fetch `try await auth.user()` (not the stored session's `identities`), or also treat `AuthAccount.provider == .apple` as Apple.
3. docs/architecture.md: replace the "Open gap: Sign in with Apple token revocation" note (~line 724) and extend the Account row (~line 45) with Apple re-auth + `AppleAccountMismatch`; close the blocker in the feedback-todo tracker.
4. Add a `deleteReauthCancelled` assertion to `testUITestAuthStateParsing`.
5. In `index.ts` name the Apple token `appleToken` (no shadowing of the bearer `token`).
6. Keep only `deno test` if `deno check` cannot resolve `jsr:` imports locally.

## Step 1 gate result

2026-12-10: real Apple web sign-in returned providerRefreshToken (and providerToken). Primary path confirmed; Appendix A not needed.

## Approval

2026-12-10: approved by user.
