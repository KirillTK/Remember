# Guest import revives a pair deleted in the account

Base: `bc49cad`. The uncommitted `Remember/InfoPlist.xcstrings` change is not part of this task; do not touch it or stage it.

## Goal

A guest re-creates pl–ru, adds words, signs in and picks «Импортировать N слов». The account holds
a workspace tombstone for the same deterministic id (`WorkspaceID.make("pl","ru")`). Today, the first
pull reaches `RemoteMergePolicy.decide` branch 5 (remote `deletedAt`, local dirty and live) and
returns `.softDelete`, so `applyWorkspaces` hides the pair and its words. The pair must stay live
on the phone, and the next push must write the live row over the server tombstone.

## Constraints (user, verbatim)

- Правило «удаление побеждает конкурентную правку» для обычной синхронизации не меняем. Исключение только для явного выбора «Импортировать» в попапе (confirmLinkToCurrentAccount) и только для workspaces, которые на момент импорта живые локально.
- Сохранить поведение папок, связей и слов. Никаких hard-delete. Серверные данные аккаунта не затираются, кроме воскрешения этой пары.
- Учесть детерминированный WorkspaceID (uuid v5 пары) и insertTombstone.
- Проверить и тот же сценарий для папки каталога (CatalogFolderID = uuid v5 workspace + set), если там тот же механизм.

## Findings that shape the fix

- `confirmLinkToCurrentAccount` → `SyncEngine.link(to:)` → `prepareLink()`. A guest workspace stays
  `serverUpdatedAt == nil` (dirty), so it hits branch 5. A workspace that was synced to another
  account gets the re-link sentinel and hits branch 2 → `serverWins` → `.softDelete`. Decision
  (user): the exception covers only guest data, so a sentinel-stamped (previously linked) pair is
  NOT covered and follows the normal rule.
- `.insertTombstone` only fires when there is no local row. With a live local row it never applies,
  so it needs no change. A stale local tombstone (not live at import) still follows the normal rules.
- Catalog folders: `CatalogFolderID` collides the same way, but `applyFolders` already ignores a
  remote tombstone for a set folder (`!isUserFolder && isActive` → `keepSetFolderActive`, dirty,
  pushed live). Nothing to change there; a test pins it. User folders, words and memberships use
  random ids (memberships are keyed by word+folder), so they never collide with the guest rows.
- Deleting a pair does NOT tombstone its content: `WorkspaceCatalog.delete`
  (Remember/Services/Workspaces/WorkspaceCatalog.swift:160-170) only marks the workspace deleted.
  The old pair's words, folders and memberships stay LIVE on the server under the same
  workspace_id and are hidden only by the workspace's `deletedAt`. Reviving the workspace therefore
  brings them back on the phone (pulled live, now under a live workspace). This matches the local
  re-add path (`WorkspaceCatalog.swift:67`, clears `deletedAt` on the existing row) and the
  `insertTombstone` doc (Remember/Backend/RemoteMergePolicy.swift:80-83: "re-adding the pair could
  bring them back"). Default: accept it (open decision 1); no extra server writes, no tombstoning
  of old rows. Rows that were individually tombstoned before stay tombstoned.
- The server accepts the revival: the client controls `deleted_at` on upsert. `InMemorySyncRemote.put`
  copies `deletedAt` from the record. No DB change.
- Words are only hidden because their workspace is soft-deleted. If the workspace stays live, the
  words, folders and memberships stay visible.

## Acceptance criteria

- AC-1: Guest data has live pl–ru, and the account has a pl–ru tombstone. After «Импортировать» and
  one cycle, the local workspace is live (`deletedAt == nil`), and every local word of it is active and listed.
- AC-2: In the same cycle, the server workspace row for that id has `deletedAt == nil`, and the
  guest words exist on the server for the signed-in account.
- AC-3: The local catalog folder of that pair (same `CatalogFolderID` as a server tombstone) stays
  active and is pushed with `deletedAt == nil`.
- AC-4: Ordinary sync is unchanged. Without the import choice (already linked, dirty live local
  workspace, remote tombstone newer), the workspace is still soft-deleted (branch 5).
- AC-5: The exception covers only workspaces live at the moment of import. A workspace that was
  already a local tombstone at import stays deleted, and a server tombstone for an id with no
  local row is still stored via `.insertTombstone`.
- AC-6: The exception lasts for one cycle. After the first fully successful cycle, a later remote
  tombstone of the same pair wins again (AC-4 rule).
- AC-7: Server rows of other workspaces, the old pair's server words and folders, and the other
  account's rows are not modified by the import (existing LinkChoiceSafetyTests stay green). The
  old pair's live server words become visible again next to the guest words (open decision 1
  default); its individually tombstoned rows stay tombstoned.
- AC-9: The no-popup `engine.link(to:)` path (SyncStore.swift:145) leaves
  `importedWorkspaceIDs` empty.
- AC-8: Nothing is hard-deleted. The only path that deletes is still the existing `replaceAllLocalData`, used by «Не импортировать».

## Changes by file

1. `Remember/Services/Sync/SyncState.swift`
   - Add `var importedWorkspaceIDs: Set<UUID>` (doc: "live local workspaces at an «Import» link; a
     remote tombstone does not hide them until the first successful cycle"). Init param default `[]`,
     add it to `CodingKeys`, and decode it with `decodeIfPresent ?? []`.

2. `Remember/Services/Sync/SwiftDataSyncStore.swift`
   - `prepareLink()` (SwiftDataSyncStore.swift:112) → `@discardableResult prepareLink() throws -> Set<UUID>`.
     In the existing workspace loop, collect the ids where `deletedAt == nil && serverUpdatedAt == nil`
     (guest data only, never synced) before the stamp is reset. Verify the sentinel representation in code first. `@discardableResult` keeps other callers (tests) compiling unchanged.
   - `applyWorkspaces` (:225; only caller SyncEngine.swift:167) → `applyWorkspaces(_:linkedAt:reviving: Set<UUID> = [])`: before the `switch`, add:
     `if remote.deletedAt != nil, reviving.contains(remote.id), let live = workspaces.first(where: { $0.id == remote.id && $0.deletedAt == nil }) { live.updatedAt = now(); continue }`
     It checks for ANY live local row with that id, not `byID` (which keeps the first row by id and
     may be a duplicate tombstone).
     with a one-line comment ("the user chose Import: the live pair overrides the account's
     tombstone; the next push revives it"). `updatedAt = now()` mirrors `keepSetFolderActive`, so a
     sentinel row is also dirty and pushed. Do not stamp `serverUpdatedAt`.

3. `Remember/Services/Sync/SyncEngine.swift`
   - `link(to:)` (SyncEngine.swift:65) → `link(to:importing: Bool = false)`: `let live = try local.prepareLink()`, then save
     `SyncState(..., linkedAt: now(), importedWorkspaceIDs: importing ? live : [])`.
   - `pullWorkspaces`: pass `reviving: current.importedWorkspaceIDs` to `applyWorkspaces`.
   - `run`: set `current.importedWorkspaceIDs = []` right before the final `persist` (after the
     pushes succeed). `persist` copies `fresh.importedWorkspaceIDs = owned.importedWorkspaceIDs`. A
     failed or cancelled cycle keeps the set, so a retry still protects the pair. A retry can
     re-fetch the tombstone (`pullWorkspaces` uses `overlapping(by:)`); the retained set is what protects it.
   - `replaceLocal` builds a fresh `SyncState`, so the set is empty there (no change).

4. `Remember/Stores/SyncStore.swift`
   - `confirmLinkToCurrentAccount`: `try engine.link(to: account.userID, importing: true)`. Leave the
     other `link(to:)` call (no active words, no popup) unchanged.

5. `Remember/Services/UITestSupport/UITestSyncRemote.swift`
   - New `UITestSyncState.deletedPairOnServer`. Its doc says: "the account deleted pl ← ru: a
     workspace tombstone at `WorkspaceID.legacy` and one LIVE cloud word left under it (as
     `WorkspaceCatalog.delete` leaves it); no link". In `makeRemote`, seed
     `workspaceRecord` with `deletedAt` set to the stamp: the helper hard-codes `deletedAt: nil`
     (~line 543), so add a `deletedAt: Date? = nil` parameter. Seed one live `wordRecord` for
     `cloudWordIDs[0]` («most»); `wordRecord` already defaults `workspaceID: .legacy`, no extra
     argument. Both `makeRemote` and `seedState` switch exhaustively, so add the case to BOTH:
     `seedState` puts it in the `.empty…` no-op group.

6. `RememberUITests/E2ETestCase.swift` (~lines 17-19)
   - Add `deletedPairOnServer` to the `SyncState` enum (it mirrors `UITestSyncState`), needed by
     `launch(..., sync: .deletedPairOnServer)`.

No view, catalog or string changes. No migration.

## Reuse

The existing import path (`confirmLinkToCurrentAccount` → `link` → `startCycle(.link)`),
`keepSetFolderActive`-style dirtying, `SyncState` decode-with-default pattern, `InMemorySyncRemote`,
`UITestSyncState.workspaceRecord/wordRecord`, `E2ETestCase.launch(_:auth:sync:)`, and the
SyncFlowTests helpers `openAccount`, `tapAlert` and `waitForStatus`.

## Data compatibility

- `sync.v1` without the new key decodes to `[]`, so existing installs behave as before.
- No SwiftData model change. Rows are only kept live or touched in `updatedAt`, never removed.
- Server: one upsert per revived workspace (live row over the tombstone). No other server writes.
  The old pair's words, folders and memberships were never tombstoned by the pair deletion, so
  they reappear on every device once the pair is live (open decision 1 default). Rows tombstoned
  individually earlier stay tombstoned.

## Verification

Unit tests (`RememberTests`):
- `LinkChoiceSafetyTests.testImportRevivesAPairDeletedInTheAccount` (AC-1/2/3/7): set up a local
  pl–ru workspace, a word and the catalog folder (`CatalogFolderID.make`). Seed accountB's server
  with the pl–ru workspace tombstone, a catalog folder tombstone with the same id, one LIVE old
  word under pl–ru, and one tombstoned old word. Run `accountDidChange(accountBAuth)` →
  `confirmLinkToCurrentAccount()` → `waitForSynced`. Assert: the local workspace is live; the
  guest word and the live old word are both active locally; the tombstoned old word is not active;
  the server workspace has `deletedAt == nil`; the server catalog folder is live; the guest word is
  on the server; the old server words are unchanged.
- `LinkChoiceSafetyTests.testImportDoesNotReviveAPairAlreadyDeletedLocally` (AC-5): the local pl–ru
  is a tombstone at import (plus a live de–ru with a word, so the popup shows), and the server has
  a pl–ru tombstone. After import, local pl–ru stays deleted, and no pushed workspace batch has pl–ru with `deletedAt == nil`.
- Same file, sentinel case (scope decision): local pl–ru was linked to accountA (sentinel after
  link). Import into accountB, which has the pl–ru tombstone. The pair is NOT revived: it follows the normal rule and stays deleted.
- `SyncStoreTests.testRemoteTombstoneStillWinsOverConcurrentEditWithoutImport` (AC-4): link via the
  no-popup path or a pre-seeded `SyncState` linked to the account, with a dirty live workspace and
  a newer remote tombstone. After one cycle, the local workspace is soft-deleted.
- `LinkChoiceSafetyTests` (AC-9): extend an existing no-popup test (no active local words →
  `engine.link(to:)` at SyncStore.swift:145), or add `testLinkWithoutPopupRecordsNoImportedWorkspaces`:
  right after `accountDidChange`, assert `state.load()?.importedWorkspaceIDs` is empty.
- `SyncStoreTests.testImportExceptionEndsAfterFirstSuccessfulCycle` (AC-6): after the import cycle,
  `state.load().importedWorkspaceIDs` is empty. Put a newer tombstone on the server, run a cycle,
  and check that the workspace is soft-deleted.
- `SyncStateRepositoryTests`: old JSON without the key decodes to `[]`.
- Update existing callers and tests of `prepareLink()` or `link(to:)` if their signatures break.

E2E (`RememberUITests/SyncFlowTests`, shard that already holds SyncFlowTests):
- `testImportKeepsPairDeletedInAccount`: `launch(.basicVocabulary, auth: .signedOut, sync: .deletedPairOnServer)`,
  `openAccount()`, tap `signIn.google`, then tap the alert «Импортировать 5 слов». In
  `waitForDictionary()`, assert «дом» exists (a local word, so the pair is visible) and
  the import alert closes the Account sheet, so call `openAccount()` again, then
  `waitForStatus(containing: "Синхронизировано")` (as `testOtherLinkedAccountAsksBeforeImporting` does). Then assert that
  «мост» (the old live cloud word of the deleted pair) also appears. Use only `defaultTimeout` waits and no sleeps. The
  server side is covered by the unit tests, not E2E.
- Run locally: `-scheme RememberE2E -only-testing:RememberUITests/SyncFlowTests` on one iOS 26 simulator.

Build and checks:
- `xcodegen generate` is not needed (no new files). Build the `Remember` scheme with zero warnings,
  then run `scripts/check-localization.sh` (no new strings expected), `RememberUnitTests` and the
  SyncFlowTests E2E run above.
- PR label: shared Services/Stores code → no `e2e:` label (all shards), per AGENTS.md.

Manual checks (device, real Supabase): delete pl–ru in an account on device A. On device B, as a
guest, create pl–ru with words, sign in and import. Check that the words are visible on B, the pair
is back on A after a sync, and the old pair's words (never individually deleted) are back on both
devices next to the imported ones; words deleted one by one before stay deleted.

## Risks

- The revived pair keeps the account's old settings only where the local row has none. Pushing the
  local row overwrites the server's `sortOrder`, `dailyMinutes` and `catalogTopicIDs` for that pair
  with the local values. This is intended (the user chose the local data), but it is visible.
- If the first cycle never succeeds (for example, the user signs out), the set stays in `SyncState`
  until the next link replaces the state. That is harmless: only those ids, and only against a remote tombstone.
- A tombstone written on another device between the import and the first successful cycle is also
  overridden (same id, same window). Accepted as the cost of the one-cycle window.
- Catalog folders rely on the existing `keepSetFolderActive` path. If that path changes, the new unit test catches it.
- The old pair's live words return and may duplicate imported guest words (same term, different
  ids). The existing duplicate handling is not extended here.
- Duplicate local workspace rows with one id: the guard looks for any live row, but `switch` still
  acts on `byID`'s first row. Known limit, noted in code as
  `// shortcut: with duplicate rows per id only the live one is kept; dedupe rows if duplicates appear in practice`.

## Decisions

1. The old pair's live server words and folders come back with the revived pair. Accepted; no
   extra server writes, no tombstoning of old rows.
2. Scope: the exception covers only guest data (never-synced live pairs). A pair previously linked
   to another account (sentinel) is NOT covered and follows the normal rule.

## Approval

Approved by user (2026-12-13, "approved by user"), with decisions 1 and 2 above.
