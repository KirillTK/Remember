# Remember Architecture

Only what the code does not make obvious: rules, formats, ordering constraints and why. File and
type lists belong to the code (grep), history to plans, visuals to [DESIGN.md](../DESIGN.md).
Paths are relative to `Remember/` unless stated otherwise.

## Layout

- Layers at the top of `Remember/`: `Models/` (SwiftData), `Stores/` (observable, views write
  through them), `Services/<domain>/` (logic, repositories, pure engines), `Views/<tab>/` with shared
  views in `Views/Components/`, `Backend/` (the only Supabase import), `Theme/`,
  `Resources/Catalog/` (word catalog JSON, domain data, never localized).
- Tests stay flat in `RememberTests/` and `RememberUITests/` (some locate the repo root relative to
  their own file).
- `AppResources` builds the container, repositories and stores and wires cross-store hooks.
  `project.yml` (XcodeGen): schemes `Remember`, `RememberUnitTests`, `RememberE2E`; supabase-swift
  pinned exactly.

## Persistence

- `AppResources` creates the `ModelContainer` before `DailyStudyStore`: restoring Codable
  `PersistentIdentifier`s needs the entity types registered first, otherwise SwiftData may terminate
  the process instead of throwing. Previews use in-memory resources with separate defaults.
- `WordIdentityBackfill` assigns `Word.uuid` after launch (earliest `createdAt` keeps a duplicated
  uuid); `VocabularyStore.ensureIdentity` retries lazily before word-targeted writes.
- Soft delete everywhere (`deletedAt` + `updatedAt`). Reads filter `isActive` in memory (`@Query`
  stored as `stored…` plus a filtered computed property); due words and search are also filtered
  in memory, never in `#Predicate`. Re-adding a deleted pair inserts a new row with a new uuid.
- A write sets `updatedAt` only when a persisted field changed; `DailyStudyStore.review` and
  `recordPracticeAnswer` bump it always. `updatedAt == nil` reads as `createdAt` (`lastModifiedAt`).
- Writers (`ScanWordStore`, `FolderStore`, `CatalogWordStore`) use a fresh context per operation,
  save explicitly and roll back only that operation. `ScanWordStore.add` is idempotent: an exact pair
  is reused with its SRS and category.
- UserDefaults formats `achievements.v1`, `dailyStudyActivity.v1`, `games.records.v1` are owned by
  `ProgressRepositories.swift` and must stay byte-compatible; new fields are optional. Persisted ID
  collections are arrays, not Sets: decoded IDs can equal live IDs with different hashes.
- `Word` keeps the legacy storage names `polish` (= term) and `russian` (= translation).
  `Word.folderIDs` is frozen legacy storage, migrated once into `FolderMembership`.

## Language and translation

- `Services/Language/Language.swift` is the descriptor table (10 storable languages; the wizard offers
  study pl/en/de/es and `translationOptions(for:)`, plus languages of soft-deleted pairs). Only German
  keeps case in stored text.
- `Translator` chain: Apple (devices only, 4 s timeout) → MyMemory. Cancellation propagates without
  fallback; `translation.failed` is logged once when all fail. Google was removed (unofficial
  endpoint); it may return via a server proxy.
- Apple `TranslationSession` exists only inside a view's `.translationTask`.
  `AppleTranslationModel.shared` bridges the facade to the root host with one pending request (a new
  one cancels the old). Pack download runs from the wizard/Account views' own `.translationTask`,
  never the root host.
- MyMemory rejects empty, unchanged and script-incompatible candidates and `MYMEMORY WARNING`
  texts. Alternatives (gated: one line, ≤ 4 words, ≤ 60 chars) always hit MyMemory, so entered
  text leaves the device even when Apple translates; they fail silently, cap at 6, are never stored.
- New input cancels the running translation and clears it, so a stale translation cannot be saved.
  Revision guards keep late results from replacing current text.
- Voice input (`pl-PL`) keeps partial transcripts in a draft and commits once; dismissal or
  background cancels capture, a permission dialog does not. No audio or transcript is stored.

## Scanning

- VisionKit live tap or `capturePhoto()`, then the scanner is removed and Vision OCR runs on the still.
  Bounds are mapped through aspect-fill; block ids derive from sorted observation UUIDs so selection
  survives recomputation. Images stay in memory only. Orientation/crop alignment needs a device.
- OCR line-wrap hyphens are joined only for an ASCII or soft hyphen between letters across a line
  break. Tokens keep punctuation; only tokens longer than one character are selectable.
- With no destination folder a card tap toggles the word in the dictionary; with a folder it
  toggles membership only and never deletes the word.

## Practice and scheduling

- Scheduling is FSRS-6 (swift-fsrs, default weights, retention 0.9, no fuzz, 10-minute steps,
  `maximumInterval` 30). Only `Services/Practice/FSRSScheduler.swift` imports FSRS (tests: only
  `FSRSSchedulerTests`). The 30-day cap applies before Hard < Good < Easy ordering, so Easy can reach
  32 days (`maxLibraryIntervalDays`). Intervals are days × 86 400 s.
- `easeFactor` is legacy SM-2: never written, read only by `FSRSMigration` (deterministic, never
  dirties a row; runs at launch, on pull and defensively) and the tier fallback.
- `ScheduleNormalizer` clamps schedules > 32 days at launch and on pull without touching
  `updatedAt`/`serverUpdatedAt`: a dirty normalized row would overwrite a newer server edit.
- Every answer appends one `ReviewLogEntry` in the same save as the word (failed save removes it and
  restores the word); schedule-neutral answers log `affectsSchedule = false`. No uuid, no entry.
- A lapse is Again on a review-state card. Hard word = `lapseCount >= 6` and not learned.
- Knowledge ring (tier 0…3): flashcard grades set it directly; quiz/listening/letters/typing/games move it by
  `PracticeExercise.steps` in quarter steps through one mover (`gameTierQuarters`/`gameTierBase`;
  remainders carry; a base that no longer matches the tier reads as 0). A new practice kind = one
  `PracticeExercise` case and its row.
- "Learned" means ring tier 3 (`isLearned`) everywhere, except the achievements' learned statistic
  (`repetitions >= 3`).
- Quiz, listening, build the word and spelling answers on a due word schedule like Good/Again; a typed soft miss (similarity
  ≥ 0.7) changes nothing; a not-due word's schedule never changes. A failed save restores confidence,
  FSRS and lapse state.
- Listening format by tier: 0–1 four-choice audio, 2 spelling from translation, 3 dictation.
  Quiz needs ≥ 4 words and makes up to 10 questions; questions without distractors are skipped.
- Practice formats (`ListeningFormat`): `.audio` = choices at tier 0–1, dictation from 2; `.typing` =
  spelling from the translation; `.letters` = build the word from tiles (`LetterTilesPuzzle`, decoys per
  term language; no letters or > 16 → typing). Only choice/dictation answers count toward "Sharp ear"
  (`achievementMode`). Other practice: Build the word (`.letters`), Listening (`.adaptive`), Spelling
  (`.typing`).

## Today plan

- Always on: a workspace without `dailyMinutes` uses 10 minutes (stored value stays nil).
- `DailyStudyStore.ensureDayPlan` pins the day's slots once per workspace from events (appear,
  scene active, workspace/goal/word-count change, session appear), never from a view `body`;
  `dayStatus` and `batchKind` are pure reads. N minutes → N slots: half reviews due at pin time, half
  new (own + catalog); a short side gives its spare to the other. `reviewSlots` never change after the
  pin (later due words are off-plan); `newSlots` only grow while the plan is open.
- Progress fills slots, not words (`DailyPlan.slotProgress`), so off-plan work never moves the bar;
  pending wins over done. Game/practice tier-3 credit (`gameMasteredIDs`) adds up to M, sticky until
  midnight; the excess is `gameBeyondPlan`.
- The hero always shows the whole workspace; a folder only narrows the session (no quota, no intros,
  no catalog). `nextBatch` order: today's game misses (`gameMissedIDs`, a separate list on purpose),
  plan reviews then plan new (50/50 own/catalog), off-plan due/pending, «Learn more» extra new words,
  free practice. At most 10 words per batch.
- Any success today exempts the word from today's remaining practice until local midnight, even if
  FSRS makes it due sooner; a later miss makes it pending again.
- Guided session: flashcards → quiz (pool ≥ 4) → build the word `.letters` → listening `.audio` → typing → summary.
  Reinforcement answers use `recordPracticeAnswer(affectsPlan: false)`: they move the ring, log and
  count answers, but never touch FSRS or plan counts.
- Practice, game and guided screens hide the tab bar and defer sync to session end (`defersSync()`).

## Study reminders

`ReminderService` (Services/Reminders) is the only code that talks to `UNUserNotificationCenter` (behind `NotificationCenterClient`). Every
`reschedule` removes the 30 identifiers `studyReminder.0…29`, then adds one one-shot calendar request per local day at the chosen time
(none when reminders are off or notifications are not allowed). Today is skipped once its time has passed or `reminders.doneDay` is
today (written by `ReminderStore.markPlanDone` when Today sees the plan done). Settings (`reminders.enabled`/`minutes`/`doneDay`) live in
UserDefaults, device only, off by default. Reschedules run on app active, day and time-zone change, settings change and plan done, and are
serialized. `ReminderSettingsForm` is shared by the wizard's Daily load step (first launch only) and Account › Reminders. UI tests use
`UITEST_NOTIFICATIONS` (`granted` default, `denied`) with an in-memory `UITestNotificationCenter`.

## Games

- Pure engines take every time from an injected `GameClock`; view feedback delays never use it.
- Pool = whole active workspace (≥ 6 words); a Today folder filter makes the folder's words targets
  and the rest filler. Correctness compares meaning sets split on `,` and `;`.
- Games never touch FSRS. `DailyStudyStore.recordGameRound` is the only write: one net quarter step
  per word per round (wrong or timeout wins), misses, credit, one change signal, full rollback.
  Memory gives no misses and no knowledge change. A finished game counts as a streak day.
- Records: `games.records.v1`, best + last 7 per workspace and game; an abandoned round records nothing.

## Word catalog

- Strict JSON, version 1: unknown keys, levels, topics, parts of speech and duplicate ids are errors
  (`CatalogLoader`; `scripts/check-catalog.sh` mirrors them in CI). Concept ids never change. Pairs
  join by concept id; pl/de/es translations use the term file as the gloss.
- An entry is never offered once any row (even soft-deleted) carries its `catalogEntryID` or an
  active word has the same normalized term (German and Spanish: article-insensitive). Only met words become `Word`s.
- Sets are virtual (one per topic for now, keyed `a1.<topic>`); the set folder is created lazily with
  the first met word (`CatalogFolderID` = uuid v5 of workspace + set, so devices converge). Set
  folders are system folders: never edited by hand, shown only as navigation rows, ignored by
  `removeFromAllFolders`, revived when a remote tombstone arrives, excluded from the folder achievement.
- "Learn" creates the word through its own context, so the session resolves it via
  `modelContext.model(for:)` (the `@Query` lags). "I know this" is a deferred commit
  (`CatalogUndoController`, 4 s / 10 s with VoiceOver): undo writes nothing.
- `VocabularyStore.onFoldersChanged` reloads `FolderLibraryStore` when a catalog word creates a set folder.

## Folders

- Words belong to folders through `FolderMembership` rows; removing a folder strips memberships and
  keeps words, SRS and other memberships. Empty folders never fall back to all words.
- `FolderLibraryStore` is the one app-scoped catalog in the environment; views keep only selection and
  presentation state. Names collapse whitespace and compare canonical lowercase.
- Equal legacy order values fall back to creation date + UUID until the first explicit reorder.
- Sharing: the Dictionary's share button (user folders only, signed in) uploads a snapshot (name, pair, per word
  term/translation/side/topic; no ids or progress) and shares `https://kirilltk.github.io/remember/folder/<uuid>`
  (universal link; site source in `docs/universal-links/`). `FolderShareStore` opens a link into a preview sheet
  (`FolderImportPreviewView`); it waits until the workspace gate is ready and no sheet is up (`ModalPresence`,
  `.reportsModal()` on every sheet). `FolderImportStore` imports into a new user folder in one save: words matching
  an active word (`Word.matches`) are reused untouched, name clashes become "Name 2", "Name 3"; a missing pair is
  added through `WorkspaceStore.create` first.

## Workspaces

- A workspace is a language pair; id = uuid v5 of the pair, so one pair is one workspace on every
  device. Words, folders, memberships, plan and practice are scoped; achievements are global.
- `WorkspaceStore` is the only writer. Deleting is soft (words return when the pair is re-added); the
  last active workspace cannot be deleted. The UI never clears a plan; store and sync accept nil.
- Gate: `loading` while auth restores, `waitingForAccount` during a linked account's first workspace
  pull, else the wizard (one 10 s timer). Signing in from the wizard restarts the wait.
- A workspace switch dismisses sheets built for the old pair and resets filters.

## Achievements and study history

- Sources → metrics → pure evaluator → `AchievementStore` → UI. Unlocks are permanent; ids are never
  reused. The first evaluation after install unlocks silently; unlocks caused by a pull are silent
  (`recordNextUnlocksSilently`, one-shot, 10 s).
- Any sheet that can save words needs `.achievementBanner()`.
- Adding: an existing metric = one `AchievementDefinition`; a recorded metric also needs a ledger
  field (decoded with a default), an event and a call site; a new criterion kind needs a test.
- `StudyDay` rows are keyed by local `yyyy-MM-dd` at record time and never re-keyed (`DayKey` is
  integer civil-date math, immune to DST/time zones). Merge everywhere: `planDone` OR, counters max.

## Sync

- Offline-first; local SwiftData is the source of truth. Synced: workspaces, folders, words,
  memberships, study days, review logs (push-only). Per device: daily activity, achievements, game
  records.
- Cycle pulls then pushes in foreign-key order (workspaces, folders, words, memberships), so remote
  tombstones are seen first; study days after memberships, review logs last. One cycle at a time; a
  trigger during a run schedules one follow-up.
- Server assigns `updated_at` (trigger, ms, strictly increasing); clients never send it.
  `serverUpdatedAt` holds only server time, nil or the re-link sentinel `distantPast`;
  dirty = `serverUpdatedAt != lastModifiedAt` (equality, never ordering).
- Cursor per table `(updated_at, id)`, pull starts 60 s early, pages of 500. Invalid rows are skipped
  and their ids held so local copies are not pushed over a newer client; a foreign-owner row aborts the
  cycle. Bumping `capabilityVersion` clears cursors and held ids.
- `RemoteRecordValidator` runs on every pulled and outgoing row. An invalid plan value is skipped
  (mapping to nil would write null back); an invalid game tier becomes defaults. Unknown well-formed
  topic ids are kept verbatim.
- Conflicts (`RemoteMergePolicy`): clean local follows server; dirty local is kept and pushed (last
  device wins), except a remote tombstone beats a local edit. Workspace tombstones are stored even
  without a local row. Nothing hard-deletes a local word, except «Don't import» on sign-in (second confirmation when any row is unsynced). SRS merges per whole row.
- Linking: one local store, owned by one account (`linkedAccountID`). Sign-in with 0 active words links
  automatically. With words the account does not own (guest or another account) sync pauses
  (`.accountMismatch`) and a root alert (`LinkChoicePrompt`) asks: Import (link and merge) or Don't import
  (hard-delete all local rows, link fresh, pull; confirmed first unless every row is already synced).
  Sign-out keeps data and link; account deletion resets `sync.v1`.
- Schema changes that the client writes (new columns in upserts) must be deployed before the build.
  No compatibility with pre-FSRS or pre-workspace builds.
- Logs carry counts, trigger and reason names only.

## Backend

- Auth: native `signInWithOAuth` (PKCE, no entitlement). Redirect
  `com.kirilltk.remember://auth-callback` must be listed in Supabase URL Configuration.
- All tables RLS-scoped to `user_id` with `on delete cascade`; no `anon` grants; no hard deletes.
  `app_logs` and `feedback` are write-only for clients.
- `delete-account` Edge Function: validates the token with `auth.getUser`, revokes an Apple token first
  (missing token → 400 `apple_reauth_required`, failed revoke → 502, nothing deleted), deletes the
  user's `feedback/<uid>/` objects (any error → 500, account kept), then `auth.admin.deleteUser`.
  Already deleted → 200. Secrets live only in the function environment. Tests: `deno test`.
- Folder sharing: `shared_folders` is insert-only for clients (no SELECT/UPDATE/DELETE grant); the id is a
  client-generated uuid v4 = the unguessable link token. The `shared-folder` Edge Function (JWT required, so
  recipients must sign in) reads one snapshot by id with the service role and never returns `user_id`.
  Snapshots live until account deletion (cascade); no revoke or expiry. Tests: `supabase/tests/shared_folders.sql`,
  `deno test supabase/functions/shared-folder`.
- The client suspends sync during deletion; on success it signs out without final sync or log flush
  and drops queued logs. Local words are never touched.
- Feedback: client id; status pending → complete is the only update, allowed by a trigger only when the
  stored object count equals `attachment_count`. Object names are fixed slots (`1…5.jpg`, `6.mp4|mov`),
  so limits hold by construction. Device upload stays a manual check (CI uses a Storage stub).
- Deploy: `scripts/deploy-supabase.sh` (dry-run first; migrations + every function with JWT
  verification); CI runs it on pushes to `main`. Then run the security advisors.
- Open gaps: tombstones are never purged (needs server acknowledgement); words and folders are
  unique only by id (duplicate adoption on pull mitigates).

## Localization

- `Localizable.xcstrings` and `InfoPlist.xcstrings`, source `en`, translations `ru, pl, uk, de, es`. Keys are the
  English sentence; language names use `language.<code>.<form>` via `LanguageNames`.
- Plurals: one numeric argument per key, no `%#@` substitutions. New keys need all five translations in
  the same change; plural categories per CLDR (ru/pl/uk one/few/many/other, de one/other, es
  one/many/other).
- Use `AppLocale.current` for dates and numbers, never a fixed locale.
- Checks: `scripts/check-localization.sh` (missing/dead keys), `LocalizationCatalogTests`,
  `SourceHygieneTests` (no Cyrillic outside `// l10n:data` regions).
- Unit tests run in `en`/US; E2E in Russian by default (`launch(language:)`).

## Privacy

`PrivacyInfo.xcprivacy` declares no tracking, required-reason APIs UserDefaults (`CA92.1`) and boot
time (`35F9.1`, `GameClock`), and the collected data. App Store Connect answers must match;
`SourceHygieneTests` fails on undeclared required-reason APIs. Usage statistics: see Analytics.

## Analytics

Anonymous PostHog EU statistics via `Backend/PostHogAnalytics` (the only `import PostHog`), release builds only
(`AppResources.production()` under `#if !DEBUG`). `AppLogQueue.analytics` forwards `ProductAnalytics.events`
(snake_case names) for guests and signed-in users alike. Consent: `AnalyticsConsentStore` (`analytics.enabled`,
default on, Account toggle). No identify/alias/reset, `personProfiles = .never`, so account deletion has nothing
to delete in PostHog. Analytics-only events (`ProductAnalytics.analyticsOnly`) skip app_logs.
`practice.session_*` come from `DailyStudyStore.begin/endPracticeSession`; `screen.viewed` from `logsScreen`.

Naming convention:

- Raw value `<object>.<what_happened>` in past tense; the PostHog name replaces `.` with `_`. The object is
  what the user acts on (word, scan, translation, practice, game, folder), not the screen.
- "Where from" is a property, never part of the name: `source` = origin of a word (`manual` | `scan` |
  `catalog`) or of a settings change (`wizard` | `account`); `entry_point` = screen the user started from
  (`today` | `dictionary` | `scan_result` | `quick_action`); `screen` = where it happened; `mode` = practice
  mode; `game` = game kind.
- Values are enum keys, Int/Bool/ASCII only; every raw value matches `LogEvent.serverPattern`.

PH = PostHog + app_logs, AO = PostHog only, AL = app_logs only.

| Event | Means | Properties | Dest. |
|---|---|---|---|
| `app.launched` | process started | - | AL |
| `word.added` | a word was saved (new or merged) | source, new_word, entry_point (manual/scan), language, in_folder, topic, translation, dictated (manual), known (catalog) | PH |
| `word.unsaved` | a saved scan chip tapped again | source=scan, in_folder (true: folder only; false: word deleted) | PH |
| `word.deleted` | word deleted in the Dictionary | - | PH |
| `word.topic_changed` | word topic changed | topic, entry_point (scan_result/dictionary) | PH |
| `word.folder_membership_changed` | added to / removed from a folder | included | PH |
| `word.pronounced` | pronounce button tapped | - | AO |
| `folder.created` / `.deleted` / `.renamed` / `.reordered` | folder management | count (reordered) | PH |
| `folder.shared` | snapshot uploaded for a share link | count (words) | PH |
| `folder.imported` | shared folder imported | count (words), inserted_count, term_language, target_language | PH |
| `translation.completed` | first auto translation in an Add-word sheet, or a scanned text translated | screen (add_word/scan_result), language, target_language, count (scan_result) | AO |
| `translation.failed` | all providers failed | language, target_language, error_* | AL |
| `translation.pack_download_finished` | offline pack dialog closed | term_language, target_language, status | PH |
| `scan.opened` | scanner opened | entry_point (today/dictionary/quick_action) | AO |
| `scan.text_selected` | recognized text picked, result sheet opens | count (deduplicated words) | AO |
| `practice.session_started` | practice session began | mode, catalog_set (mode=catalog_set) | AO |
| `practice.session_finished` | practice closed after >= 1 answer | mode, catalog_set, count, correct_count, completed | PH |
| `practice.answered` | one practice answer | mode, correct, grade | AL |
| `today.plan_completed` | today's plan done | count | PH |
| `game.started` / `.finished` / `.abandoned` | one game round (per round) | game (+ score_bucket, record, missed, green, count) | PH |
| `screen.viewed` | screen appeared | screen (today, dictionary, account, achievements, catalog_sets, catalog_set, games, add_word), catalog_set (set id) | AO |
| `achievement.unlocked` | achievement earned | achievement | PH |
| `study_plan.daily_minutes_changed` / `study_plan.topics_changed` | study plan set | minutes / count, source (wizard/account) | PH |
| `reminders.toggled` | reminders turned on/off (enabled=true precedes the iOS answer) | enabled, source | PH |
| `reminders.permission_answered` | iOS notification prompt answered | granted | PH |
| `reminders.rescheduled` | notifications rescheduled | enabled, count | AL |
| `language.added` / `.switched` / `.deleted` / `.restored` | studied language (workspace) | term_language, target_language | PH |
| `auth.signed_in` / `.signed_out` / `.account_deleted` | account | provider (signed_in) | PH |
| `auth.sign_in_cancelled` / `.failed` | account diagnostics | provider, operation, error_* | AL |
| `sync.account_linked` | local words joined an account | relink | PH |
| `sync.completed` / `.failed` / `.rows_skipped` / `.link_choice` / `.replaced` | sync diagnostics | trigger, counts, reason, relink, error_* | AL |
| `feedback.sent` / `feedback.failed` | feedback form | category, count / error_* | PH / AL |
| `storage.failed` | local save failed | operation, error_* | AL |
| `study_history.backfilled` | history migrated | count | AL |

Reading it in PostHog: new words = `word_added(new_word=true)` by `source` / `entry_point`; all save actions =
`word_added`; `word_unsaved(in_folder=false)` gives only an approximate net (it deletes whatever matching word
exists). Words from scanning = `source=scan` + (`source=manual`, `entry_point=scan_result`). Translations =
`translation_completed` by `screen`; translated but unsaved Add-word sheets = `translation_completed(add_word)`
minus `word_added(source=manual)`. Practice = `practice_session_started` vs `_finished` by `mode`. Scans =
`scan_opened` -> `scan_text_selected` -> `word_added`. Games = `screen_viewed(games)` -> `game_started` ->
`game_finished` by `game`.

## Testing and CI

- UI-test mode is DEBUG-only: `UITEST_FIXTURE=<name>` (unknown name crashes) seeds an in-memory store
  and the wiped `Remember.UITest` defaults; translation is stubbed. Other switches: `UITEST_PREFILL`,
  `UITEST_CATALOG`, `UITEST_UNDO_SECONDS`, `UITEST_FEEDBACK`, `UITEST_GAMES` (see
  `Services/UITestSupport/`). New fixtures get unit tests. Typed E2E input must be ASCII.
- Manual only: network translation, camera, OCR, device-only behavior.
- CI (`.github/workflows/ci.yml`): macOS jobs pin one image, bump all at once. A run uses at most 5
  macOS jobs (the free plan's concurrency): build-and-test also builds the E2E products, then 4 shards;
  the `dictionary` shard is the catch-all, and moving a class to a named shard means adding it
  to that shard's `-only-testing` and to `dictionary`'s `-skip-testing`
  (`.github/scripts/check-e2e-shards.sh` enforces it). Balance shards by CI time (~18 min each).
- On PRs, E2E is skipped for docs-only changes or the `skip-e2e` label; `e2e:<shard>` labels select
  shards. Pushes to main skip E2E; the full suite runs nightly (schedule) and on manual runs. `ci-passed` is the single required check (`.github/rulesets/main.json`).
- Follow-up: on-device FSRS optimizer over the review log, per-user retention, fuzz, log retention.
