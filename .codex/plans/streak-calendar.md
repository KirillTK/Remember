# Monthly streak calendar (MVP task 3)

Tracker: [feedback-todo.md](feedback-todo.md) item 3 (it already links this plan and the mockup).
Approved design: [streak-calendar/mockups.html](streak-calendar/mockups.html), direction A (2026-12-05).
Branch: `feature/streak-calendar` from `main` (base 1be45c6).

## Goal

Keep a per-day study history (local date, plan done, new / reviewed words, finished games),
written at the same moment and from the same events as the streak. Sync it offline-first
through Supabase so it survives a reinstall. Backfill past days from the local FSRS review log
without inventing "plan done". Show it in Account as a month calendar under two streak cards.

## Constraints (user, verbatim)

> - Сейчас есть только счётчики серии (AchievementLedger: current/longest/last day) и сегодняшний DailyActivity, истории по дням нет. Добавь запись по дням (дата, план выполнен, счётчики: новые/повторённые слова, игры), которую пишет DailyStudyStore/AchievementLedger в момент, когда засчитывается план или серия. Источник правды один — тот же, что у серии (включая зачёт игр).
> - Синхронизация через Supabase, offline-first, чтобы при переустановке история сохранялась: новая миграция + RLS `(select auth.uid()) = user_id` с WITH CHECK, тест с откатом в supabase/tests, валидация в Backend/RemoteRecords.swift, soft-delete, без hard delete; delete-account должен удалять и эти строки.
> - Восстановление прошлых дней из review logs (FSRS review log): отмечаем дни, когда учился, без выдуманного «план выполнен», если это нельзя доказать. Повторный запуск ничего не дублирует.
> - UI: календарь в Account по одобренному дизайну; вся логика в Stores/Services.
> - Строки на en + ru (все формы множественного числа), в логах AppLog нет пользовательских данных.
> - Unit-тесты: границы дня и часовой пояс, полночь, восстановление, слияние при синхронизации, совпадение с серией. E2E на UITEST_FIXTURE-фикстуре с историей (месяц с отмеченными днями, пустое состояние).
> - Ветка feature/streak-calendar от main, план в .codex/plans/streak-calendar.md, ссылку на него добавь в трекер. После мержа примени миграцию и запусти advisors.

AGENTS.md invariants apply (optional/defaulted SwiftData properties, soft delete, only Backend/
imports Supabase, AppLog Int/Bool/ASCII only, en+ru catalogs, scheduling untouched).

## Acceptance criteria

- AC-1 Every event that advances the streak (`AchievementEvent.answer`, `.gameFinished`, i.e.
  exactly the events where `AchievementLedger.updateStreak` runs) upserts today's `StudyDay`
  (local date) as studied; `.gameFinished` also increments `gamesFinished`. `.quizFinished` writes nothing.
- AC-2 `newWords` / `reviewedWords` of today's row equal the day's `DailyActivity` counts
  (introduced words; distinct answered words minus introduced) at the moment of the event; counters never decrease.
- AC-3 On each streak event, if today's plan is done (`DayStatus.progress.isDone` for the active
  workspace, the same condition that shows "Completed" on Today, evaluated with the event's own `now`)
  the row gets `planDone = true`; it is never set back to false. An answer at 23:59:59 that finishes
  the plan marks day N only; nothing is written for N+1.
- AC-4 In a fixed time zone, for days recorded after this change, the trailing run of consecutive studied days ending
  at `ledger.lastStudyDay` equals `ledger.currentStreakDays` (unit-tested "matches the streak").
- AC-5 Day = the device calendar's local date at event time (`yyyy-MM-dd`); 23:59:59 and 00:00:00
  are different days; DST days and a time-zone change are handled by `Calendar`, a stored day is never re-keyed.
- AC-6 Backfill: on first launch after the update, days with local `ReviewLogEntry` rows become
  studied days with counts, `planDone = false`; running it again changes nothing (no duplicate
  rows, no dirty rows, no extra pushes). Existing rows are merged (max / OR), never overwritten downward.
- AC-7 Signed-in: rows sync to `public.study_days` (pull + push in each cycle); after a reinstall and sign-in the
  calendar shows the same days. Merge is field-wise on both client and server: `plan_done` OR, counters max.
- AC-8 Server: new migration, RLS `(select auth.uid()) = user_id` (USING + WITH CHECK), no anon
  grants, no DELETE grant, soft delete via `deleted_at`, `on delete cascade` from `auth.users`, so
  delete-account removes the rows; rolled-back tests in `supabase/tests`.
- AC-9 Pulled rows are validated in `Backend/RemoteRecords.swift` (owner, date format/range,
  counter ranges, timestamps); invalid rows are skipped and counted, never applied.
- AC-10 Account shows a "Streak" section above "Study plan": current / best streak cards from the
  ledger (best is `max(longest, current)` display-wise) and the month card per Design spec, in light and dark.
- AC-11 Month navigation: ‹ › buttons (44 pt) and horizontal swipe; › disabled on the current month;
  ‹ disabled on the first month with data (and in the empty state).
- AC-12 Past months show "Plan done N of M days" (en + ru plural forms); empty state shows the grid
  plus "Finish today's plan to mark the day here.".
- AC-13 At accessibility text sizes the stat cards stack and the grid becomes a list of marked days;
  each day cell has a VoiceOver label ("4 December, plan done" / "…, studied" / "…, today").
- AC-14 After a reinstall (empty ledger) and a pull, the ledger is reconciled upward from history
  (current and longest streak never lower than the history's runs); resulting achievement unlocks are silent.
- AC-15 No new AppLog value carries dates or user text: only Int counts / Bool.

## Design spec

Source of truth: mockup direction A. Tokens only (DESIGN.md / Theme.swift); no new tokens.

Placement: `AccountView` scroll content, new `StreakSection` view placed directly before
`studyPlanSection` in both the signed-in and signed-out layouts. Visible always (also without a
workspace). Section header "Streak" styled like the "Study plan" header (same font/case/tracking).

Stat cards (`HStack`, spacing `AppSpacing.s`; `VStack` when `dynamicTypeSize.isAccessibilitySize`):
- Card: `cardBackground`, `AppRadius` card radius, `appCardEdge` hairline, padding `AppSpacing.m`.
- Number: `.title.weight(.bold).monospacedDigit()`, `appInk`; label `.footnote`, `subtleText`.
- Current: number = `achievements.currentStreak()`, label "days in a row" (plural; 0 → "days now" per mockup:
  use the plural key `%lld days in a row` for all n; Open decision D4 keeps mockup's zero wording).
- Best: number = `max(ledger.longestStreakDays, current)`, label "best streak".
- Each card is one accessibility element: "Current streak: 4 days" / "Best streak: 12 days" (plural).
- Identifiers: `streakCurrentCard`, `streakBestCard`.

Month card (one card, same card styling):
- Header row: month title (`.headline`, `appInk`, "December 2026" via `Date.FormatStyle` `.month(.wide).year()`
  standalone, capitalized by the locale) + trailing `‹` `›` buttons (SF Symbols `chevron.left` / `chevron.right`,
  `appInk`, disabled = `subtleText` at system disabled opacity), each `frame(minWidth: 44, minHeight: 44)`,
  labels "Previous month" / "Next month", ids `streakPrevMonth`, `streakNextMonth`; title id `streakMonthTitle`.
- Weekday row: `calendar.veryShortStandaloneWeekdaySymbols` rotated by `calendar.firstWeekday`, `.caption2`, `subtleText`, hidden from VoiceOver.
- Grid: plain `Grid` (one `GridRow` per week, 7 cells, spacing `AppSpacing.xxs`), not `LazyVGrid`; blank cells before day 1 and after the last day.
  Cell: square, circle diameter `@ScaledMetric(relativeTo: .body) 32`, number `.subheadline.monospacedDigit()`.
  - plan done: `appAccent` filled circle, number `.bold()` in `appOnAccent`.
  - studied (not plan done): number `appInk` + 5 pt (`@ScaledMetric` 5) `appLearning` dot under the number.
  - none: number `appInk`.
  - today: 2 pt `appAccentStrong` circle stroke around the cell (combines with the states above).
  - future days: number `subtleText` at opacity 0.5; never marked.
  - Cell ids: today's cell is only `streakToday`; every other day is `streakDay-<d>` (d = 1…31). One accessibility element per cell.
- Legend (one line under the grid, `.caption`, `subtleText`, `ViewThatFits` falls back to a VStack):
  filled `appAccent` circle 10 pt + "Plan done"; small `appLearning` dot 5 pt + "Studied";
  `appAccentStrong` 2 pt ring 10 pt + "Today". Hidden from VoiceOver (labels carry state).
- Past month (not current): summary `.footnote`, `subtleText`, "Plan done \(n) of \(m) days" (plural on m),
  id `streakMonthSummary`. Current month: no summary.
- Empty state (no history at all): current month grid with only today's ring, both arrows disabled,
  hint `.footnote` `subtleText` centered "Finish today's plan to mark the day here.", id `streakEmptyHint`, no legend.
- Swipe: `DragGesture(minimumDistance: 20)` on the grid; horizontal translation > 50 pt and
  |dx| > |dy| → previous (right swipe) / next (left swipe), honoring the same enabled rules.
  Buttons are the accessible path; the gesture is an extra. Month change animation:
  `.snappy` crossfade; Reduce Motion → no animation. No haptics.
- Accessibility sizes (`dynamicTypeSize.isAccessibilitySize`): weekday row, grid and legend are
  replaced by a list of marked days of the month, each row "✓ 4 December — plan done" or
  "• 4 December — studied" (symbol hidden from VoiceOver, row label as in AC-13), id `streakDayList`;
  no marked days → the empty/summary line only. Header buttons stay.
- VoiceOver per cell: "\(day-month), plan done" / ", studied" / ", today" (today may combine: "4 December, plan done, today");
  unmarked past day: date only; future: date only. Date text: `Date.FormatStyle().day().month(.wide)`.
- Contrast: all pairs already used in the app (`appOnAccent` on `appAccent`, `appInk`/`subtleText` on `cardBackground`);
  `appLearning` dot is a non-text indicator ≥ 3:1 on card in both modes (B8860B on white 3.2:1; FFD43B on 1F1E1A) — verify in review.

## Data model

New SwiftData model `Remember/Models/StudyDay.swift` (add to `AppSchema.models`; lightweight
additive migration, every property defaulted):

```swift
@Model final class StudyDay {
    var id: UUID = UUID()          // StudyDayID.make(day:) — deterministic, one row per date on every device
    var day: String = ""            // "yyyy-MM-dd", local calendar date at record time
    var planDone: Bool = false
    var newWords: Int = 0
    var reviewedWords: Int = 0
    var gamesFinished: Int = 0
    var createdAt: Date = Date.now
    var updatedAt: Date? = nil
    var deletedAt: Date? = nil
    var serverUpdatedAt: Date? = nil   // same semantics as Workspace (nil never synced, .distantPast re-link)
}
```
Extensions mirror `Workspace`: `isActive`, `lastModifiedAt`, `isSyncDirty`.

- `StudyDayID` in `Services/Data/DeterministicUUID.swift`: new fixed namespace UUID (generate once,
  write it in the file), `UUID.v5(namespace:, name: day)`. Server checks nothing about the id beyond uuid.
- History is account-wide (not per workspace): plan done in the active workspace marks the day.
- `DayKey` (Services/Achievements/StudyHistory.swift): `struct DayKey: Hashable, Comparable { year, month, day }`,
  `init(date:calendar:)` from `calendar.dateComponents`, `string` via integer formatting
  (`%04d-%02d-%02d`, no DateFormatter), `init?(string:)` validating ranges and real dates, `date(in:)`
  = start of that day in the given calendar.
- `StudyDayValues` (pure value: planDone, newWords, reviewedWords, gamesFinished) with
  `merged(with:)` = OR / max / max / max. Used for local recording, backfill and pull merge.

Ledger and DailyActivity storage formats are unchanged.

## Sync / migration

Migration `supabase/migrations/20261205120000_study_days.sql` (header comment with security model, like review_logs):

```sql
create table public.study_days (
    id uuid not null,
    user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
    day date not null constraint study_days_day_plausible check (day >= '2020-01-01'),
    plan_done boolean not null default false,
    new_words integer not null default 0 check (new_words between 0 and 100000),
    reviewed_words integer not null default 0 check (reviewed_words between 0 and 100000),
    games_finished integer not null default 0 check (games_finished between 0 and 10000),
    created_at timestamptz not null,
    updated_at timestamptz not null default now(),
    deleted_at timestamptz,
    primary key (user_id, id),
    constraint study_days_user_day_key unique (user_id, day)
);
```
The upper bound (day ≤ today + 2) is enforced only in the client validator: `current_date` is not allowed in a CHECK.

- Trigger `study_days_set_server_updated_at` (existing `private.set_server_updated_at()`).
- Trigger `study_days_merge` BEFORE UPDATE, function `private.study_days_merge()` (plain plpgsql,
  `security invoker`, `set search_path = ''`): `new.plan_done := old.plan_done or new.plan_done`,
  counters `greatest(old, new)`, `new.created_at := least(old.created_at, new.created_at)`, and pins
  `new.id := old.id`, `new.user_id := old.user_id`, `new.day := old.day`.
  `deleted_at` is taken from `new` (client controls tombstone/revive). This makes concurrent device
  pushes monotonic (no lost "plan done").
- Index `(user_id, updated_at, id)` for the keyset pull.
- RLS enabled; `revoke all ... from anon, authenticated`; table-level `grant select, insert, update on public.study_days
  to authenticated` (like workspaces; the trigger pins id/user_id/day, `updated_at` is server-assigned); policies select (USING), insert (WITH CHECK), update (USING + WITH CHECK), all
  `(select auth.uid()) = user_id`. No delete grant/policy. No SECURITY DEFINER.
- `revoke all on function private.study_days_merge() from public, anon, authenticated;` (trigger functions need no EXECUTE grant).
- Conflict on `(user_id, id)`: the deterministic id makes the unique `(user_id, day)` coincide; a row with a
  different id for the same day is rejected (23505 → `SyncRemoteError.rejected`, skipped and counted).

DB tests:
- New `supabase/tests/study_days.sql` (begin … rollback): two users; A inserts/updates own row as
  `authenticated`; A cannot read or insert/update B's rows (WITH CHECK); anon has no access; delete
  is not permitted; the exact client upsert runs as authenticated:
  `insert … on conflict (user_id, id) do update set id = excluded.id, user_id = excluded.user_id, day = excluded.day,
  plan_done = excluded.plan_done, new_words = excluded.new_words, reviewed_words = excluded.reviewed_words,
  games_finished = excluded.games_finished, created_at = excluded.created_at, deleted_at = excluded.deleted_at
  returning *` succeeds for own rows; the merge trigger keeps `plan_done = true` and max counters when an update sends lower values;
  soft delete via `deleted_at` works; `has_function_privilege('anon'|'authenticated', 'private.study_days_merge()', 'execute')`
  is false (asserted); check constraints reject out-of-range counters and day < 2020.
- `supabase/tests/account_deletion.sql`: add a `study_days` row per user and assert A's rows are gone, B's remain.
- `delete-account` function needs no code change (cascade); update its header comment only if it lists tables (it does not).

Client:
- `Backend/RemoteRecords.swift`: `RemoteStudyDayRecord` (Decodable: id, user_id, day as String, plan_done,
  new_words, reviewed_words, games_finished, created_at, updated_at, deleted_at), `ValidatedRemoteStudyDay`,
  `RemoteRecordValidator.validate(_: RemoteStudyDayRecord, ownerID:, now:)`: foreign owner → `.foreignOwner`;
  `DayKey(string:)` nil or day > today+2 days → `.invalidDate`; id != `StudyDayID.make(day:)` → `.invalidID`;
  counters outside the SQL ranges → `.invalidPlan` (reuse the case; reason "invalid_plan"); dates use the
  existing timestamp plausibility helpers. `RemoteStudyDayUpsert` (every key encoded, `deletedAt` explicit null,
  no `updated_at`), `selectColumns`, decoder helper like `workspaces(from:)`.
- `Services/Sync/SyncRemote.swift`: `fetchStudyDays(ownerID:after:limit:)`, `upsertStudyDays(_:) -> [RemoteStudyDayRecord]` (validated like pulls).
  Implement in `Backend/SupabaseSyncRemote.swift` (table `study_days`, `onConflict: "user_id,id"`), in
  `Services/UITestSupport/UITestSyncRemote.swift` (in-memory, applying the same merge) and the test fake in `RememberTests`.
- `Services/Sync/SyncState.swift`: `studyDaysCursor: SyncCursor?` (decodeIfPresent). Do not bump
  `capabilityVersion` (a nil cursor already pulls everything); `link` clears it with the others.
- `Services/Sync/SwiftDataSyncStore.swift`: `SyncKind.studyDays`; `applyStudyDays(_:)` never uses `RemoteMergePolicy`;
  it always merges values: no local → insert stamped clean (`updatedAt = serverUpdatedAt = remote.updatedAt`);
  local exists → values = local.merged(remote); merged == remote values → stamp clean; otherwise keep dirty
  (`updatedAt = now`) so it pushes. Tombstone: apply remote `deletedAt` only when local is clean; else keep local.
  Push echo (simplest choice): `upsertStudyDays` returns the full merged row (`select(RemoteStudyDayUpsert.selectColumns)`),
  and `markPushed` for `.studyDays` writes the returned values into the local row (merged OR/max) and stamps it clean
  if the local row was not edited since the snapshot. So a push of lower values that the server raises ends local raised and clean.
  `pendingStudyDays(ownerID:now:excluding:)` like `pendingWorkspaces`; `markPushed` case `.studyDays`;
  `prepareLink` resets `serverUpdatedAt` for study days like the other kinds.
- `Services/Sync/SyncEngine.swift`: `pullStudyDays` after `pullMemberships` (no FK dependency), `pushStudyDays` after
  `pushMemberships`, before review logs; same page/batch sizes, rejected/held handling as workspaces;
  `SyncReport.studyDaysChanged`. `persist` copies `studyDaysCursor`. Pulled study days do not call
  `willApplyPulledRows` (no vocabulary change).
- `Stores/SyncStore.swift`: on `report.studyDaysChanged` → `studyHistory.reload()` then
  `achievements.reconcileStreak(with: studyHistory.studiedDays, silently: true)`.
- Local changes: `StudyHistoryStore` calls the shared `LocalChangeSignal.notify()` after a dirtying write (debounced sync).
- Sign-out / account deletion: study days behave like words (kept locally, re-linked on next sign-in).

## Backfill

`StudyHistoryBackfill` (Services/Achievements/StudyHistory.swift), pure:
`static func days(from logs: [(wordID: UUID, reviewedAt: Date, stateBefore: Int)], calendar: Calendar) -> [DayKey: StudyDayValues]`
— groups by `DayKey(date: reviewedAt)`; `newWords` = distinct wordIDs whose first entry that day has `stateBefore == 0`;
`reviewedWords` = remaining distinct wordIDs; `planDone = false`; `gamesFinished = 0` (games do not write review logs).

`StudyHistoryStore.backfillIfNeeded()` at app start (after the container is ready, before the first sync trigger):
skip if UserDefaults `studyHistory.backfill.v1` is true; fetch `ReviewLogEntry` (all workspaces); for each day
merge into the existing row via `StudyDayValues.merged`; create rows only for missing days; a row becomes dirty
only if merged values differ. Save once; set the flag only after a successful save. Then
`achievements.reconcileStreak(..., silently: true)`. Idempotent even without the flag (merge is max/OR, ids are deterministic).
Log `.studyHistoryBackfilled` with `.count: .int(days)` only.

Review logs are never pulled from the server, so a reinstall restores history from `study_days`, not from logs.

## Changes by file

Models / services:
- `Remember/Models/StudyDay.swift` (new) + `Remember/Models/AppSchema.swift` (append `StudyDay.self`).
- `Remember/Services/Data/DeterministicUUID.swift`: `StudyDayID`.
- `Remember/Services/Achievements/StudyHistory.swift` (new): `DayKey`, `StudyDayValues`, `StudyHistoryBackfill`,
  `StreakRuns` (`static func runs(_ days: Set<DayKey>, calendar:) -> (latestRunEnd: DayKey?, latestRun: Int, longest: Int)`).
- `Remember/Services/Achievements/StreakCalendar.swift` (new): pure `StreakCalendarMonth.make(month: DayKey (day 1),
  days: [DayKey: StudyDayValues], today: DayKey, firstDataMonth: DayKey?, calendar:)` → `leadingBlanks`, `cells`
  ([day, state .planDone/.studied/.none, isToday, isFuture]), `isCurrentMonth`, `planDoneCount`, `daysInMonth`,
  `canGoBack`, `canGoForward`, `isEmpty`, `markedDays`. Month stepping helper `shifted(by:)`.
- `Remember/Services/Achievements/AchievementLedger.swift`: `mutating func reconcile(studiedDays: Set<DayKey>, now:, calendar:)` —
  uses `StreakRuns`; raises `longestStreakDays` to the history's longest; if the latest run ends today or yesterday and is
  longer than the current streak (or `lastStudyDay` is nil/older), sets `currentStreakDays` and `lastStudyDay`. Never lowers.
- `Remember/Services/Data/StudyDayRepository.swift` (new): `@MainActor protocol StudyDayRepository { loadAll() throws -> [DayKey: StudyDayValues];
  merge(_ values: [DayKey: StudyDayValues], now: Date) throws -> Int /*rows dirtied*/; reviewLogs() throws -> [(wordID: UUID, reviewedAt: Date, stateBefore: Int)] }`
  (one write path: live recording and backfill both call `merge`) + `SwiftDataStudyDayRepository(container:)`; in-memory fake in tests.
- `Remember/Services/Logging/*`: new event keys `studyHistoryBackfilled`, `studyDayPlanDone` (Bool/Int properties only).
- `Remember/Backend/RemoteRecords.swift`, `Backend/SupabaseSyncRemote.swift`, `Services/Sync/*` — see Sync.

Stores:
- `Remember/Stores/StudyHistoryStore.swift` (new, `@MainActor @Observable`): `days: [DayKey: StudyDayValues]` (active rows),
  `studiedDays: Set<DayKey>`, `firstDataMonth`; single write API
  `recordStudied(now:, counts: DailyStudyStore.DayCounts, planDone: Bool, gameFinished: Bool)` (merges into today's row via
  `repository.merge`; logs `.studyDayPlanDone` when planDone first becomes true); `backfillIfNeeded()` (same `merge`); `reload()`;
  `month(containing:now:) -> StreakCalendarMonth`. Writes are non-throwing for callers (like `AchievementStore.record`):
  errors are logged via `logger.logged`, never block practice. Calendar injected (`.autoupdatingCurrent`).
- `Remember/Stores/DailyStudyStore.swift`: `struct DayCounts { newWords, reviewedWords }` and
  `func todayCounts(now:) -> DayCounts` from `activity` (0/0 if `activity.day` is not today):
  newWords = `introducedIDs.count`, reviewedWords = distinct `answers` wordIDs not in `introducedIDs` (Array.contains, per architecture note).
- `Remember/Stores/AchievementStore.swift`: optional `history: StudyHistoryStore?`, `dayCounts: ((Date) -> DailyStudyStore.DayCounts)?`
  and `planDone: ((Date) -> Bool)?` set at wiring; in `record(_:now:)` for `.answer` and `.gameFinished` call exactly one
  `history?.recordStudied(now: now, counts: dayCounts(now), planDone: planDone(now), gameFinished: event == .gameFinished)`
  with the event's own `now` (also when the ledger did not change, so counters update); `reconcileStreak(with:silently:)` applies `ledger.reconcile`, persists, and if `silently` wraps the
  reconcile and the following `sync(vocabulary:)` in `beginQuietUnlocks()` / `endQuietUnlocks()` (no 10 s window).
  Backfill and SyncStore's pull reconcile both use this.
- `Remember/Stores/SyncStore.swift`: reload + reconcile on `studyDaysChanged`.
- `Remember/RememberApp.swift` (`AppResources`): create `StudyHistoryStore(repository: SwiftDataStudyDayRepository(container:), logger:,
  changeSignal:)`, set `achievements.history`, `achievements.dayCounts = { dailyStudy.todayCounts(now: $0) }` and
  `achievements.planDone = { dailyStudy.dayStatus(workspaces:, catalog:, storedWords: <fetch active words from container>, now: $0).progress.isDone }`,
  inject into SyncStore, `.environment(studyHistory)`, call `backfillIfNeeded()` at startup;
  same in the UI-test resources path.

Views:
- `Remember/Views/Account/StreakSection.swift` (new): stat cards + month card per Design spec; `@State var month: DayKey`;
  reads `StudyHistoryStore` + `AchievementStore`; all state from `StreakCalendarMonth`.
- `Remember/Views/Account/AccountView.swift`: insert `StreakSection()` before `studyPlanSection` in both layouts.
- `Remember/Localizable.xcstrings`: en + ru for "Streak", "best streak", "%lld days in a row" (ru one/few/many/other),
  "Current streak: %lld days" / "Best streak: %lld days" (plurals), "Previous month", "Next month", "Plan done", "Studied",
  "Today" (reuse existing key if present), "Plan done %lld of %lld days" (plural on the second arg; ru one/few/many/other),
  "Finish today's plan to mark the day here.", "%@, plan done", "%@, studied", "%@, today", "%@ — plan done", "%@ — studied".

Test support:
- `Remember/Services/UITestSupport/UITestFixtures.swift`: new fixture `streakHistory` (see E2E); `.empty` stays the empty state.
  New step `seedHistory(studyHistory:achievements:now:)` called in the UI-test `AppResources` path after init: rows via
  `StudyHistoryRepository.merge` then stamped clean (`serverUpdatedAt = updatedAt`; the fixture runs unsigned anyway);
  ledger via a DEBUG-only `AchievementStore.seedLedgerForUITests(_:)` setter (smaller than writing defaults before init, since the
  UI-test resources use injected repositories). Then `studyHistory.reload()`.
- `RememberUITests/StreakCalendarFlowTests.swift` (new), shard: default `dictionary` catch-all.

Docs: `docs/architecture.md` — short "Study history" section (model, write points, merge rule, backfill flag, sync table).

## Reuse

`private.set_server_updated_at()`; `UUID.v5`; `SyncCursor`, `PendingBatch`, `RemoteAck`, validator timestamp helpers and
skip reasons; `LocalChangeSignal`; `AchievementStore.recordNextUnlocksSilently`; `DailyStudyStore.dayStatus`;
`logger.logged`; Account section header style and card styling from `AccountView`; Theme tokens only.

## Data compatibility

- New model only, all properties defaulted → SwiftData lightweight migration; existing words, folders, review logs untouched.
- `achievements.v1` and `dailyStudyActivity.v1` JSON shapes unchanged; ledger only gains values via reconcile.
- `SyncState` decodes old payloads (`studyDaysCursor` absent → nil → full pull of study days).
- Server: new table only; old clients ignore it (not in production, no compat needed anyway).

## Verification

Unit tests (`RememberTests`, run via `RememberUnitTests` scheme):
- `StudyHistoryTests`: `DayKey` in Europe/Warsaw: 23:59:59 vs 00:00:00 next day; DST start/end days (23 h / 25 h) map to one key each;
  same instant in UTC vs Asia/Tokyo → different keys; `string` round trip; invalid strings ("2026-02-30", "x") nil.
  `StudyDayValues.merged` OR/max, commutative and idempotent.
- `StudyHistoryBackfillTests`: logs over 3 days incl. one at 23:59 and one at 00:01 → 2 separate days; new vs reviewed split;
  planDone always false; running backfill twice on a store (fake repo) → same rows, second run dirties 0 and creates 0;
  existing live row with planDone true and higher counts is not lowered.
- `StudyHistoryStoreTests`: `recordStudied` creates/updates today's row, counters never decrease, games increment;
  planDone true sticks when a later call passes false; last answer at 23:59:59 with planDone true marks day N only and no row exists for N+1;
  event at 23:59:59 then 00:00:01 → two rows, second day's counts from the new DailyActivity.
- `AchievementStoreTests` additions ("matches the streak"): sequences of answers/games over days with gaps (fixed calendar)
  → trailing run in history == `ledger.currentStreakDays`, longest == `longestStreakDays`; `.quizFinished` writes nothing;
  `reconcileStreak` raises but never lowers, unlocks silently
  (no announcement even when the sync runs more than 10 s after reconcile, via a test clock)
  (computes `DayKey(lastStudyDay)` once); one TZ-shift test: ledger built in Europe/Warsaw, reconcile in Asia/Tokyo → no value lowered.
- `StreakCalendarTests`: Monday-first and Sunday-first leading blanks; Feb leap year; future days flagged; today flag;
  `canGoBack/Forward` (current month, first data month, empty); `planDoneCount` and `daysInMonth`; plan done wins over studied.
- `RemoteRecordValidatorTests`: study day foreign owner, bad date, future date, wrong deterministic id, negative / huge counters.
- `StudyDaySyncTests` (pattern of `ReviewLogSyncTests`): pull inserts; pull merge with dirty local (local planDone true, remote false
  → stays dirty and pushes true); remote higher counters → local raised and clean; push lower values, server echo returns higher → local raised and clean;
  one tombstone test (remote deletedAt applied when local clean); push batch + `markPushed`;
  `prepareLink` resets; cursor persisted; engine order (pull after memberships, push before review logs).
- `DeterministicUUIDTests`: `StudyDayID` stable value for a fixed day.
- `DailyStudyStoreTests`: `todayCounts` (new vs reviewed, stale activity → zeros).
- `LocalizationCatalogTests` covers the new keys automatically; run `scripts/check-localization.sh`.

DB: `scripts/test-db.sh` in postgres:17 via Docker (new `study_days.sql`, updated `account_deletion.sql`).

E2E: see below; locally only `-only-testing:RememberUITests/StreakCalendarFlowTests` on one iOS 26 simulator.

Build: `xcodegen generate` (new files), build with zero warnings, `scripts/check-localization.sh`, `scripts/check-secrets.sh`,
`bash .github/scripts/check-e2e-shards.sh`.

After merge (user instruction): apply the migration to the Supabase project, run security and performance advisors, fix findings.

Manual checks: light/dark and AX5 screenshots of Account (pilot gate per mobile-ios-design); VoiceOver reads day labels;
swipe and buttons both change months; finish a plan in a real session → day turns yellow without leaving the app
open past midnight; sign out / reinstall / sign in → history and streak cards restored; two devices same day → plan done kept.

## E2E scenarios

The fixture system has no pinned clock (`seed(into:now:)` only), so the set is fixed and date-independent:
fixture `streakHistory` (pl ← ru, `basicVocabulary` words) seeds today as plan done (today is always in the current month)
and, in the previous month (always fully past), fixed day numbers 3, 4, 5, 10 plan done and 6, 12, 20 studied.
The fixture publishes the expected ids as statics: `streakPreviousPlanDoneCells = ["streakDay-3", …]`,
`streakPreviousStudiedCells = ["streakDay-6", …]`, `streakPreviousPlanDoneCount = 4`; today's cell has id `streakToday` only.
Ledger seeded through the achievements repository: `currentStreakDays = 1`, `longestStreakDays = 5`, `lastStudyDay = today`.
Tests contain no date branching (UI tests mirror the published constants). Unit test asserts the seeded rows match the statics.

`StreakCalendarFlowTests: E2ETestCase`:
1. `testAccountShowsStreakCardsAndMarkedMonth` — launch `.streakHistory`, open Account; assert `streakCurrentCard` label contains "1",
   `streakBestCard` contains "5", `streakToday` label contains the localized "plan done", `streakNextMonth` disabled, `streakPrevMonth` enabled.
2. `testPreviousMonthShowsSummaryAndStopsAtFirstMonth` — tap `streakPrevMonth`; assert `streakDay-3` label contains "plan done", `streakDay-6` contains "studied",
   `streakMonthSummary` contains "4", `streakPrevMonth` disabled (first data month), `streakNextMonth` enabled.
3. `testEmptyHistoryShowsHint` — launch `.empty`, open Account; `streakEmptyHint` exists, both arrows disabled, current card "0".

No swipe or AX-size E2E (gesture is an extra path; AX layout via manual screenshots and `StreakCalendarTests.markedDays`).

## Risks

- Plan done is evaluated only on streak events. A plan that becomes done without an event (goal lowered in Study plan,
  words deleted) is not marked until the next answer or game that day. Accepted for MVP.
- `planDone(now)` runs `dayStatus` once per answer (fetch of active workspace words); cost is the same as Today's per-render
  computation; measure in manual checks.
- Server merge trigger makes rows monotonic: a client can never un-mark a day (intended; no user "unmark" exists).
- Backfill from logs cannot mark game-only days or prove plan done; only this device's logs exist (logs are not pulled).
- Ledger reconcile raises streaks from synced history; a device with a wrong clock could inflate streaks (validator rejects days > today+2).
- Reconcile may unlock streak achievements; they are silent by design to avoid banners after reinstall.
- Time-zone travel: a day is keyed when recorded; flying east can create two rows for overlapping hours — accepted, matches `Calendar` streak logic.

## Decisions (user, 2026-12-05)

- D1: plan done is recorded in `AchievementStore.record` via the injected `planDone` closure (critic fix).
- D2: moot — every pair has a goal (`WorkspaceStore.goalMinutes` falls back to `DailyPlan.defaultMinutes`); plan done = `progress.isDone`.
- D3: yes — raise current/best streak from synced history, never lower, quiet unlocks.
- D4: always the plural "days in a row" / «дней подряд», no separate zero string.
- D5: no — the migration does not backfill from server review logs; backfill is client-side from local logs.

## Approval

2026-12-05 — approved by user.
