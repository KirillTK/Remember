# Account avatar in toolbar (lite)

Base: 96fa2361226de42f8fb8fd47886290b0b3c62cc4; pre-existing: `?? .codex/plans/games-top-up-small-pool.md`.

## Goal
Signed in with a provider that supplies a photo (Google), the Account toolbar button shows the
user's avatar instead of `person.crop.circle`. Apple gives no photo → icon stays.

## AC
- AC-1 Google account with `avatar_url`/`picture` in user metadata → round avatar (28pt) in the toolbar button.
- AC-2 Signed out, Apple, missing/failed image → the existing `person.crop.circle` icon.
- AC-3 Accessibility label "Account" and id `accountButton` unchanged.

## Changes
- `Services/Account/Auth.swift`: `AuthAccount.avatarURL: URL?` (default nil).
- `Backend/SupabaseAuthBackend.swift`: `account(from:)` reads `userMetadata["avatar_url"] ?? ["picture"]`, https only.
- `Views/Components/AccountToolbarButton.swift`: read `AuthStore.account?.avatarURL`; `AsyncImage` clipped to a circle, icon as placeholder/failure.
- `RememberTests/SupabaseAdapterTests.swift`: avatar mapping (avatar_url, picture fallback, non-https → nil).

## Verification
Build, RememberUnitTests (SupabaseAdapterTests). No E2E: the UI-test backend has no avatar, the flow is unchanged
(the button still opens Account); visual check manual on a Google account.

## Risks
- Image is network-loaded each launch (AsyncImage uses URLCache); offline → icon.
- No new strings, no persistence change.

## Approval
2026-12-12 — approved by user (worktree, PR with skip-e2e label).
