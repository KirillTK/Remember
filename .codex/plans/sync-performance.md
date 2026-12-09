# Sync performance: no UI lags caused by sync

Branch `fix/sync-performance` (worktree `my-dictionary-sync-perf`), base 3c9477f.

## Goal

Remove main-thread hitches caused by sync (device logs 2026-12-08: a full cycle about 8 s after every
listening answer; lags on app open, scroll and practice). Practice defers sync until the session ends,
SwiftData sync work leaves the main actor, sync steps stop fetching whole tables, and `sync.completed`
logs the cycle duration.

## Constraints (user, verbatim)

- "Practice defers sync: while a practice/game/guided session is active, local changes only mark sync as pending (no debounce cycle). One cycle runs when the session ends (finish or exit) — and still on background via syncBeforeLeaving, so nothing is lost if the app is killed mid-session. Outside sessions keep the current debounce."
- "Move all SwiftData sync work off the main actor: SwiftDataSyncStore becomes a @ModelActor (own background ModelContext on the same container). SyncEngine awaits it; only the post-cycle store reloads (workspaces/folders/studyHistory load) stay on main, and only when the report says something changed."
- "Stop fetching all rows per step: fetch only what a step needs: FetchDescriptor with #Predicate by uuid set for applied remote rows (apply*), and by dirty state for pending* rows; if "dirty" is a computed property that #Predicate cannot express, propose the smallest stored-field solution (optional/defaulted, backfilled, no rename/remove — Invariants) or justify fetching once per cycle and reusing the result; decide in the plan; build knownIDs once per cycle, not per push step."
- "Add `durationMs` (Int) to the sync.completed log event (AppLog rules: Int only)."
- "Keep the cycle order, cursors, held IDs, link/generation guards and cancellation semantics unchanged. No UI changes."
- "SwiftData models are not Sendable — values crossing the actor boundary must be Sendable DTOs (existing PendingRow/Validated* types). Main-context views must see background saves."
- AGENTS.md invariants: never lose words, soft delete only, Supabase only in Backend/, logging Int/Bool/ASCII only.

## Acceptance criteria

- AC-1 While a session (Flashcards, Quiz, Listening, a game, the guided Today session) is on screen,
  `localDataChanged()` starts no cycle and no debounce timer and is remembered as pending;
  `sceneDidBecomeActive()` starts nothing (background already flushed). Begin/end are idempotent per session token.
- AC-1b A sync step never marks clean or overwrites a row the user edited after the step read it; the
  edit stays and stays dirty.
- AC-2 When the last session screen disappears and a change is pending, exactly one cycle starts
  immediately (trigger `session_end`). With no pending change, none starts.
- AC-3 `syncBeforeLeaving()` (background, sign-out) still runs a cycle mid-session and pushes the
  session's changes; afterwards the pending flag is cleared (no redundant cycle at session end unless
  new changes arrived).
- AC-4 Outside sessions, debounce, foreground throttle, manual sync, follow-up and cancellation behave
  exactly as today (existing SyncStoreTests green unchanged).
- AC-5 No SwiftData fetch/save of the sync cycle runs on the main thread (except `prepareLink`, see
  Open decision 2); Instruments Hangs shows no `SwiftDataSyncStore` frames on main.
- AC-6 `apply*` with an empty page performs no fetch and no save. `applyWords`/`applyMemberships`
  and `markPushed(.words/.memberships/.reviewLogs)` fetch rows by id set; `pending*` fetch only rows
  that may be dirty. Results equal today's for dirty, clean, excluded (held), rejected, deleted and
  sentinel rows.
- AC-7 `knownIDs` is built once for the whole push phase (not in each of pendingFolders/Words/Memberships);
  `WordIdentityBackfill` runs once per cycle, before that build.
- AC-8 `sync.completed` carries `duration_ms` (Int, wall time of `engine.run`).
- AC-9 After a background save, @Query lists and reloaded stores show pulled rows as today.

## Changes by file

### Services

1. `Remember/Services/Sync/SwiftDataSyncStore.swift`
   - Step 0 (compile spike): change `@MainActor final class` → `actor SwiftDataSyncStore` (plain actor;
     decided over `@ModelActor`, whose synthesized init clashes with the `now` property and whose own
     context would be unused). Build once before any other change to surface isolation errors.
     Init unchanged: `init(container:now:)`.
   - Keep `makeContext()` creating a fresh `ModelContext(container)` (autosave off) per method. Never
     share one long-lived context: cached objects with stale `updatedAt` would let `markPushed` stamp a
     newer user edit clean.
   - `static let relinkSentinel`, `static func reason(for:)`, private static key helpers stay static
     (nonisolated, still callable from SyncEngine on main). `static var adoptionIndexBuilds` stays (test
     counter; Swift 5.9 minimal checking).
   - `prepareLink()` → `nonisolated func prepareLink() throws` (uses only `container`, a Sendable
     `let`, plus static helpers). Mark `makeContext()` and `save(_:)` `nonisolated` too (they only use
     `container` and the passed context), so prepareLink compiles without hopping. It keeps running synchronously on the caller (main) so `SyncEngine.link`
     and `SyncStore.accountDidChange` stay synchronous (Open decision 2).
   - Concurrency safeguard (critic finding 1). Today every step runs on main, so no user save can land
     between a step's fetch and its save. On the actor it can. Rules:
     (a) no `await` between fetch and `save` in any method (all methods are synchronous; keep it so);
     (b) Step 1, before writing any safeguard: write `testConflictingSaveBehaviour` (below). It decides:
       - If the actor's save throws the merge conflict (`NSCocoaErrorDomain` 133020): no re-check, no
         extra fetches. In `save(_:)`, after `context.rollback()`, map that error to `CancellationError()`
         so `SyncStore` ends the cycle quietly (never `fail()`); the user's edit stays dirty and the
         next trigger retries.
       - If the actor's values silently win: add `editedMeanwhile` in `markPushed` and the `apply*`
         methods: remember each touched row's `lastModifiedAt`, re-read those rows by id in a second
         fresh context just before `save`, and throw `CancellationError()` without saving if any differ.
     Test hook (both branches): `var beforeSaveForTesting: (@Sendable () -> Void)?` on the actor (nil in
     the app), called right before save; the test writes the edit through a separate
     `ModelContext(container)` (not `mainContext`) and saves it.
   - Dirty prefilter (decision for Goal 3): `isSyncDirty` = `serverUpdatedAt != (updatedAt ?? createdAt)`,
     not expressible exactly because of `??` over two columns. No new stored field. Use a superset
     predicate per model and keep the exact in-memory check:
     `#Predicate<M> { $0.serverUpdatedAt == nil || $0.updatedAt == nil || $0.serverUpdatedAt != $0.updatedAt }`
     then `.filter { $0.isSyncDirty && … }` as today. Explicit nil branches avoid SQL NULL comparison
     semantics. A clean row always has `serverUpdatedAt == updatedAt` (both set by `stamp`/`markSynced`),
     so clean rows are never loaded. Apply to `pendingWorkspaces`, `pendingFolders`, `pendingWords`,
     `pendingMemberships`, `pendingStudyDays`. One private generic helper is not needed; write the
     predicate inline in each (5 lines total).
   - `pendingWords(ownerID:now:excluding:known:)`: new last parameter `known: KnownRemoteIDs? = nil`;
     `nil` keeps today's behaviour (backfill + `knownIDs()`) so existing tests compile unchanged; when
     passed, skip the backfill and the build. Same `known:` parameter for `pendingFolders` and
     `pendingMemberships`.
   - New `func pushPreparation() throws -> KnownRemoteIDs` (user narrowing):
     - Backfill: `fetchCount(FetchDescriptor<Word>(predicate: #Predicate { $0.uuid == nil }))`; only if
       > 0 run `WordIdentityBackfill.assignMissing(in: makeContext(), rollbackOnFailure: true)`.
       Duplicate-uuid repair is not done per cycle; it stays at launch
       (`SwiftDataRepositories.swift:150`, `assignMissing(in: container.mainContext, …)` from app setup).
     - Known ids without a full Word fetch: `workspaceIDs` and `folders` from full Workspace/WordFolder
       fetches (small tables; word validation needs only `workspaceIDs`, folder validation the workspaces).
       `words` holds only uuids referenced by dirty memberships: collect `wordID`s of the dirty-candidate
       memberships (same prefilter + `isSyncDirty`), then fetch Words with
       `#Predicate<Word> { ids.contains($0.uuid) }` (`ids: [UUID?]`) in chunks of ≤ 500 ids.
     - The full `knownIDs()` stays only on the pull path (before pullFolders/pullWords/pullMemberships:
       remote memberships may reference any local word) and as the `known: nil` default of `pending*`
       used by existing tests.
   - `pendingMemberships`: fetch dirty-candidate memberships first (prefilter above + exact filter on
     `isSyncDirty` and `blocked`); if empty return an empty batch before any Word/WordFolder fetch.
     Otherwise build `syncedWords`/`syncedFolders` only for the referenced ids: Words by
     `ids.contains($0.uuid)` (`[UUID?]`, chunks ≤ 500) and WordFolders by `ids.contains($0.id)`, keeping
     the `!isUnsynced(serverUpdatedAt)` check in memory. No full fetches.
   - `apply*`: add `guard !rows.isEmpty else { return SyncApplyResult() }` at the top of
     `applyWorkspaces`, `applyFolders`, `applyWords`, `applyMemberships`, `applyStudyDays`.
   - `applyWords`: replace the full `Word` fetch with two fetches merged by `persistentModelID`:
     (a) rows whose uuid is in `let ids: [UUID?] = rows.map { $0.id }`:
     `#Predicate<Word> { ids.contains($0.uuid) }` (a page is at most 500 ids and a push batch 200,
     under SQLite's 999-variable limit);
     (b) adoption candidates: `#Predicate<Word> { $0.deletedAt == nil && ($0.serverUpdatedAt == nil || $0.serverUpdatedAt == sentinel) }`
     with `let sentinel = Self.relinkSentinel` captured. Build `byID` from (a)+(b) and `adoptable` from
     (b) exactly as today (same `isActive && isUnsynced` check in memory). Workspaces fetch stays (tiny).
     Lazy membership fetch stays.
   - `applyMemberships`: fetch by `let ids = Set(rows.map(\.id))`, `#Predicate<FolderMembership> { ids.contains($0.id) }`.
   - `applyWorkspaces`, `applyFolders`, `applyStudyDays`, `mergeStudyDayEcho`: keep full fetch (tables of
     tens to a few hundred rows; folder adoption needs all unsynced folders anyway). Early return only.
   - `markPushed`: `.words` fetch by ack ids (same `[UUID?]` predicate), `.memberships` and
     `.reviewLogs` by `ids.contains($0.id)`; `.folders`, `.workspaces`, `.studyDays` unchanged.
     ReviewLogEntry is the fastest-growing table, so its full fetch must go.
   - Predicate fallback (only if a unit test shows the `[UUID?]` predicate fails at runtime on the iOS 26
     simulator): `#Predicate<Word> { word in word.uuid.flatMap { ids.contains($0) } ?? false }` with a `Set<UUID>`.
     If both fail, keep a single full Word fetch in that method and record it in Risks of the PR; do not
     add a stored field.

2. `Remember/Services/Data/WordIdentityBackfill.swift`, `Remember/Services/Practice/ScheduleNormalizer.swift`,
   `Remember/Services/Practice/FSRSMigration.swift`: remove `@MainActor` (pure static functions over a
   passed context/values plus an `os.Logger`, which is Sendable). Main callers are unaffected. If the
   compiler flags another `@MainActor` helper called from the actor, remove its annotation only if it is a
   pure static helper; otherwise stop and report.

3. `Remember/Services/Sync/SyncEngine.swift` (stays `@MainActor`: it only awaits network and the actor,
   validates DTOs, and owns main-side callbacks)
   - Every `local.` call becomes `try await local.…` (apply*, knownIDs, pending*, markPushed,
     mergeStudyDayEcho inside the studyDays `send` closure). `link(to:)` stays sync (`prepareLink` is
     nonisolated).
   - In `run`, after `pullStudyDays` and before `pushWorkspaces`: `let known = try await local.pushPreparation()`;
     pass `known` to `pushFolders`, `pushWords`, `pushMemberships` and on to `pending*(…, known: known)`.
     Order of steps, cursors, `persist` guards, `hold`, `rejected` and cancellation checks unchanged.
     Rationale: pushes never add or rekey local ids (`markPushed` only stamps), so one build is valid for
     the whole push phase.
   - Pull-side `knownIDs()` calls (before pullFolders/pullWords/pullMemberships) stay: each needs the ids
     the previous pull inserted or adopted. They now run on the actor.

4. `Remember/Services/Logging/AppLog.swift`: add `case durationMs = "duration_ms"` to `LogKey`.

### Stores

5. `Remember/Stores/SyncStore.swift`
   - `Trigger`: add `case sessionEnd = "session_end"`.
   - State: `@ObservationIgnored private var activeSessions: Set<UUID> = []`, `@ObservationIgnored private var changedDuringSession = false`.
   - `func sessionDidBegin(_ token: UUID)`: `activeSessions.insert(token)` (idempotent); if `debounceTask != nil` cancel it, set it nil and
     set `changedDuringSession = true` (a change from just before the session is deferred, not lost).
   - `func sessionDidEnd(_ token: UUID)`: `guard activeSessions.remove(token) != nil else { return }`; if `activeSessions.isEmpty && changedDuringSession`
     then `changedDuringSession = false; startCycle(.sessionEnd)`.
   - `localDataChanged()`: after `guard canRun`, `if !activeSessions.isEmpty { return }`.
   - `syncBeforeLeaving()`: set `changedDuringSession = false` only right before `startCycle(.leaving)`,
     after the cancellation/`canRun` guard (a cancelled wait keeps the flag, so session end still syncs).
   - `cancelRunning()`: also `changedDuringSession = false` (account change / deletion; the session count
     is left alone because the screens are still on screen).
   - `sceneDidBecomeActive`: `if !activeSessions.isEmpty { changedDuringSession = true; return }` after
     `guard canRun` (foreground mid-session defers to session end, decided per critic). `syncNow` unchanged.
   - `runOnce`: `let started = ContinuousClock.now` before `engine.run`; pass
     `durationMs: Int((ContinuousClock.now - started) / .milliseconds(1))` to `succeeded`, which adds
     `.durationMs: .int(durationMs)` to the existing `syncCompleted` properties. Reload logic already runs
     only on changed flags; keep it.

### Views (wiring only, no visual change)

6. New `Remember/Views/Components/SyncSessionModifier.swift`:
   `extension View { func defersSync() -> some View }` backed by a `ViewModifier` with
   `@Environment(SyncStore.self) private var sync: SyncStore?` (optional: previews without the store do
   not crash), `@State private var token = UUID()` and
   `.onAppear { sync?.sessionDidBegin(token) }.onDisappear { sync?.sessionDidEnd(token) }`
   (a repeated onAppear without onDisappear cannot leak a session).
   Run `xcodegen generate`.
7. Apply `.defersSync()` to the root body of: `Views/Practice/FlashcardsView.swift`, `QuizView.swift`,
   `ListeningPracticeView.swift`, `TodaySessionView.swift`, `Views/Games/GameScreen.swift`.
   Nesting (TodaySessionView hosting Flashcards/Quiz/Listening) is handled by the counter; marking
   TodaySessionView itself keeps the count above zero while stages swap.

### Docs

8. `docs/architecture.md`, `## Sync` section: two sentences: sessions defer change-triggered cycles to
   session end (background still flushes); `SwiftDataSyncStore` is an actor with a fresh context
   per step, dirty rows prefetched by predicate, push-phase known ids built once.

## Reuse

- `LocalChangeSignal` → `SyncStore.localDataChanged` path unchanged; stores keep calling `notify()`.
- `startCycle`/`runLoop` follow-up and generation logic for the session-end cycle.
- Existing DTOs cross the actor boundary: `ValidatedRemote*`, `PendingBatch`/`PendingRow`, `RemoteAck`,
  `SyncApplyResult`, `KnownRemoteIDs` (all Sendable). No model objects leave the actor.
- `WordIdentityBackfill.assignMissing`, `isSyncDirty`, `isUnsynced`, `RemoteMergePolicy` unchanged.
- Main-context visibility: the store already saves through separate `ModelContext`s on the same
  container; SwiftData merges those saves into `mainContext` and @Query refreshes. What changes is
  more than the thread: steps now interleave with main-context saves, hence the safeguard in Changes 1. Store reloads (`workspaces.load`, `folders.load`, `studyHistory.reload`) still run on main
  after `engine.run` returns, i.e. after the actor's save completed.

## Data compatibility

- No schema change, no new stored field, no migration. Dirty semantics unchanged (exact in-memory check
  after the superset predicate).
- No row is newly deleted; the membership duplicate delete in `rekey` is unchanged.
- `SyncState` (`sync.v1` defaults) untouched; cursors and held ids unchanged.

## Verification

Unit tests (RememberUnitTests):
- `SyncStoreTests` (existing helpers, 20 ms debounce, spy engine/remote):
  - `testChangesDuringASessionStartNoCycleAndOneRunsAtItsEnd`: begin session, 3× `localDataChanged`,
    wait > 5× debounce, assert 0 cycles; `sessionDidEnd`, await, assert exactly 1 cycle, logged trigger
    `session_end`.
  - `testNestedSessionsSyncOnlyAfterTheLast`: tokens A,B begin, change, end A → 0 cycles; end B → 1.
  - `testRepeatedBeginWithOneTokenNeedsOneEnd`: begin A twice, change, end A once → exactly one
    `session_end` cycle; a second end A → nothing.
  - `testForegroundDuringASessionStartsNothing`: begin, `sceneDidBecomeActive` → 0 cycles; end with no change → 0.
  - `testCancelledLeavingWaitStillSyncsAtSessionEnd`: begin, change, start a cycle, call
    `syncBeforeLeaving` in a task and cancel it while it waits → no leaving cycle; end → 1 cycle.
  - `testSessionWithoutChangesStartsNoCycleAtItsEnd`.
  - `testPendingDebounceIsDeferredWhenASessionBegins`: change, immediately begin session, wait → 0; end → 1.
  - `testSyncBeforeLeavingFlushesMidSessionAndClearsPending`: begin, change, `await syncBeforeLeaving()`
    → 1 cycle with pushes; `sessionDidEnd` → no further cycle.
  - `testSyncCompletedLogsDurationMs`: logged properties contain `duration_ms` as `.int(>= 0)`.
- `SwiftDataSyncStoreTests` (calls become `await`/`try await`; test classes or methods `@MainActor` stay
  as they are):
  - `testPendingPredicatesMatchTheFullScan`: fixture with dirty, clean, sentinel, never-synced
    (`serverUpdatedAt == nil`), `updatedAt == nil` (legacy), soft-deleted dirty, held-excluded, rejected
    membership rows for every kind; assert the ids of `pending*` equal ids from a full fetch filtered with
    `isSyncDirty && !excluded` (computed in the test on a main context).
  - `testEmptyApplyPagesDoNotFetchOrSave`: `adoptionIndexBuilds` unchanged after `applyWords([])`; and no
    `didSave` notification for empty pages of each kind.
  - `testApplyWordsFindsLocalRowsByIDAndAdoptsUnsynced`: update by uuid, adoption of an unsynced pair,
    sentinel adoption, deleted local word not adopted, unrelated clean words untouched.
  - `testMarkPushedByIDStampsOnlyMatchingSnapshots` for words, memberships, review logs.
  - `testPendingMembershipsWithoutDirtyRowsSkipWordAndFolderLoads` (empty batch; behaviour check only).
  - `testPushPreparationMatchesFullKnownIDsForPushedRows`: fixture with dirty/clean memberships, synced,
    unsynced, sentinel and deleted words and folders, a dirty word in an unknown workspace; assert
    `pendingFolders/Words/Memberships(…, known: pushPreparation())` return the same rows and invalid
    counts as with `known: nil` (old full scan).
  - `testPendingMembershipsByIDsMatchesFullScan`: same fixture plus held/rejected ids; synced-word and
    synced-folder gating equal to the old full-fetch result; more than 500 referenced words to cover
    chunking.
  - `testBackfillRunsOnlyWhenAWordLacksAUUID`: no nil uuid → no save (no `didSave`); one nil uuid →
    it gets a uuid and is pushed.
  - `testConflictingSaveBehaviour` (written first, Changes 1 (b)): pins whether the conflicting save
    throws 133020 or the actor's values win on iOS 26.
  - `testEditDuringMarkPushedStaysDirty` and `testEditDuringApplyWordsIsNotOverwritten`: via
    `beforeSaveForTesting`, edit the word through a separate `ModelContext(container)` and save; assert
    the step throws `CancellationError`, the word keeps the user's value and `isSyncDirty`.
  - `testBackgroundSaveIsVisibleInTheMainContext`: apply a pulled word, then a fetch on
    `container.mainContext` returns it.
- `SyncEngineTests`: add `testKnownIDsBuiltOncePerPushPhase` only if a counter is cheap to read; otherwise
  covered by the existing push tests (pending-with-known path). Existing SyncEngine, SyncStore,
  StudyDaySync, ReviewLogSync, WorkspaceScoping, CatalogSyncAndWorkspace suites stay green (mechanical
  `await` additions only).
- Commands: `xcodegen generate`; Remember build zero warnings; `scripts/check-localization.sh`
  (no new strings expected); `xcodebuild … -scheme RememberUnitTests -parallel-testing-enabled NO … test`.

E2E: no user-visible flow changes. Run locally only `RememberUITests/SyncFlowTests`. No new fixtures. PR gets no `e2e:` label (Stores/ and
Services/ changed → all shards in CI).

Manual (iPhone 13 Pro, ~250 words, signed in): Listening session of 10 answers → no sync between
answers (logs: one `sync.completed trigger=session_end` after exit); background mid-session → one
`leaving` cycle, kill app, relaunch → answers are on the server; foreground and fast scroll on Today
during a cycle → no hitches; Instruments Hangs + Time Profiler: no SwiftData sync frames on the main
thread; `duration_ms` present in `app_logs`.

## Risks

- `#Predicate` over optional `uuid` (`[UUID?].contains`) and two-column optional comparison may fail at
  runtime on some OS versions; covered by tests and the fallback in Changes 1.
- iOS 17.x had bugs where @Query did not refresh after saves from a background context; the app already
  saves from non-main contexts, iOS 17.5 is no longer a test target (user decision). Manual check on device.
- A session screen that never fires `onDisappear` (app killed) leaves pending changes to the next
  launch's foreground/account cycle; background flush covers the normal path.
- Interleaving (only in the values-win branch): a user edit committed in the gap between
  `editedMeanwhile` and `save` can still be overwritten; outside sessions only (sessions defer all cycles).
  Accepted residual risk; same class of race the server merge already tolerates (last write wins).
- A cancelled step (edit detected) ends the cycle quietly; repeated edits during cycles only delay sync.
- `prepareLink` stays on main: one full pass over all tables at sign-in or re-link. A cancelled actor
  step may still be finishing its save while `prepareLink` runs; its writes are either before (then reset
  by prepareLink) or after (then `persist` already refused the stale link, and stamped rows only get a
  server time that the next cycle's merge corrects). Accepted; making `link` await the actor is the
  upgrade if tests show wrong link state.
- Removing `@MainActor` from three helpers: if one touches main-only state, the compiler will say so.

## Decisions

1. Plain `actor`, not `@ModelActor` (reviewer).
2. `prepareLink` stays synchronous on main (`nonisolated`).
3. Foreground during a session starts nothing (critic).
4. Session-end cycle runs immediately, no debounce.
5. Trigger name `session_end`.
6. Push-path known ids: no full Word fetch; only uuids referenced by dirty memberships (user).
7. `pendingMemberships` gating fetches only referenced words/folders (user).
8. Sync backfill only when `fetchCount(uuid == nil) > 0`; duplicate repair stays at launch (user).

## Approval

2026-12-08, approved by user.
