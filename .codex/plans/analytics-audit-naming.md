# Analytics audit and self-explanatory event names

Mode: full. Base: `a3a79bc`. Pre-existing ` M Remember/InfoPlist.xcstrings` is not part of this task; do not touch or stage it.
History: `.codex/plans/product-analytics-posthog.md` (PostHog setup, allowlist, `practice.session_finished`, `screen.viewed`).

## Goal

Make PostHog answer the user's questions with readable event names: how many words are added and from where,
how many translations happen (also without a save), how often practice is started and finished per mode, how
often the scanner is opened and used, which games are opened and played, plus the other interactions
(tabs, folders, catalog sets, reminders). Do it by renaming unclear `LogEvent` raw values, adding a few
properties and five small events in the existing `AppLog` -> `AppLogQueue` -> `ProductAnalytics` pipeline,
and by documenting the catalog in `docs/architecture.md`. No new analytics system, no UI change.

## Constraints (user instructions, verbatim)

> сделай уадит названий аналитики и что вообще сейчас трекается - мне надо понимать сколько вообще слов
> добавляется и откуда(источник), сколько переводят, заходят в праткику, сканируют, заходят в игры и в какие
> играют и тд - все итеракцию. название ивентов должны быть понятны(откуда они что далает и тд)

From the caller (binding): prefer renaming raw values over parallel systems, properties over event
explosion; no per-keystroke events; privacy rules (enum keys, Int/Bool/ASCII values, never user text);
breaking renames are fine (not in production, no old-client compatibility); unit tests updated; E2E only if
a user-facing flow changes (none does).

Invariants that apply: logging only through `LogEvent`/`LogKey`/`LogValue`; only `Backend/` imports PostHog;
logic in Stores/Services (views only call a store or the existing `logsScreen`/`AppLog.shared` pattern);
no SwiftData change; AGENTS.md/DESIGN.md untouched; no new user-facing strings (no catalog change).

## Decisions (user, binding)

1. Rename `workspace.*` -> `language.*` (raw values only): `language.added`, `language.switched`,
   `language.deleted`, `language.restored`.
2. Catalog set id (`CatalogSetKey.rawValue`, ASCII, e.g. `a1.food`) under the new key `catalog_set` on
   `screen.viewed screen=catalog_set` and on `practice.session_started` / `practice.session_finished` with `mode=catalog_set`.
3. Keep Swift case names; change raw event names only. New navigation events (`practice.session_started`,
   `scan.opened`, `scan.text_selected`, `translation.completed`) are PostHog-only (`analyticsOnly`).
4. No scan-method property.

## Naming convention

- Raw value `<object>.<what_happened>` in past tense (`word.added`, `scan.opened`,
  `practice.session_started`); PostHog name = raw value with `.` -> `_` (`word_added`, `scan_opened`).
  The object is the thing the user acts on (word, scan, translation, practice, game, folder, ...), not the
  screen, so one event covers every place it happens.
- "Where from" is a property, never part of the name:
  - `source` = origin of a word (`manual` | `scan` | `catalog`) or of a settings change (`wizard` | `account`).
  - `entry_point` (NEW `LogKey.entryPoint = "entry_point"`) = the screen the user started from
    (`today` | `dictionary` | `scan_result` | `quick_action`).
  - `screen` = the screen where it happened (`screen.viewed`, `translation.completed`).
  - `mode` = practice mode, `game` = game kind.
- Every raw value must match `LogEvent.serverPattern` (2-3 dot segments, each `[a-z][a-z0-9_]{0,31}`).
- Swift case names stay as they are when only the raw value changes (semantics are the same; Decision 3).

## Acceptance criteria

- AC-1 `LogEvent` raw values equal the "Final event catalog" below exactly; every raw value matches
  `LogEvent.serverPattern` (unit test over `LogEvent.allCases`).
- AC-2 `ProductAnalytics.events` and `ProductAnalytics.analyticsOnly` equal the catalog's "PostHog" and
  "app_logs" columns; `quick_action.used` no longer exists.
- AC-3 Every save logs one `word.added` with `source` and `new_word` (Bool: true only when a `Word` row was
  inserted; false when an existing word was merged, put into a folder or adopted by a catalog entry). Add-word
  saves also carry `entry_point` (`today` | `dictionary` | `scan_result`), `translation`
  (`auto` | `alternative` | `manual`) and `dictated`; scan-chip saves carry `entry_point=scan_result`.
- AC-4 Un-saving a scan chip logs `word.unsaved` (`source=scan`, `in_folder`: true = only removed from the
  selected folder, false = word soft-deleted) and it reaches PostHog.
- AC-5 `translation.completed` is logged at most once per Add-word sheet (`screen=add_word`, on the first
  successful automatic translation; later re-translations from typing, side switch, dictation or resume log
  nothing) and once per scanned/edited text on the scan result (`screen=scan_result`, `count` = deduplicated
  words, `ScanResultDraft.words.count`); failed or cancelled translations log nothing; per-word scan
  translations are not logged.
- AC-6 Every `beginPracticeSession` call that actually starts a session (none running, i.e. the first one or
  the first after an `endPracticeSession`) logs one `practice.session_started` (`mode`); a begin while a session
  runs (re-appear, nested stages) logs nothing. So Quiz/Listening "Try again" logs a new started/finished pair.
  `practice.session_finished` is unchanged (only with >= 1 answer). Modes: `today`, `flashcards`, `hard_words`, `catalog_set`, `quiz`,
  `listening`, `build_word`, `spelling` (Build-the-word and Spelling rows no longer report `listening`).
- AC-7 Opening the scanner logs `scan.opened` with `entry_point` (`today`, `dictionary`, `quick_action`; the
  quick-action one only when `QuickActionStore.takeScanRequest` returns true); picking recognized text logs
  `scan.text_selected` once per scan result sheet with `count` = `ScanResultDraft.words.count` (same count as
  `translation.completed(scan_result)`).
- AC-8 `screen.viewed` additionally fires for `add_word`, `games` (game picker) and `catalog_set` (set detail,
  with `catalog_set` = set id); `practice.session_started`/`_finished` with `mode=catalog_set` carry `catalog_set` too.
- AC-8a Language workspace events are named `language.added` / `.switched` / `.deleted` / `.restored`.
- AC-9 Turning study reminders on or off logs `reminders.toggled` (`enabled`, `source` = `wizard` | `account`)
  only when the flag flips.
- AC-9a Word-topic events use the key `topic` instead of `category` (`word.added`, `word.topic_changed`);
  `feedback.sent` keeps `category` (it is the feedback category).
- AC-10 `docs/architecture.md` › Analytics contains the convention and the event catalog table.
- AC-11 Clean build, zero warnings, green RememberUnitTests; no UI, string-catalog, SwiftData or DB change.

## Audit of every current LogEvent

PH = forwarded to PostHog (`ProductAnalytics.events`); AO = analytics-only (skips app_logs); AL = app_logs only.

| # | Current raw value | Logged at | Properties | Dest. | Verdict |
|---|---|---|---|---|---|
| 1 | `app.launched` | RememberApp.swift:69 | – | AL | keep (PostHog lifecycle events cover opens) |
| 2 | `word.added` | VocabularyStore.swift:31 (manual), :44 (catalog), :57 (scan) | source, language, in_folder, category?, known (catalog), translation + dictated (manual) | PH | keep; over-counts merges/folder adds -> add `new_word`, `entry_point` (manual, scan); key `category` -> `topic` |
| 3 | `word.removed` | VocabularyStore.swift:60 | source=scan | AL | rename `word.unsaved`, forward (PH); add `in_folder` (folder mode only removes membership, `ScanWordStore.swift:17-37`) |
| 4 | `word.deleted` | VocabularyStore.swift:80 (Dictionary swipe/menu only) | – | PH | keep |
| 5 | `word.category_changed` | VocabularyStore.swift:68 (scan result), :74 (Dictionary) | category | PH | rename `word.topic_changed` (UI says "Topic"); key `category` -> `topic`; add `entry_point` scan_result / dictionary |
| 6 | `word.folders_changed` | VocabularyStore.swift:86, :92 | included | PH | rename `word.folder_membership_changed` |
| 7 | `folder.created` | FolderLibraryStore.swift:57 | – | PH | keep |
| 8 | `folder.deleted` | FolderLibraryStore.swift:65 | – | PH | keep |
| 9 | `folder.renamed` | FolderLibraryStore.swift:73 | – | PH | keep |
| 10 | `folder.reordered` | FolderLibraryStore.swift:81 | count | PH | keep |
| 11 | `practice.answered` | DailyStudyStore.swift:901 | mode, correct, grade? | AL | keep (per answer; too chatty for PostHog) |
| 12 | `practice.session_finished` | DailyStudyStore.swift:916 | mode, count, correct_count, completed | PH | keep; new modes `build_word`, `spelling` |
| 13 | `achievement.unlocked` | AchievementStore.swift:166 | achievement | PH | keep |
| 14 | `auth.signed_in` | AuthStore.swift:122 | provider | PH | keep |
| 15 | `auth.signed_out` | AuthStore.swift:140 | – | PH | keep |
| 16 | `auth.sign_in_cancelled` | AuthStore.swift:124, :165 | provider? / operation | AL | keep |
| 17 | `auth.failed` | AuthStore.swift:127, :147, :175, :180 | provider?, operation, error_domain, error_code | AL | keep |
| 18 | `auth.account_deleted` | AuthStore.swift:198 | – | PH | keep |
| 19 | `storage.failed` | AppLog.swift `logged(_:)` (LoggingRepositories.swift, DailyStudyStore, GameStore, StudyHistoryStore, AchievementStore), CatalogStore.swift:31 | operation, error_domain, error_code | AL | keep |
| 20 | `translation.failed` | TranslationService.swift:49 | language, target_language, error_* | AL | keep |
| 21 | `translation.pack_download` | AppleTranslator.swift:155 | term_language, target_language, status | PH | rename `translation.pack_download_finished` (not past tense today) |
| 22 | `sync.completed` | SyncStore.swift:409 | trigger, pulled, pushed, ... | AL | keep |
| 23 | `sync.failed` | SyncStore.swift:425 | trigger, error_* | AL | keep |
| 24 | `sync.rows_skipped` | SyncStore.swift:414 | reason, count | AL | keep |
| 25 | `sync.linked` | SyncStore.swift:146, :192 | relink | PH | rename `sync.account_linked` (local words joined an account) |
| 26 | `sync.link_choice` | SyncStore.swift:135 | reason | AL | keep |
| 27 | `sync.replaced` | SyncStore.swift:249 | relink | AL | keep |
| 28 | `workspace.created` | WorkspaceStore.swift:115 | term_language, target_language | PH | rename `language.added` |
| 29 | `workspace.switched` | WorkspaceStore.swift:98 | term_language, target_language | PH | rename `language.switched` |
| 30 | `workspace.deleted` | WorkspaceStore.swift:161 | term_language, target_language | PH | rename `language.deleted` |
| 31 | `workspace.restored` | WorkspaceStore.swift:116 | term_language, target_language | PH | rename `language.restored` |
| 32 | `study_plan.changed` | WorkspaceStore.swift:120, :140 | minutes, source | PH | rename `study_plan.daily_minutes_changed` (ambiguous next to topics) |
| 33 | `study_plan.topics_changed` | WorkspaceStore.swift:123, :153 | count, source | PH | keep |
| 34 | `game.started` | GameStore.swift:86 (GameScreen.swift:82) | game | PH | keep (one per round) |
| 35 | `game.finished` | GameStore.swift:148 | game, score_bucket, record, missed, green, count | PH | keep |
| 36 | `game.abandoned` | GameStore.swift:91 (GameScreen.swift:96) | game, count | PH | keep |
| 37 | `feedback.sent` | FeedbackStore.swift:242 | category, count | PH | keep |
| 38 | `feedback.failed` | FeedbackStore.swift:247 | error_* | AL | keep |
| 39 | `study_history.backfilled` | StudyHistoryStore.swift:66 | count | AL | keep |
| 40 | `study_day.plan_done` | StudyHistoryStore.swift:49 | count | PH | rename `today.plan_completed` |
| 41 | `reminders.rescheduled` | ReminderService.swift:113, :128 | enabled, count | AL | keep (diagnostic, fires on every refresh) |
| 42 | `reminders.permission` | ReminderService.swift:72 | granted | PH | rename `reminders.permission_answered` |
| 44 | `screen.viewed` | ScreenLogging.swift:7 (RootTabView.swift:83 today, :88 dictionary; AccountView.swift:50; AchievementsView.swift:30; CatalogSetListView.swift:33) | screen | PH+AO | keep; add screens `add_word`, `games`, `catalog_set` |
| 45 | `word.pronounced` | SpeechService.swift:19 (PronounceButton) | – | PH+AO | keep |
| 46 | `quick_action.used` | QuickActionStore.swift:15 | source=scan-text | PH+AO | drop: replaced by `scan.opened entry_point=quick_action` (logged only when the scanner really opens) |

(45 rows = the 45 `LogEvent` cases; row numbers skip 43.)

## Gaps against the user's questions

| Question | Today | Gap -> fix |
|---|---|---|
| Words added, by source | `word.added` source manual/scan/catalog | counts merges into existing words and folder adds as new words (`ScanWordStore.add`/`toggle`, `CatalogWordStore` adopt) -> `new_word`; Add-word sheet opened from a scan result reports `manual` with no hint of the scan; nothing says Today vs Dictionary -> `entry_point` |
| Translations | only `translation.failed` (AL) and `word.added.translation` | a translation without a save is invisible -> NEW `translation.completed` |
| Alternative picked / manual translation | `word.added.translation` = auto/alternative/manual | none (counts only saved words; documented) |
| Practice entries | only `practice.session_finished` when >= 1 answer | no "started", Build-the-word and Spelling are reported as `listening` -> NEW `practice.session_started`, modes `build_word`/`spelling` |
| Scanner | nothing until a word is saved; `quick_action.used` for one entry | no open/use funnel -> NEW `scan.opened` (entry_point), `scan.text_selected` (count) |
| Games | `game.started/finished/abandoned` with `game` | picker visits invisible -> `screen.viewed screen=games` |
| Catalog sets | list screen, `word.added source=catalog`, session mode `catalog_set` | set detail opens and which set is practised invisible -> `screen.viewed screen=catalog_set` + `catalog_set` id on screen and sessions |
| Add-word form opened but abandoned | invisible | `screen.viewed screen=add_word` |
| Reminders | permission answer only (rescheduled is diagnostic) | user on/off invisible -> NEW `reminders.toggled` |
| Tabs | `screen.viewed` today/dictionary | none |
| Folders | create/delete/rename/reorder/membership | none |
| Search | not tracked | not added (per keystroke; out of scope) |

## Final event catalog

PostHog name = raw value with `.` -> `_`. Destination: PH = PostHog + app_logs, AO = PostHog only, AL = app_logs only.

| Raw value | Means | Properties | Dest. |
|---|---|---|---|
| `app.launched` | app process started | – | AL |
| `word.added` | a word was saved (new or merged) | source (manual/scan/catalog), new_word, entry_point (today/dictionary/scan_result; manual and scan), language, in_folder, topic, translation (auto/alternative/manual; manual), dictated (manual), known (catalog) | PH |
| `word.unsaved` | a saved scan chip was tapped again | source=scan, in_folder (true: removed from folder only; false: word deleted) | PH |
| `word.deleted` | word deleted in the Dictionary | – | PH |
| `word.topic_changed` | word topic changed | topic, entry_point (scan_result/dictionary) | PH |
| `word.folder_membership_changed` | word added to / removed from a folder | included | PH |
| `word.pronounced` | pronounce button tapped | – | AO |
| `folder.created` / `folder.deleted` / `folder.renamed` / `folder.reordered` | folder management | count (reordered) | PH |
| `translation.completed` | first automatic translation in an Add-word sheet, or a scanned text translated | screen (add_word/scan_result), language, target_language, count (scan_result) | AO |
| `translation.failed` | all providers failed | language, target_language, error_* | AL |
| `translation.pack_download_finished` | offline pack dialog closed | term_language, target_language, status | PH |
| `scan.opened` | scanner opened | entry_point (today/dictionary/quick_action) | AO |
| `scan.text_selected` | recognized text picked, result sheet opens | count (deduplicated words) | AO |
| `practice.session_started` | practice session began | mode, catalog_set (mode=catalog_set) | AO |
| `practice.session_finished` | practice screen closed after >= 1 answer | mode, catalog_set (mode=catalog_set), count, correct_count, completed | PH |
| `practice.answered` | one practice answer | mode, correct, grade | AL |
| `today.plan_completed` | today's plan done | count | PH |
| `game.started` / `game.finished` / `game.abandoned` | one game round (per round, "play again" counts again); picker visits = `screen.viewed screen=games` | game (+ score_bucket, record, missed, green, count) | PH |
| `screen.viewed` | screen appeared | screen (today, dictionary, account, achievements, catalog_sets, catalog_set, games, add_word), catalog_set (set id; screen=catalog_set) | AO |
| `achievement.unlocked` | achievement earned | achievement | PH |
| `study_plan.daily_minutes_changed` | daily minutes set | minutes, source (wizard/account) | PH |
| `study_plan.topics_changed` | catalog topics chosen | count, source | PH |
| `reminders.toggled` | reminders turned on/off in the app (enabled=true is logged before the iOS permission answer; the grant is on `reminders.permission_answered`) | enabled, source (wizard/account) | PH |
| `reminders.permission_answered` | iOS notification prompt answered | granted | PH |
| `reminders.rescheduled` | notifications rescheduled | enabled, count | AL |
| `language.added` / `.switched` / `.deleted` / `.restored` | studied language (workspace) added, made active, removed, brought back | term_language, target_language | PH |
| `auth.signed_in` / `auth.signed_out` / `auth.account_deleted` | account | provider (signed_in) | PH |
| `auth.sign_in_cancelled` / `auth.failed` | account diagnostics | provider, operation, error_* | AL |
| `sync.account_linked` | local words joined an account | relink | PH |
| `sync.completed` / `.failed` / `.rows_skipped` / `.link_choice` / `.replaced` | sync diagnostics | trigger, counts, reason, relink, error_* | AL |
| `feedback.sent` / `feedback.failed` | feedback form | category, count / error_* | PH / AL |
| `storage.failed` | local save failed | operation, error_* | AL |
| `study_history.backfilled` | history migrated | count | AL |

How to read the user's questions in PostHog: new words = `word_added(new_word=true)` (gross), breakdown `source`,
`entry_point`; all save actions = `word_added`. Subtracting `word_unsaved(in_folder=false)` gives only an
approximate net: an un-save deletes whatever matching word exists, which may have been added earlier, in another
session or by another source;
words from scanning = `source=scan` + (`source=manual` and `entry_point=scan_result`); translations =
`translation_completed` (breakdown `screen`); Add-word sheets translated but not saved =
`translation_completed(screen=add_word)` - `word_added(source=manual)`; practice = `practice_session_started` vs `_finished` by `mode`; scans =
`scan_opened` -> `scan_text_selected` -> `word_added`; games = `screen_viewed(screen=games)` -> `game_started`
-> `game_finished` by `game`.

## Changes by file

### Services — Logging
- `Remember/Services/Logging/AppLog.swift`
  - Raw values (case names unchanged): `wordRemoved = "word.unsaved"`, `wordCategoryChanged = "word.topic_changed"`,
    `wordFoldersChanged = "word.folder_membership_changed"`, `translationPackDownload = "translation.pack_download_finished"`,
    `syncLinked = "sync.account_linked"`, `studyPlanChanged = "study_plan.daily_minutes_changed"`,
    `studyDayPlanDone = "today.plan_completed"`, `remindersPermission = "reminders.permission_answered"`,
    `workspaceCreated = "language.added"`, `workspaceSwitched = "language.switched"`,
    `workspaceDeleted = "language.deleted"`, `workspaceRestored = "language.restored"`.
  - Remove `quickActionUsed`.
  - Add `translationCompleted = "translation.completed"`, `scanOpened = "scan.opened"`,
    `scanTextSelected = "scan.text_selected"`, `practiceSessionStarted = "practice.session_started"`,
    `remindersToggled = "reminders.toggled"`.
  - `LogKey`: add `entryPoint = "entry_point"`, `newWord = "new_word"`, `topic`,
    `catalogSet = "catalog_set"`. `category` stays (feedback only).
- `Remember/Services/Logging/ProductAnalytics.swift`
  - `events`: remove `.quickActionUsed`; add `.wordRemoved, .translationCompleted, .scanOpened, .scanTextSelected,
    .practiceSessionStarted, .remindersToggled`.
  - `analyticsOnly = [.screenViewed, .wordPronounced, .translationCompleted, .scanOpened, .scanTextSelected, .practiceSessionStarted]`.
  - `AppScreen`: add `addWord = "add_word"`, `games`, `catalogSet = "catalog_set"`, `scanResult = "scan_result"`
    (`scanResult` is a `screen` value of `translation.completed`, never passed to `logsScreen`).
  - NEW next to it: `/// Where the user started an action (log value of entry_point).`
    `enum EntryPoint: String { case today, dictionary; case scanResult = "scan_result"; case quickAction = "quick_action" }`.

### Services — Data (insert flag for `new_word`)
- `Remember/Services/Data/DataRepositories.swift`: NEW `struct ScanToggleResult: Equatable { let included: Bool; let insertedWord: Bool }`.
  `VocabularyRepository`: `@discardableResult func addWord(...) throws -> Bool` (true = a `Word` was inserted);
  `func toggleScannedWord(...) throws -> ScanToggleResult`.
- `Remember/Services/Data/ScanWordStore.swift`: `@discardableResult static func add(...) -> Bool` (true in the `else`
  branch that inserts); `toggle` returns `ScanToggleResult` (`insertedWord` true only in the two
  `context.insert(makeWord...)` branches).
- `Remember/Services/Data/SwiftDataRepositories.swift`: return both values through. `LoggingRepositories.swift`:
  `addWord` returns `try logger.logged("vocabulary.add_word") { try base.addWord(...) }`; `toggleScannedWord` likewise.
- `Remember/Services/Catalog/CatalogWordStore.swift`: `CatalogAddResult` gets `var insertedWord = false`
  (default keeps existing inits compiling); set true only on the path that does `context.insert(word)` (line ~48).
- Test edit targets (compile fixes, behavior unchanged):
  - `RememberTests/RepositoryFakes.swift` (`RecordingVocabularyRepository`): `var addInserted = true`,
    `var toggleInserted = true`; `addWord` returns `addInserted`; toggle returns
    `ScanToggleResult(included: toggleResult, insertedWord: toggleInserted)`.
  - `WorkspaceTestSupport.swift:56,62`: the toggle helper returns `.included`, so its call sites stay.
  - Direct `ScanWordStore.toggle` / repository toggle callers comparing to a Bool: `WorkspaceScopingTests.swift:150`,
    `FolderStoreTests.swift:96-162`, `ReAddAfterDeleteTests.swift:56`, `ScanWordStoreTests.swift:9`,
    `VocabularyStoreTests.swift:20,99`, `SwiftDataVocabularyRepositoryTests`, `LoggingRepositoriesTests`,
    `SoftDeleteExclusionTests` -> append `.included` (or assert both fields where the test is about insertion).
    `add` call sites need nothing (`@discardableResult`).

### Services — other
- `Remember/Services/Practice/ListeningQuestion.swift`: `extension ListeningFormat { /// The mode of the practice.session_* events for a standalone run. var practiceMode: PracticeSessionMode { switch self { case .letters: .buildWord; case .typing: .spelling; case .adaptive, .audio: .listening } } }` (same pattern as `FlashcardSession.practiceMode`).

### Stores
- `Remember/Stores/DailyStudyStore.swift`
  - `PracticeSessionMode`: add `buildWord = "build_word"`, `spelling`; update the doc comment to "practice.session_* events".
  - `session` tuple gains `set: CatalogSetKey?`; `beginPracticeSession(_ mode: PracticeSessionMode, set: CatalogSetKey? = nil)`
    stores it and, after the `guard session == nil`, logs `.practiceSessionStarted` with `[.mode: .name(mode)]`
    plus `.catalogSet: .name(set.rawValue)` when `set` is non-nil; `endPracticeSession` adds the same key to
    `.practiceSessionFinished`.
- `Remember/Stores/VocabularyStore.swift`
  - `add`: `let inserted = try repository.addWord(...)`; log with `.newWord: .bool(inserted)` (entry_point arrives via `details`).
  - `addCatalogWord`: add `.newWord: .bool(result.insertedWord)`; `.category` -> `.topic`.
  - `toggleScanned`: use `result.included` as before (still returns Bool to the view); added ->
    `addedProperties(..., via: "scan")` plus `.entryPoint: .name(EntryPoint.scanResult)`, `.newWord: .bool(result.insertedWord)`;
    removed -> `logger.log(.wordRemoved, [.source: .name("scan"), .inFolder: .bool(folderID != nil)])` (now `word.unsaved`).
  - `addedProperties`: `.category` -> `.topic`.
  - `changeCategory` (scan result only) / `setCategory` (Dictionary only): `.category` -> `.topic`, plus
    `.entryPoint: .name(EntryPoint.scanResult)` / `.name(EntryPoint.dictionary)`.
- `Remember/Stores/AddWordDraft.swift`
  - `init` gets `entryPoint: EntryPoint = .today` (stored `let entryPoint`); `logProperties` adds `.entryPoint: .name(entryPoint)`.
  - `private var didLogTranslation = false`. In `scheduleTranslation`, right after `primaryTranslation = result`
    (inside the revision guard): `if !didLogTranslation { didLogTranslation = true; AppLog.shared.log(.translationCompleted, [.screen: .name(AppScreen.addWord), .language: .name(translationPair.source.code), .targetLanguage: .name(translationPair.target.code)]) }`
    (one event per sheet: the draft lives as long as the sheet).
- `Remember/Stores/ScanResultDraft.swift` `translate(text:words:revision:)`: after `translatedText = result`
  (full-text success, inside the `isActive` guard): `let textPair = pair.translationPair(from: side(of: text))`
  (hoist the existing expression into this local) and
  `AppLog.shared.log(.translationCompleted, [.screen: .name(AppScreen.scanResult), .language: .name(textPair.source.code), .targetLanguage: .name(textPair.target.code), .count: .int(words.count)])`.
  Per-word translations log nothing.
- `Remember/Stores/QuickActionStore.swift`: delete the `AppLog.shared.log(.quickActionUsed, ...)` line; in
  `takeScanRequest(isPresenting:)` replace `return !isPresenting` with
  `guard !isPresenting else { return false }; AppLog.shared.log(.scanOpened, [.entryPoint: .name(EntryPoint.quickAction)]); return true`.
- `Remember/Stores/ReminderStore.swift`: NEW `enum ReminderChangeSource: String { case wizard, account }`
  (same pattern as `WorkspaceStore.StudyPlanSource`); `update(_ new: ReminderSettings, source: ReminderChangeSource)`;
  `let wasEnabled = settings.enabled` before assigning; after `service.settings = new`:
  `if new.enabled != wasEnabled { AppLog.shared.log(.remindersToggled, [.enabled: .bool(new.enabled), .source: .name(source)]) }`.
  Callers: `WorkspaceWizardView.swift:379` `source: .wizard`, `AccountView.swift:308` `source: .account`; update
  `ReminderStoreTests` call sites.


### Views (wiring only)
- `Remember/Views/RootTabView.swift`: `private func openScanner(from entry: EntryPoint) { AppLog.shared.log(.scanOpened, [.entryPoint: .name(entry)]); showScanner = true }`;
  `TodayView(openScanner: { openScanner(from: .today) })`, `WordListView(openScanner: { openScanner(from: .dictionary) }, ...)`.
- `Remember/Views/Dictionary/ScannerView.swift` `ScanResultView`: `@State private var didLogSelection = false`;
  at the start of the existing `.task`: `if !didLogSelection { didLogSelection = true; AppLog.shared.log(.scanTextSelected, [.count: .int(draft.words.count)]) }`
  (once per result sheet; the same `draft.words.count` that `translation.completed(scan_result)` uses). No
  `ScanFlowHost` change; quick-action logging lives in `QuickActionStore`.
  The DEBUG UI-test prefill path logs nothing.
- `Remember/Views/Dictionary/AddWordView.swift`: `init(initialText:initialFolderID:pair:inputSide:entryPoint:)` with
  `entryPoint: EntryPoint` last and no default, so every caller states it, passed to `AddWordDraft(pair:inputSide:entryPoint:)`;
  add `.logsScreen(.addWord)` on the `NavigationStack`. Preview passes `.today`.
- Callers: `TodayView.swift:145` `entryPoint: .today`; `WordListView.swift:123` `entryPoint: .dictionary`;
  `ScannerView.swift:275` `entryPoint: .scanResult`.
- `Remember/Views/Practice/ListeningPracticeView.swift:64` and `:129`: `beginPracticeSession(.listening)` ->
  `beginPracticeSession(format.practiceMode)`.
- `Remember/Views/Games/GamePickerView.swift`: `.logsScreen(.games)` on the body root.
- `Remember/Views/Components/ScreenLogging.swift`: `logsScreen(_ screen: AppScreen, _ properties: [LogKey: LogValue] = [:])`
  logs `[.screen: .name(screen)].merging(properties) { $1 }`; existing callers unchanged.
- `Remember/Views/Catalog/CatalogSetView.swift`: `.logsScreen(.catalogSet, [.catalogSet: .name(set.rawValue)])` on the body root.
- `Remember/Views/Practice/FlashcardsView.swift:92` and `:145`: `beginPracticeSession(session.practiceMode, set: session.replacementSet)`
  (`replacementSet` is the key for `.set`, nil otherwise).

### Docs
- `docs/architecture.md` › Analytics: replace the last two sentences with the naming convention (5 bullets from
  "Naming convention") and the "Final event catalog" table plus the "How to read" paragraph. Keep the PostHog
  setup sentences. No other doc change.

## Reuse

`AppLogging`/`AppLog.shared`, `LogValue.name(_ RawRepresentable)`, `logsScreen`, `ProductAnalytics.eventName`,
`AppLogQueue` forwarding (unchanged), `ScannedTextTokenizer.words(in:)`, `FlashcardSession.practiceMode` pattern,
`AppLogSpy` and the `AppLog.shared` swap used in `TranslatorLoggingTests`. No Theme/Components change.

## Data compatibility

- No SwiftData change. No Supabase migration: `app_logs.event` is checked only by the pattern, all new names match it.
  `supabase/tests/*.sql` use `word.added`, which is unchanged.
- Rows already queued on disk (`AppLogQueue` file) with a renamed/removed event fail to decode and are dropped one by
  one (`testUnreadableEntryDropsOnlyItself`); acceptable pre-release. Old app_logs rows keep old names.
- PostHog: earlier dev events keep old names; insights on renamed events must be re-pointed (manual).

## Verification

Unit tests (RememberUnitTests):
- `ProductAnalyticsTests`: update `stayInAppLogs` (remove `.wordRemoved`); mapping test uses
  `.studyDayPlanDone -> "today_plan_completed"`, add `.scanOpened -> "scan_opened"`; NEW
  `testEveryEventMatchesTheServerPattern` over `LogEvent.allCases`; NEW `testRenamedEventNames` asserting the 12
  renamed raw values and the 5 new ones.
- `AppLogTests`: sync list `sync.linked` -> `sync.account_linked`; workspace list -> `language.added`,
  `language.switched`, `language.deleted`, `language.restored`; `study_plan.changed` -> `study_plan.daily_minutes_changed`.
- `AppLogQueueTests:87`: expected capture `today_plan_completed`.
- `StoreLoggingTests`: scan toggle asserts `entry_point=scan_result`, `new_word`; un-save asserts `in_folder`
  (true with a folderID, false without); `toggleInserted = false` (existing word put into a folder) logs
  `word.added` with `new_word=false`; `addInserted = false` (Add-word merge) logs `new_word=false`; topic events
  use key `topic` and assert entry_points.
- `ScanWordStoreTests` (or the existing SwiftData repository tests): `add` returns false for an existing word,
  `toggle` reports `insertedWord=false` for an existing word in folder mode; `CatalogWordStore` adopt path -> `insertedWord=false`.
- `DailyStudyStoreTests`: begin logs one `practice.session_started` with mode; second begin while running logs nothing;
  begin with `set` -> started and finished (after one answer) both carry `catalog_set` = `a1.food`; without `set` the key is absent.
- `ListeningQuestionTests`: `ListeningFormat.practiceMode` mapping (4 cases).
- `AddWordDraftTests` (swap `AppLog.shared` to `AppLogSpy`, restore in `defer`): two successful translations
  (setSource twice) log exactly one `translation.completed` with `screen=add_word` and language codes; a throwing
  translator logs none;
  `logProperties[.entryPoint]` equals the init value.
- `ScanResultDraftTests`: one `translation.completed` with `screen=scan_result`, `count` = `words.count`, not one per
  word.
- `QuickActionTests`: `takeScanRequest(isPresenting: false)` logs one `scan.opened entry_point=quick_action`;
  `isPresenting: true` and no pending action log nothing.
- `ReminderStoreTests`: `reminders.toggled` with `source` on off->on and on->off; none when only the time changes.
- Search for remaining compile errors from `quickActionUsed` (tests and `QuickActionTests`).

E2E: none; no user-facing flow changes (AddWordView gains a parameter only). PR: shared code (Stores, Services,
ProductAnalytics) -> no `e2e:` label (all shards run in CI).

Build: `xcodebuild ... -scheme Remember ... build` with zero warnings; `scripts/check-localization.sh` (no catalog change expected).

Manual checks: TestFlight/Release build -> PostHog Activity shows `scan_opened`, `scan_text_selected`,
`translation_completed`, `practice_session_started`, `word_added` with `entry_point`; re-point any saved
insights/dashboards (project 402183) that use `study_day_plan_done`, `study_plan_changed`, `sync_linked`,
`word_category_changed`, `word_folders_changed`, `translation_pack_download`, `reminders_permission`, `quick_action_used`, `workspace_created`, `workspace_switched`, `workspace_deleted`, `workspace_restored`.

## Risks

- `translation.completed(add_word)` counts sheets with a translation, not translation requests (intended).
- Changing two repository return types touches every `VocabularyRepository` conformer (app, logging wrapper,
  test fake); the compiler lists them.
- `screen.viewed` on pushed screens (games, catalog_set) re-fires when returning from a child screen (accepted
  over-count, as already documented for `logsScreen`).
- `practice.session_started` fires only when the screen has something to practise (begin is skipped for an empty queue).
- Event volume: the new AO events add roughly 5-15 events per active day per user; well within the 1M/month free tier.
- `ScanResultDraft.translate` runs again after the user edits the text: each edit-and-translate logs one more event (intended).

## Open decisions

None; all settled in Decisions (case names kept, PostHog-only navigation events, set id on, `language.*`, no scan method).

## Approval

2026-12-19 — approved by user.
