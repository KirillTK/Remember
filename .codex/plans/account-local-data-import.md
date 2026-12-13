# Account sign-in: import local words or start with the account's

Base: efaaf82. Mode: full. Pre-existing ` M Remember/InfoPlist.xcstrings` is not part of this task.

## Goal

When an account is signed in (or changed) and this iPhone holds words the account does not own
(guest words, or another account's copy), a popup over any screen asks: "Import N words" or
"Don't import". Import uploads them (existing link/merge). Don't import replaces the local data
with the account's data. One local SwiftData store, owned by at most one account
(`sync.v1.linkedAccountID`).

## Constraints (user, verbatim)

> Когда выбираешь аккаунт пусть приложение предложит импортировать слова локально сохраненные -
> пока немного странно работает что один бд на несколько аккаунтов может работать - как вообще
> стоит разделять это?

Plus the decisions below. Not in production: breaking changes OK, no old-client compat.

## Decisions (2026-12-13, user)

- D1 Sign-out keeps data and link (unchanged).
- D2 The prompt is a popup presented over any screen, shown as soon as the account is signed in /
  changed and local words it does not own exist. Replaces the AccountView-only merge dialog.
- D3 Choices: "Import N words" / "Don't import". Don't import = replace local data with the
  account's data, also for guest / unsynced words (user accepted losing them). Because this
  overrides the never-lose-words invariant, it requires a second destructive confirmation naming
  the N words whenever any local row is unsynced; when everything is already on another account's
  server it is skipped. After a choice the popup and the paused card disappear.
- D4 The popup is shown only at the app root (RootTabView). AccountView already dismisses itself on
  sign-in (AccountView.swift:55), so the popup appears over the main screen right after the Account
  sheet closes. Both popups are standard system alerts (no custom UI); copy reference:
  `account-local-data-import/mockups.html`.

## Separation model

| | A: one store, owned by the linked account (chosen) | B: one SwiftData store per account + guest store |
|---|---|---|
| Model | Today's store + `linkedAccountID`. Foreign local data on sign-in: import (existing link) or replace. | `ModelContainer` per account; swap on auth change. |
| Code | 2 store/engine methods, 1 store state, 1 popup modifier. | Rebuild every store/service on swap, migrate existing store into "guest", cross-container import. |

A: the server is the per-account store; the device keeps one working copy.

Rules:
- Sign-in with 0 active local words (any link state): link automatically, no popup (fresh install
  and wizard unchanged; for another account's copy with only tombstones this is the existing
  `engine.link`, nothing is lost).
- Sign-in with ≥1 active word and `linkedAccountID` nil or another account: status
  `.accountMismatch` (paused, no cycle), popup shown.
- Import → existing `confirmLinkToCurrentAccount()`.
- Don't import → if `isFullySynced` (another account's server holds every row): replace at once.
  Else a second alert "Delete N words from this iPhone?" (destructive "Delete" / "Cancel");
  Delete → replace; Cancel → the first popup shows again.
- Replace: in one context hard-delete every Workspace, WordFolder, Word, FolderMembership,
  StudyDay, ReviewLogEntry; link with fresh `SyncState`; reload stores; `.link` cycle. Hard delete
  because soft-delete tombstones would be pushed into the new account.
- `isFullySynced`: `linkedAccountID != nil`, every Workspace/WordFolder/Word/FolderMembership/
  StudyDay has `serverUpdatedAt != nil`, `!= relinkSentinel`, `!isSyncDirty`; every ReviewLogEntry
  `uploadedAt != nil`. `heldIDs` rows count as on the server.
- Per-device data (achievements, daily activity, game records, catalog downloads) untouched.
- App killed while the popup is up: next launch restores the session → same popup.

## Acceptance criteria

- AC-1 Guest with ≥1 word signs in: popup "Import words from this iPhone?" with "Import N words"
  (plural-aware) and "Don't import" appears over the current screen (after the Account sheet closes); no
  link, no cycle until a choice.
- AC-2 Import: local and account words both appear; status reaches "Synced"; popup and paused card
  gone.
- AC-3 Don't import with unsynced rows: second alert "Delete N words from this iPhone?"; Delete →
  local words gone, workspace gate shows waiting, then the account's words appear; Cancel → words
  kept, first popup shown again.
- AC-4 Another account's copy, fully synced: Don't import replaces without the second alert.
- AC-5 0 active local words: sign-in links automatically, no popup.
- AC-6 Restored session at launch with foreign words shows the popup over the tabs.
- AC-7 Guest who never signs in: no change.
- AC-8 en + ru, ru all plural forms; zero warnings; check-localization passes.

## Changes by file

Services
- `Remember/Services/Sync/SwiftDataSyncStore.swift`
  - `nonisolated func localSummary() throws -> (activeWords: Int, fullySynced: Bool)` — one context.
  - `nonisolated func replaceAllLocalData(allowingUnsynced: Bool) throws -> Bool` — same context:
    if `!allowingUnsynced` and not fully synced return false; else `context.delete` all rows of the
    six types, save, true.
- `Remember/Services/Sync/SyncEngine.swift`
  - `localSummary()` forwards, ANDs `fullySynced` with `state.load().linkedAccountID != nil`.
  - `replaceLocal(linkingTo:allowingUnsynced:) throws -> Bool` — `replaceAllLocalData`; on true save
    `SyncState(linkedAccountID:, capabilityVersion:, linkedAt: now())`.
- `Remember/Services/Logging/AppLog.swift` — `syncLinkChoice` (`sync.link_choice`, `.reason` =
  `guest`|`other`), `syncReplaced` (`sync.replaced`, attr `.relink` Bool = had unsynced rows).

Stores
- `Remember/Stores/SyncStore.swift`
  - `struct LinkChoice: Equatable { let words: Int; let fromOtherAccount: Bool; let fullySynced: Bool }`;
    `private(set) var linkChoice: LinkChoice?`; view-bound `var isPresentingLinkChoice = false`,
    `var isConfirmingDiscard = false`.
  - `accountDidChange`: compute `engine.localSummary()` in both the mismatch branch and the
    `linkedAccountID == nil` branch. `activeWords == 0` → `engine.link` + `startCycle(.link)` (for a
    mismatch too). Else `.accountMismatch`, set `linkChoice`, `isPresentingLinkChoice = true`, log,
    return. Throws → `fail(error, trigger: .link)`. `account == nil` → clear `linkChoice` and both
    flags.
  - `confirmLinkToCurrentAccount()` (Import): as today, plus clear `linkChoice` and flags.
  - `declineImport()`: `fullySynced` → `replace(allowingUnsynced: false)`; else
    `isConfirmingDiscard = true`.
  - `confirmDiscard()` → `replace(allowingUnsynced: true)`. `cancelDiscard()` →
    `isConfirmingDiscard = false; isPresentingLinkChoice = true`.
  - `private func replace(allowingUnsynced:)`: `engine.replaceLocal`; true → clear choice/flags,
    `try? workspaces.load()`, `try? folders.load()`, `studyHistory?.reload()`, the silent streak
    reconcile used in the `succeeded` path (SyncStore.swift:75-79, 308-314), log, status `.idle`,
    `workspacePullFinished = false`, `startCycle(.link)`. `WorkspaceStore.load()`
    (WorkspaceStore.swift:84-93) falls back when the active row is gone, so `activeID == nil` and the
    gate shows `waitingForAccount`. False (only possible without `allowingUnsynced`: a row became
    dirty) → `isConfirmingDiscard = true`.
  - `text(for: .accountMismatch)`: "Choose what to do with the words on this iPhone. Sync is paused."
    (shown only while the popup is pending).
  - `finishAccountDeletion(deleted: true)` clears `linkChoice`/flags.

Views
- New `Remember/Views/Account/LinkChoicePrompt.swift`: plain `ViewModifier` +
  `View.linkChoicePrompt()`, two `.alert`s bound to `sync.isPresentingLinkChoice` /
  `isConfirmingDiscard`.
  - Alert 1 (`.alert`, no cancel): title guest "Import words from this iPhone?" / other "This iPhone
    has another account's words"; message "Import adds them to this account. Don't import replaces
    them with the account's words."; buttons "Import %lld words" → `confirmLinkToCurrentAccount()`,
    "Don't import" → `declineImport()`.
  - Alert 2: title "Delete %lld words from this iPhone?" (plural); message "They are not saved in
    any account and cannot be restored."; "Delete" (`.destructive`) → `confirmDiscard()`; "Cancel"
    (`.cancel`) → `cancelDiscard()`.
  - Accessibility ids on buttons: `linkChoiceImport`, `linkChoiceDecline`, `linkChoiceDelete`,
    `linkChoiceCancel` (alert buttons are matched by label in E2E if ids are not exposed).
- `Remember/RememberApp.swift`: `RootTabView().linkChoicePrompt()` (only host).
- `Remember/Views/Account/AccountView.swift`: remove `mismatchBlock`'s
  merge button, `confirmingMerge` and the merge `confirmationDialog`; keep `calmNote(statusText)`
  with id `syncMismatch` while `.accountMismatch`.

Localization (`Remember/Localizable.xcstrings`, en + ru)
- New: the two titles, both messages, "Import %lld words" (ru one/few/many/other: "Импортировать
  %lld слово/слова/слов/слова"), "Don't import" ("Не импортировать"), "Delete %lld words from this
  iPhone?" (ru plurals: "Удалить %lld слово/слова/слов/слова с этого iPhone?"), "Delete"/"Cancel"
  (reuse if present), new mismatch status text.
- Grep, then remove unused: "Merge dictionaries", "Merge dictionaries?", "Merge", the merge message,
  the old mismatch status text (only AccountView.swift:489-501 and SyncStore.swift:350 known).
- Do not touch `InfoPlist.xcstrings`.

UI-test support
- `Remember/Services/UITestSupport/UITestSyncRemote.swift` `UITestSyncState`, with entries in
  `makeRemote` (:447) and `seedState` (:513):
  - `linkedToTestAccount`: link to `StaticAuthBackend.testAccount`, remote as `.empty`.
  - `linkedFailsOnce`: link to the test account, `failNextCalls = 1`; only SyncFlowTests:87.
    `failsOnce` unchanged.
  - `linkedToOtherAccountSynced`: link to `otherAccountID`; remote as `.remoteVocabulary`; used with
    fixture `syncedVocabulary` (clean words, stamped workspace, no folders/memberships/study days —
    UITestFixtures.swift:124-130, 298-304).
- `RememberUITests/E2ETestCase.swift:19`: add the three states to the sync enum.

Docs
- `docs/architecture.md` §Sync: replace the Linking bullet with the rules above (short), and amend
  "Nothing hard-deletes a local word" with "except Don't import on sign-in (confirmed when unsynced)".

## Reuse

- Import = `SyncEngine.link` + `prepareLink` + `confirmLinkToCurrentAccount`.
- Paused state `.accountMismatch`, `calmNote`, `startCycle(.link)`, gate `waitingForAccount`,
  `WorkspaceStore.load()` fallback, `isSyncDirty`, `relinkSentinel`.
- `.alert` with `.destructive`/`.cancel` roles (DESIGN.md system dialogs).

## Data compatibility

- No SwiftData schema change; `SyncState` unchanged. Linked installs unaffected.
- Guest / other-account words are deleted only after Don't import (+ confirmation when unsynced),
  per D3.

## Verification

Unit tests (`RememberTests`)
- `SwiftDataSyncStoreTests`: `localSummary` counts active words only; `fullySynced` false for a nil,
  sentinel, dirty row and an un-uploaded review log, true when all clean;
  `replaceAllLocalData(allowingUnsynced: false)` with one dirty word → false, nothing deleted;
  `true` → all six types deleted.
- `SyncEngineTests`: `replaceLocal` false keeps `SyncState`; true saves the new link with empty
  cursors; `fullySynced` false without a link.
- `SyncStoreTests`: guest with words → `.accountMismatch`, popup flag true, nothing linked, no
  cycle; 0 words (guest and other account) → auto-link; `declineImport` unsynced → confirm flag,
  nothing deleted; `cancelDiscard` → popup flag back; `confirmDiscard` → linked to new account,
  `workspaces.activeID == nil` right after, `.link` cycle started; fully synced `declineImport` →
  replaced without confirm flag; `isPresentingLinkChoice` false after Import, replace and sign-out.
- Grep existing SyncStoreTests that sign in with local words and expect auto-link; update them.

E2E (`SyncFlowTests`, fixtures via `UITEST_FIXTURE` / `UITEST_SYNC`)
- `testSignInDownloadsAccountWords` (`basicVocabulary`, signedOut, `remoteVocabulary`): after
  Google sign-in wait for the Account sheet to close, then the popup shows over the main screen; tap "Импортировать 5 слов"; existing asserts.
- New `testGuestDontImportDeletesLocalWordsAfterConfirmation`: same launch; "Не импортировать" →
  "Удалить 5 слов с этого iPhone?" → "Удалить"; "дом" gone, "мост" appears (do not assert "кот":
  remote holds it, UITestSyncRemote.swift:473).
- New `testCancellingDeletionKeepsLocalWords`: same launch; "Не импортировать" → "Отмена"; popup
  shown again; tap import; "дом" and "мост" present.
- Rewrite SyncFlowTests:98-125 (`testOtherLinkedAccountAsksBeforeMerging`,
  `testCancellingTheMergeDialogKeepsSyncPaused`): `basicVocabulary`, signedIn,
  `linkedToOtherAccount` → popup over the tabs at launch (AC-6); first test imports → "Синхронизировано";
  second replaced by `testOtherSyncedAccountReplacesWithoutConfirmation` (`syncedVocabulary`,
  `linkedToOtherAccountSynced`): "Не импортировать" → no delete alert; gate/empty state first,
  then "дом" gone and "мост" appears.
- Repoint launches with words + signed-in auth to `.linkedToTestAccount`; grep all launches
  (including the launch helper's default auth). Known: StudyPlanFlowTests:34,
  AccountFlowTests:87/98/129; SyncFlowTests:87 → `linkedFailsOnce`.
- iOS 26 alert buttons: match by label; no popover fallback needed for `.alert`.
- PR label: none (SyncStore shared → all shards).

Build: `xcodegen generate` (new LinkChoicePrompt.swift); build zero warnings;
`scripts/check-localization.sh`; RememberUnitTests; locally `-only-testing:RememberUITests/SyncFlowTests`
and `AccountFlowTests`.

Manual (real Supabase): guest with words → sign in → Import → words on server; sign out, sign in
with account B → Don't import (fully synced, no confirm) → B's words; edit a word offline,
sign out, sign into A → Don't import asks to confirm; VoiceOver reads both alerts; ru plurals for 1, 3, 5.

## Risks

- D3 deliberately permits losing unsynced words; the second alert is the only guard. Its copy must
  state N and irreversibility.
- Root-only popup (D4): if another sheet stays open (e.g. feedback opened from Account, which then
  does not dismiss, or add word during a launch-time restore), the popup shows once it closes; sync
  stays paused meanwhile.
- Hard delete is new; the fully-synced fast path relies on `fullySynced`, covered by unit tests.
- E2E churn from repointed launches.
- Implementer checks that `syncedVocabulary` words' `lastModifiedAt` equals `serverUpdatedAt`
  (fixture sets `updatedAt`); otherwise the no-confirm E2E fails visibly.

## Open decisions

None blocking. Per-account stores (B) rejected.

## Approval

2026-12-13 — approved by user (implement in a new worktree).
