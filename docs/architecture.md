# Remember Architecture

Personal ru ↔ pl dictionary for iPhone, using SwiftUI and SwiftData on iOS 18+.
Optional Supabase account (Apple/Google); words and folders sync with the account
(offline-first, see Sync). Signed-in users upload
content-free diagnostics. Vocabulary is stored locally; web
translation sends entered or recognized text to an external service.

## Application Map

Paths below are relative to `Remember/` unless stated otherwise.

### Source layout

Layers stay at the top of `Remember/`; domain sub-folders sit inside them.

- `Models/` SwiftData models; `Stores/` observable stores views write through; `Theme/`;
  `Backend/` Supabase adapters (the only Supabase import).
- `Services/Data/` repository seams and implementations, SwiftData writers, word identity and
  value types; `Services/Workspaces/`, `Services/Language/`, `Services/Translation/`,
  `Services/Speech/`, `Services/Scanning/` (OCR), `Services/Practice/` (SRS, confidence,
  listening), `Services/Achievements/`, `Services/Sync/`, `Services/Account/`,
  `Services/Logging/`, `Services/Catalog/` (word catalog), `Services/UITestSupport/` (DEBUG UI-test mode).
- `Resources/Catalog/` the bundled word catalog (JSON, domain data, never localized).
- `Views/RootTabView.swift` plus `Views/Today/`, `Views/Dictionary/`, `Views/Practice/`, `Views/Workspaces/`,
  `Views/Account/`; shared views in `Views/Components/`.
- Tests stay flat in `RememberTests/` and `RememberUITests/` (several tests locate the repo
  root relative to their own file).

| Area | Files and responsibilities |
| --- | --- |
| Startup | `RememberApp.swift` creates a model container for `Word` and `WordFolder`, injects the shared folder, daily-study and achievement stores, and presents `RootTabView`. |
| Navigation | `Views/RootTabView.swift`: Today (selected on launch) and Dictionary tabs (Achievements is pushed from Today), root `AppleTranslationHost`, `AchievementTracker`, `WordSavedHaptic` (the word-saved haptic, active-workspace word count, silent on a workspace switch) and `achievementBanner()`. `Views/Dictionary/ScanFlowHost.swift` (`.scanFlow`) owns the scanner cover, the `ScanResultView` sheet, the 0.4 s hand-off, the UI-test prefill and the Home Screen quick action at the root: `QuickActionStore.takeScanRequest(isPresenting:)` takes the request over whichever tab is showing and drops it while something is presented. |
| Data access | Protocols `VocabularyRepository`/`FolderRepository` (`Services/Data/DataRepositories.swift`) and `AchievementStateRepository`/`DailyActivityRepository` (`Services/Data/ProgressRepositories.swift`). SwiftData implementations (`Services/Data/SwiftDataRepositories.swift`, over `ScanWordStore`/`FolderStore`) and UserDefaults implementations are built in `AppResources`. Views write through `Stores/VocabularyStore.swift` and `Stores/FolderLibraryStore.swift`; `Services/Data/WordIdentityBackfill.swift` assigns `Word.uuid`. |
| Persistence | `Models/Word.swift`: Russian/Polish pair, source language, persisted category, creation date, last card grade, adaptive knowledge tier and SRS state; alongside the `WordFolder` model for custom study packs. |
| Dictionary | `Views/Dictionary/WordListView.swift`: creation-date `@Query`, search in both languages, deletion, add presentation and the empty state that points to Today; `Views/Components/FloatingActionButtons.swift`: the floating scan and add buttons shared by Today and Dictionary (and the scroll bottom margin); `Views/Components/KnowledgeTierBadge.swift`: compact confidence indicator reused by dictionary, scanner chips and practice prompts. |
| Adding words | `Views/Dictionary/AddWordView.swift` and `Stores/AddWordDraft.swift`: source/translation draft, 600 ms debounce, editable translation and category/folder selection; saving through `ScanWordStore.add`. |
| Translation | `Services/Translation/TranslationService.swift`: `Translator` facade; implementations in `AppleTranslator.swift`, `MyMemoryTranslator.swift`, `TranslationProviderFactory.swift`. `Services/Language/Language.swift` is the central descriptor table (10 languages a stored workspace may use: names, speech/OCR/provider codes, Apple identifier, script, case rule; the wizard offers only `studyOrder` pl/en/de and `translationOptions(for:)` (ru, uk, then the other study languages), plus the languages of soft-deleted pairs so they can be restored) and `LanguagePair`; `TranslationAlternatives.swift` parses, filters and merges extra translation candidates. `AppleTranslationAvailability` maps the pair's `LanguageAvailability` status to `OfflinePackState`; the wizard step "Download the official Apple translation?" (only for `supported`) and the Account "Offline translation" row start the download (`prepareTranslation`) from their own `.translationTask`, never the root host, and log `translation.pack_download`. |
| Camera and results | `Views/Dictionary/ScannerView.swift`: permission, VisionKit live line tap, transient frame capture/freeze, full-screen still-image OCR, tappable OCR text blocks with multi-select, and translation of all recognized text; compact bilingual quick-add cards and an explicit correction menu opening nested `AddWordView`. Captured images stay in memory only and can be retaken. `Services/Scanning/ScannedTextTokenizer.swift` recognizes text in the captured image, maps Vision bounds through aspect-fill, and groups/orders recognized items into stable blocks. |
| Practice | `Views/Today/TodayView.swift` (the Today tab): day card with the reviews/new split, camera card, Progress card, mode list (flashcards, quiz, adaptive listening; Listening feedback shows `term — translation`) and the Achievements row; the session screens stay in `Views/Practice/`; `Services/Practice/KnowledgeProgressService.swift`: shared per-word confidence and typed-answer scoring; `Views/Practice/ListeningPracticeView.swift`/`Services/Practice/ListeningQuestion.swift`: audio recognition choices, translation input and audio dictation selected by confidence; `Stores/DailyStudyStore.swift`: atomic word-confidence and local daily activity updates; `Services/Practice/DailyPlan.swift`: the daily new-word goal rules (pure); `Services/Practice/SRSEngine.swift`: FSRS card scheduling (through `FSRSScheduler`) and last card grade; `Services/Practice/GuidedSession.swift` + `Views/Practice/TodaySessionView.swift`: the guided Today session; `Services/Practice/QuizQuestion.swift`: quiz question generation; `Services/Practice/FSRSMigration.swift`: one-time SM-2 to FSRS conversion; `Models/ReviewLogEntry.swift`: the append-only review log. |
| Games | `Services/Games/` (pure: `GameKind` registry, `GamePool`, `GameDeck`, the three round engines, `GameResult`, `GameRecords`, `GameClock`), `Stores/GameStore.swift` (records, config, finished-round hand-off, log), `Stores/GameRoundSession.swift` (one running round), `Views/Games/` (Today card, picker, `GameScreen` host, `GameRoundView`, the three game views, the result). See Games below. |
| Achievements | `Services/Achievements/Achievements.swift`: metrics, definitions, catalog and pure evaluator; `Services/Achievements/AchievementLedger.swift`: lifetime practice counters and events; `Stores/AchievementStore.swift`: unlocks, banner queue (`recordNextUnlocksSilently` skips banners for unlocks caused by just-pulled vocabulary); `Views/Practice/AchievementsView.swift` plus `Views/Components/Achievement*.swift`. |
| Speech and styling | `Services/Speech/SpeechService.swift`, `Views/Components/PronounceButton.swift`: system speech; `Theme/Theme.swift`: dynamic colors and cards. |
| Backend | `Backend/`: remote backend code, kept apart from `Services/`; the only place that imports `Supabase`. `SupabaseConfiguration.swift` (URL, publishable key, OAuth redirect), `SupabaseClientProvider.swift` (lazy client, no SDK logger), `SupabaseAuthBackend.swift` (native SDK OAuth), `SupabaseLogUploader.swift` (app_logs inserts), `SupabaseFeedbackBackend.swift` (feedback row, `feedback` bucket uploads, completion), `SupabaseSyncRemote.swift` (PostgREST transport of the sync engine), `RemoteRecords.swift`/`RemoteMergePolicy.swift` (DTOs, validator, merge rule). Schema: `supabase/migrations`, tests: `supabase/tests`. |
| Account and logs | `Stores/AuthStore.swift` over `Services/Account/Auth.swift` (`AuthBackend`; `StaticAuthBackend` for previews/UI tests); `Views/Account/AccountView.swift` from the Словарь toolbar. `Services/Logging/AppLog.swift` (typed events) and `Services/Logging/AppLogQueue.swift` (on-disk queue, uploads while signed in, flush on threshold/sign-in/sign-out/background). Stores take an `AppLogging`; static services use `AppLog.shared`. `Stores/SyncStore.swift` owns sync triggers, status and linking (see Sync). **Account deletion:** `AuthStore.deleteAccount()` calls `AuthBackend.deleteAccount()` (the `delete-account` Edge Function via supabase-swift `functions.invoke`; failures map to `AccountDeletionFailure` domain/code). For an Apple identity the backend first re-runs the Apple web sign-in and sends `session.providerRefreshToken` as `apple_refresh_token`; a cancelled sheet keeps the account silently, a different Apple ID signs out locally and throws `AppleAccountMismatch` (own message, logged as domain/code). Hooks set in `AppResources`: `beforeAccountDeletion` → `SyncStore.suspendForAccountDeletion()` (no cycle runs during the request), `afterAccountDeletion(deleted)` → `finishAccountDeletion` (deleted: resets `sync.v1` to `SyncState()`; failed: resumes sync). On success the store signs out locally without the final sync or log flush, drops the deleted account's queued log rows (`AppLogging.discardPending`), shows the calm notice and logs `auth.account_deleted`. Local words are never touched. **Support and feedback:** Account has a Support section: `Feedback` opens `Views/Account/FeedbackView.swift` (a sheet over Account that survives the sign-in state change; signed out it shows the sign-in prompt) and `Privacy policy` opens `SupportLinks.privacyPolicy` in Safari (`/ru/` page when the UI language is Russian). `Stores/FeedbackStore.swift` owns the session draft (kept while the sheet is closed, dropped by `signedOut()` via `auth.onAccountChange`, empty after relaunch; temp video files are deleted with it) and the send pipeline create row → upload missing slots → complete, with retry from where it stopped (`Submission`: id, row created, uploaded slots) and a fresh id after any edit; a server `23514` is `.rejected` (no retry). `Services/Feedback/`: `FeedbackDraft` (limits, Unicode-scalar clamp at 2000 like Postgres `char_length`, slot assignment), `FeedbackMediaProcessor` (ImageIO: screenshots re-encoded as JPEG ≤ 2048 px with all metadata dropped; videos > 15 MB rejected, uploaded unchanged), `FeedbackContext` (app/build, OS, device model, locale, UI language, pair codes), `FeedbackSubmitting` (+ `StaticFeedbackBackend`). Logs `feedback.sent` (`category`, `count`) / `feedback.failed` (`operation`, `count`, `reason`), never text, names or paths. |
| Build | Root `project.yml`: XcodeGen, application, `RememberTests` and `RememberUITests`, iOS 18.0, Swift 5.9. Schemes: `Remember` (app), `RememberUnitTests` and `RememberE2E` (UI tests, parallel classes). CI: `.github/workflows/ci.yml`. Swift package `supabase-swift` (product `Supabase`, exact 2.55.7; needs Xcode 16.3+). |

## Data Flows

**Startup:** `AppResources` constructs and retains the `Word`/`WordFolder`
`ModelContainer` before constructing `DailyStudyStore`. Restoring Codable
`PersistentIdentifier` values requires those entity types to be registered first;
SwiftData can terminate the process rather than throw when that precondition fails.
The app injects that same container into its scene. Previews use ordered in-memory
resources with separate defaults, never the user's daily activity. After the
container opens, `WordIdentityBackfill.run` assigns a unique `Word.uuid` to rows that
lack one (earliest `createdAt` keeps a duplicated uuid); failures are logged and
`VocabularyStore` retries lazily through `ensureIdentity` before a word-targeted write.

**Deletion:** dictionary rows expose a red «Удалить» swipe action, which soft-deletes
the exact word globally (`VocabularyStore` → repository → `ScanWordStore.delete`,
setting `deletedAt`/`updatedAt` in an isolated, explicitly saved context). Tombstones
stay in the store and are excluded in memory by `isActive`; re-adding the same pair
inserts a new row with a new `uuid` and clean progress. Errors remain at screen level. Custom folder rows in
the shared picker expose the same action followed by a named confirmation;
`FolderLibraryStore.delete` refreshes the catalog and clears invalid selections.
Removing a folder soft-deletes it, strips its id from every word and preserves
vocabulary, SRS and other folder memberships.

**Adding:** input → `LanguageDetector` → `Translator` → editable translation →
`Word` → SwiftData → dictionary/training `@Query` updates. Pair fields always
follow their languages regardless of input direction. After the debounce, gated input
(one line, at most 4 words and 60 characters) also fetches alternatives in parallel
(MyMemory `matches`); they appear as «Варианты» chips, never delay or
replace the primary translation and are not persisted. These screens use the
views through `VocabularyStore` → `VocabularyRepository` → `ScanWordStore`, which saves explicitly
in an isolated context.

**Voice input:** Add Word starts `SpeechRecognitionService` only from its
microphone button. Native Speech/AVAudioEngine recognition uses Polish (`pl-PL`)
and requests microphone/speech permissions at first use. Partial transcripts stay
in an ephemeral draft; final or explicitly stopped recognition commits once to
the editable source. `AddWordDraft` owns debounced translation and revision guards;
identical dictated text also restarts a cancelled translation. Cancellation and
failure preserve the typed pair and resume a missing translation when appropriate.
Dismissal/background cancels capture; permission-dialog inactivity does not.
Capture resources and stale callbacks are invalidated at every terminal state;
Stop has a bounded finalization wait. Pronunciation reapplies playback audio
configuration after capture. Audio may be processed by Apple; committed text
uses the existing translation providers. No audio or transcript history is stored.

**Scanning:** tap a recognized line while live or freeze the current frame with VisionKit `capturePhoto()`. The scanner then stops and is removed from the view hierarchy; Vision `VNRecognizeTextRequest` analyzes the captured UIImage itself. The still fills the screen while tappable OCR text-block bubbles let users select/deselect several blocks, or translate all still-image OCR text. Selected blocks stay accented and a compact count/translate action lets users revise their selection before translation. Vision's normalized bottom-left bounds are converted to top-left image coordinates and mapped through the image's aspect-fill scale/crop into the full-screen viewport; observations cropped entirely outside the displayed image are omitted. Text blocks group nearby OCR lines with a three-line cap so dense pages remain selectable; each ID derives from sorted member observation UUIDs, so state recomputation keeps selection stable. The still and OCR results remain in screen memory; retake clears both and resumes the live camera. No image is saved to Photos or disk. Verify image orientation/crop alignment on a physical device because the captured still and live preview may frame slightly differently. Selected blocks and lines are ordered top-to-bottom/left-to-right and joined with newlines; repeated OCR observations remain separate. The scan dismisses the camera and presents `ScanResultView` after 0.4 seconds, translating the text and each unique word sequentially.
Chips show original, translation and category. With no destination folder, tapping a ready card toggles its pair in the dictionary: add, remove, then add again.
The saved state shows a checkmark and an explicit removal hint. Removing a word also
removes its SRS progress; re-adding starts a new record. `Services/Data/ScanWordStore.swift`
uses a fresh context for each operation, normalizes pair lookup with `Word.matches`,
and rolls back only that operation on failure. It does not save or roll back unrelated
pending edits in the screen context.
The source is an editable multiline field preserving punctuation. On first display,
OCR line-wrap hyphenation is joined only for an ASCII or soft hyphen directly between
letters across LF/CRLF; compound hyphens and dash punctuation remain untouched.
Edits debounce a new sequential translation and invalidate older requests by revision,
so late results cannot replace the current text or loading state. An explicit
word-correction menu opens `AddWordView(initialText:)`; scan translation pauses while
that sheet is open and resumes on dismissal. Closing either screen cancels its
translation work. Translation failures can be retried.

**Categories:** `Services/Data/WordCategory.swift` assigns one of seven topics using
exact normalized Russian/Polish keyword matches, falling back to Other. This is a
small local vocabulary, not semantic classification; inflections may be unrecognized.
`Word.categoryRawValue` has a declaration-level Other default for existing stores;
new words are classified automatically unless a manual override is supplied.
Categories can be changed through a chevron menu inside each scan card (including
saved words), in the add form, or through the dictionary row's category menu.
A horizontal category/count strip filters the dictionary alongside text search.

**Practice:** scoped session snapshot → reveal answer → rating → apply SRS and
explicitly save the same `Word` → record daily activity. The saved card grade
selects the listening practice format from the shared confidence tier: tiers 0–1
play a Polish word for four-choice recognition, tier 2 asks for Polish spelling
from a Russian prompt, and tier 3 plays the Polish word for dictation. Every
quiz/listening/typing answer moves the ring through `KnowledgeProgressService.apply(_:exercise:to:)`
by the coefficient table `PracticeExercise.steps` (quarters of a tier on
`gameTierQuarters`/`gameTierBase`, the remainder carries across kinds and games, bounded
0…3): quiz and listening choices ±0.5; dictation +1, −0.5 for a wrong answer with similarity
> 50 %, else −1; typing (the translation task) +1, −0.25 / −0.5. A new practice adds one
`PracticeExercise` case and its row. Flashcard self-ratings set the tier directly. Existing records derive an initial tier from
their saved card grade or SRS state. `DailyStudyStore.review`
restores only that word's prior SRS fields if saving fails; the screen reports the
failure and does not advance. Each quiz question carries its source word's stable
identifier. Quiz/listening answers update confidence and daily activity together.
They also schedule due words (`SRSEngine.practiceGrade`): a correct answer on a due
word schedules like Good, a wrong one like Again (with the FSRS lapse rule), a typed soft
miss changes nothing (typo tolerance `softMatchThreshold` 0.7, FSRS only), and a not-due word's schedule and `lapseCount` are never changed
(a wrong answer still makes it pending, so the flashcard self-grade decides). A failed
save restores the word's prior confidence, FSRS/SRS and lapse state and leaves no log entry. Selecting an answer persists activity before local feedback;
Back retains accepted answers even in an unfinished quiz.
The 0.9-second transition is cancellable when leaving the screen. Quiz questions,
position and score remain session state.

**Guided Today session:** the Today hero opens `Views/Practice/TodaySessionView.swift` with
`FlashcardSession.today`: one workout of at most ten words (`DailyPlan.sessionSize`, `batchCounts`: reviews first, then free slots 50/50 own/catalog; the plan batch, or once the scope's plan part is empty the "Learn more" batch of further new words) under a persistent step header (`StepCapsules`
+ «Шаг N из M · stage»). Stages (`Services/Practice/GuidedSession.swift`, pure): flashcards (`FlashcardsView`
with `onStart`/`onFinish`; it hands over only when no card is left and no undo banner is up), then
Викторина (`QuizView`, only when the pool of scope words plus graded words is at least 4), На слух and
Написание (both `ListeningPracticeView`), then a summary. There is no screen between stages; Back leaves
at any point. The reinforcement words are the distinct words graded in the cards (new first, then the
worst grade, at most 10). They run through `PracticeRun` (`wordIDs`, `format`, `finish`). Написание is the
forced `ListeningFormat.typing` (the translation task); На слух is `.audio` (four choices at tiers 0–1,
else dictation), so the two never repeat each other. Reinforcement answers use
`recordPracticeAnswer(affectsPlan: false)`: they move the knowledge ring exactly like standalone
practice (same table, `updatedAt` bumps), and add to the review log (`affectsSchedule = false`), the daily
answer totals and achievements `.answer`. No FSRS change and no completed, pending, quiz-completed,
introduced, due-today or game-list change, so the hero counts come from the cards only. A word can reach
tier 3 within one session. `QuizQuestion` lives in `Services/Practice`. The summary adds a «Сегодня» card (`DayProgressCard`): the `MarkerProgressBar` of the whole workspace plan (`dayStatus`) from the value at session start to the value at the end (`DailyPlan.dayCard`; no animation with Reduce Motion). Practice screens (guided session, flashcards, quiz, listening) hide the tab bar with `.toolbar(.hidden, for: .tabBar)`. Listening feedback shows `term — translation` after every answer (`ListeningQuestion.answerWithTranslation`).

**Study progress:** `Services/Practice/StudyProgress.swift` (pure) turns a scoped word list into
the Today «Прогресс» card: learned (`KnowledgeProgressService.isLearned`: knowledge ring at tier 3, the one "learned" measure) / learning /
new (never practiced: no repetitions, grade or tier) counts, a forecast of not-due words (tomorrow = due before the end of tomorrow, week = before the
start of day 8) and the hard words (`lapseCount >= 6` and not learned). Every count starts from
`WorkspaceScope.words(...)` and `FolderStore.words(...)`. Hard words open a flashcard session
(`FlashcardSession.hardWords`); the Today folder sheet shows learned/total per folder.

**Daily progress:** the app-scoped observable `DailyStudyStore` stores the local day
and unique completed/pending `PersistentIdentifier` collections, today's quiz successes,
and answer events as Codable data in UserDefaults. Successful flashcard and quiz
answers add unique daily completion. Any success today (a flashcard Hard/Good/Easy or a
correct quiz/listening answer) exempts that word from today's remaining practice until
local midnight, even if FSRS makes it due again sooner, so the bar never goes backwards;
a new same-day session does not offer it either. A later wrong quiz answer or "Не помню"
removes all completion/exemption and keeps the word pending (pending always wins). A later
success clears pending. The flashcard session also appends "Не помню" words for another
attempt during their ten-minute FSRS (re)learning step.
The training ring counts existing words in the selected folder: completed today
(answered correctly and not pending) versus remaining (pending, or due and not answered
correctly today). The word keeps its FSRS due date and shows up the next day as overdue.
Daily answer/correct/error
statistics count every answer from either mode, independently of unique-word completion.
Both counters use the current existing folder scope. New optional fields decode
existing v1 completion and pending state without inventing historical answer counts.

**Study plan goal:** `Workspace.dailyMinutes` (5/10/20/30, nil = no plan; synced) sets a daily new-word goal
through the pure `Services/Practice/DailyPlan.swift`. It is a goal, never a cap: nothing is blocked or hidden
beyond it, and Dictionary, quiz and listening are unchanged. With a plan, `DailyStudyStore.reviewWords(for:plannedNewWords:)`
keeps due and pending reviews as today and limits never-reviewed words to the planned count, oldest first
(`createdAt`, uuid). The day's plan is slot based, one per workspace, shared by every folder (`DaySlots`, optional `DailyActivity.slots`, so older stored activity decodes). N = the load in minutes. `DailyStudyStore.ensureDayPlan` pins on the day's first plan computation the slots as N words in total (`DailyPlan.slots`): reviews due at that moment and new words available (never-reviewed words, words introduced today, catalog entries with «Все») each take half (`floor(N/2)` reviews, the odd slot is new), and the spare of a short side goes to reviews first, then to new words, so M = reviewSlots + newSlots <= N; both are re-pinned when the goal changes. `newSlots` only grows (up to N - reviewSlots), and only while the plan is not complete; `reviewSlots` never change after the pin, so a review that falls due later is off-plan. It is an event (hero appears, scene active, workspace/goal/word-count change, guided session appears) and writes only on change; `body` never pins: `dayStatus` is a pure read that returns the pinned slots, or the same numbers computed without storing before the pin. There is no backlog rule (80 due at 30 min plans 15 reviews and 15 new). Progress fills slots, not words: `reviewsDone` counts distinct non-new words answered correctly today while due (`dueTodayAnsweredIDs`: a flashcard Hard/Good/Easy or a correct quiz/listening answer on a word due today), `newDone` the words learned today in any folder (`introducedIDs`, catalog included); N = `min(reviewSlots, reviewsDone) + min(newSlots, newDone)` and M = `reviewSlots + newSlots` (`DailyPlan.slotProgress`), so off-plan work never moves the bar. «Не помню» or a pending word moves that word out of done (N - 1); reinforcement never counts. `plannedNewWordCount(goalMinutes:words:)` (the goal minus the words introduced today) stays the scope helper of the uncapped `.review` session; `todayPlan(slots:)` uses `newSlots` minus the introduced words (`openNew`). `DailyStudyStore.planSplit(for:plannedNewWords:)` and `progress` stay the scope helpers (completed today plus remaining) for the `.review`/`.set` scopes; the hero capsules show the pinned slots (reviews, new) and add up to M. The hero numbers always come from `DailyStudyStore.dayStatus` over the whole workspace (plan, progress, split), whichever folder is selected: a folder only narrows the session (`scopePlan`: no quota, no intros; its new words fill the shared open new slots). A hero tap opens `FlashcardSession.today`, which serves one batch of at most 10 words (`DailyPlan.sessionSize`) from one function (`nextBatch`, behind `batchKind` and `sessionPlan`), in order: (1) `.plan`: the open review slots (pending first, then the most overdue; reviews due after the pin are not plan reviews; pending new words are served and take no review slot), then the open new slots split 50/50 by `batchCounts` (with a catalog); the most overdue means words that are not ring-learned first (`reviewBatch`), ring-learned ones last; in a folder scope the plan and off-plan batches are topped up with the folder's new words up to 10 even when the quota is used up; (2) `.offPlan`: due reviews beyond the slots and pending words outside the plan (never-reviewed non-pending words are excluded); (3) `.extra`, the «Учить ещё» batch: up to 10 further never-reviewed words (50/50 with catalog words and further entries with «Все»; folder-only in a folder); (4) `.none`: free practice. `DailyPlan.heroAction` picks the label from the kind (Начать / Продолжить / Учить ещё / Свободная практика, no counts; `.offPlan` is «Продолжить»). The guided done card shows «+K сверх плана» once the plan is complete (`DailyPlan.dayCard(…gradedCorrectly:)`). `FlashcardSession.review` (the Flashcards mode row) stays uncapped. The plan is always on: a workspace without a stored plan uses the 10-minute default (`WorkspaceStore.Option.goalMinutes`; the stored field and sync stay nil), so there is no «set up your plan» card.
Persisted ID collections use equality-based arrays, retaining the old Set JSON
format: decoded SwiftData IDs can compare equal to live model IDs while producing
different hashes, so hashed membership is unsuitable for matching restored activity.
The Today plan is fixed for the day by its pinned slots (new due words are off-plan); `progress`/`planSplit`
for the `.review`/`.set` scopes still follow the current review workload, not a percentage of language knowledge. Deleting vocabulary or changing
folder memberships changes the live scope without changing stored vocabulary.
An empty workload has zero progress, while a nonempty completed workload is full.
Daily activity resets on the local calendar day; progress reads are pure and
ignore stale days, while appearance/foreground/review events refresh persisted
state. Training recomputes time-based status periodically. Free practice of up to
ten random scoped words remains available when none are due or pending.
Session progress counts answers (including retry attempts); the completion screen
separately reports unique words and total answers.

### Daily progress and word games

- `DailyActivity.gameMissedIDs` (optional, day-scoped) lists the words missed in a game today, in miss order.
  `nextBatch` leads with them (`DailyPlan.leadingGameMisses`, at most 10 words, `.none` becomes `.offPlan`); it is a
  separate list on purpose (not `pendingIDs`: that would change completion and slots). In the whole-workspace scope
  every miss leads, in a folder scope only that folder's misses (the rest lead once the filter is cleared). A
  plan-affecting answer (flashcards, quiz, listening) takes the word off the list; reinforcement does not, but reaching tier 3 (credit) also takes the word off the list.
- `DailyActivity.gameMasteredIDs` (optional, day-scoped) is the live green credit: words that reached knowledge tier 3
  through any practice answer (quiz, listening, dictation, typing; standalone or guided reinforcement) or a game (`creditGreen`, shared by `recordPracticeAnswer` and `recordGameRound`). `dayStatus` adds the credits not already counted by a slot to the slot progress, capped at M
  (`DailyPlan.creditedProgress`); the excess is `DayStatus.gameBeyondPlan`. The credit is sticky until midnight (losing
  tier 3, turning pending or free practice does not remove it; a word is never counted by both a slot and a credit).
  A credited, non-pending word is skipped by today's batches but keeps its FSRS due date.

### Games

- **Registry:** `GameKind` (`trueFalse`, `timedPairs`, `memory`) carries title, symbol, score order, default config and
  `makeRound`, which checks `GamePool.isPlayable(for:)` first and returns a typed `GameSetupError`.
- **Pool and deck:** `GamePool` is targets (prompts, misses, correct ids) plus filler (distractors and refills only),
  deduped on normalized term/translation; every correctness, distractor and board check compares meaning sets
  (`GameMeaning`, split on `,` and `;`). `GameDeck` draws targets first, avoids repeats and meaning conflicts, and gives
  non-consuming distractors. The pool is the whole active workspace (minimum 6 words); with a Today folder filter on, the folder's words are targets and the rest of the workspace is filler.
- **Engines:** `TrueFalseRound`, `TimedPairsRound` and `MemoryRound` are value types; every time is passed in. All timers
  read an injected `GameClock` (`SystemGameClock`, `FrozenGameClock`, `ManualGameClock`); view-side feedback delays are
  cancellable tasks and never use it. `GameRoundSession` (per round, `@Observable`) forwards intents, runs a 100 ms
  tick with a `tick(at:)` seam and reports the end exactly once; `GameRoundView` is host-agnostic (pool, config, clock in;
  `GameResult` or `GameAbandon` out).
- **Records:** `GameRecordBook` (UserDefaults `games.records.v1`, version 1) keeps the best and the last 7 results per
  workspace and game; a closed round records nothing.
- **Hybrid rule with FSRS:** a game never grades a card, never calls `SRSEngine` and never changes `dueDate`, stability,
  interval or lapses. `DailyStudyStore.recordGameRound` is the only write: one net quarter step per word per round
  (wrong or timeout wins), the miss list and the green credit, one change signal per round, full rollback on a failed save.
  Memory gives no misses and no knowledge change.
- **Knowledge steps:** each net step is ±0.25 tier (`gameStepQuarters`, `KnowledgeProgressService.applyGameStep`)
  through the same mover as practice answers (bounded 0…3, a step past a bound is dropped). The accumulator is
  `Word.gameTierQuarters` with `gameTierBase`, shared with quiz/listening/typing (their remainders carry);
  flashcard grades, `markKnown` and sync pulls set the tier directly, and a base that no longer matches the tier reads as stale (0), which also
  neutralizes older clients that change the tier without the counter. A changed tier or counter bumps `updatedAt` once.
  Both fields sync with the word (last-write-wins).
- **"Green" in games** means knowledge tier 3 (the ring), the same as the Progress card's «выучено» (`isLearned`). Flashcard Good/Easy move the ring one step (below 2 -> 2, 2 or 3 -> 3), so tier 3 takes two answers; quiz, listening, typing and game moves follow the coefficient table.
- **Future hooks:** `GamePool.make(targets:filler:)` for a guided stage or weak-word decks, `GameConfig.startLevel` for
  workouts, `recordGameRound` for any host. A finished game counts as a study day for the streak.

### Word catalog

- **Format.** `Resources/Catalog/catalog-concepts.json` (concept id, level, topic = `WordCategory`, part of
  speech, rank), `catalog-terms-<pl|de|en>.json` (term, optional example) and
  `catalog-glosses-<ru|uk|en>.json` (gloss, example translation). Strict, version 1: unknown keys, levels, topics,
  parts of speech and duplicate ids are errors (`CatalogLoader`; `scripts/check-catalog.sh` mirrors the rules in
  CI). A pair joins by concept id (`CatalogLoader.join`); a concept missing on either side is skipped. When the translation has no gloss file (pl/de), its term file serves as the gloss. Concept ids
  never change. Loading sits behind `CatalogSource` (`BundleCatalogSource`; a server catalog could be another source).
  `CatalogStore` (Stores/, root environment, read-only) loads once in `init` and caches the join per pair.
- **Planner.** `CatalogPlanner` (pure) orders by level, selected topics first, then rank. An entry is never offered when
  any word row of the workspace (active or soft-deleted) carries its `catalogEntryID`, or when an active word has
  the same normalized term (German: article-insensitive). Only words the user met become `Word`s.
- **Plan math.** The planned new words (`openNew` = the pinned `newSlots` minus introduced today)
  are shared 50/50 between catalog entries and the user's own never-reviewed words by the pure
  `DailyPlan.splitNewWords`: the catalog's half is `floor(goal / 2)` (own words get the odd slot), with per-day
  accounting (catalog target = that half minus catalog words introduced today, capped by the remaining plan), so the
  day keeps its composition while it is worked through and a set session uses up the catalog half. A short side gives
  its slots to the other one. `DailyStudyStore.newWordQuota` builds the `NewWordQuota` (catalog = never-reviewed words
  with a `catalogEntryID` plus entries still available; own = the rest); `reviewWords(quota:)` picks the oldest words
  on each side; `catalogSlots(quota:)` = catalog quota minus met catalog words in the plan. Catalog entries count as
  remaining new words in the scope helpers `progress`/`planSplit`. `todayPlan` is the single computation for the Today hero and the
  session (planned, quota, intros, `catalogHasMoreBeyondPlan`); the entries closure is asked for `planned + 1`.
  The «Учить ещё» batch (`.today` after the plan) splits up to 10 further words with the same rule (extra catalog words first, then further entries); a folder has no catalog. Catalog entries join the
  plan for the whole workspace only: in folder scope there is no quota and no intros (the old oldest-first selection).
- **Session.** `DailyStudyStore.sessionPlan(_:…)` builds the session for `FlashcardSession` (`.review`, `.today`,
  `.hardWords`, `.set(key)`); the view only shuffles and builds the queue. `FlashcardQueue` (pure) alternates intro
  and plan word starting with an intro (`.interleaved`, the plan session) or lists every intro first (`.introsFirst`,
  a set session); items are keyed by `PersistentIdentifier` (sync adoption rekeys the uuid). "Learn" creates the word
  through `VocabularyStore.addCatalogWord` (`CatalogWordStore`, own context) and appends its recall card at the end;
  resolving goes through the view's `modelContext.model(for:)` because the `@Query` lags behind that separate
  context. An intro that another open session already met is skipped (`isIntroAvailable`, backed by
  `CatalogStore.isAvailable`) and stops reserving a recall slot. `total` = items + one reserved recall slot per open
  intro. "I already know this" queues the next entry of the same set in a set session, else of the whole catalog.
- **Sets.** Sets are virtual: `CatalogStore.setSummaries` lists every topic of the pair's catalog (empty
  ones too, `.other` last; for now every level shares the topic's set, keyed `a1.<topic>`, A1 entries first) with no `WordFolder` needed; the persisted set folder is still created lazily with the first
  met word. `CatalogSetProgress` (pure) maps each entry to at most one active word of the workspace (the word with
  its `catalogEntryID`, else the oldest word whose term matches, German article-insensitive, the same rules as
  `CatalogPlanner.metCount`) and derives the text status: no word = new, `isLearned` (ring tier 3) = known, otherwise learning. The Set screen (`CatalogSetView`) shows progress, the primary action from
  `DailyStudyStore.setAction` ("Learn set" when entries are available, "Review set · N" when only due words
  remain, a done line otherwise) and every word with its status; a tap opens a read-only preview. "Learn set" is a
  `.set` session: up to a goal-sized batch of that topic's intro cards, then the set's due words; graded words count
  toward today's plan. Today shows the sets as a carousel (selected topics, started sets, the rest; a vertical card at
  accessibility sizes) with "All ›" opening `CatalogSetListView`. Sets never filter the Dictionary. No schema change.
- **Known path.** `SRSEngine.knownState`: interval 21 d (`StudyProgress.learnedThresholdDays`) plus `KnowledgeProgressService.markKnown` (tier 3), FSRS memory
  derived by `FSRSMigration`, no review log. It is a deferred commit: `CatalogUndoController` writes the word when
  the undo window ends (4 s, 10 s with VoiceOver, `UITEST_UNDO_SECONDS` in tests), another known word replaces it,
  the session disappears or the scene leaves `.active`. Undo inside the window writes nothing, so no tombstone
  exists. `WordSavedHaptic` for a known word therefore fires when the commit lands.
- **Folder reload.** `FolderLibraryStore` reloads only on its own CRUD, a workspace switch and sync, so
  `VocabularyStore.onFoldersChanged` (wired in `AppResources`) reloads it when a catalog word created or attached a set folder.

## Achievements

Data flows one way: sources -> `AchievementMetrics` -> `AchievementEvaluator` ->
`AchievementStore` (unlocks) -> UI. Metrics are named integers (`AchievementMetric`).
Derived metrics (`AchievementMetrics.vocabulary`) are recomputed from Word/WordFolder
records and are retroactive; recorded metrics come from `AchievementLedger`
(lifetime answers, listening, perfect quizzes, finished games, streaks; a finished game extends the streak like an answer), updated by
`AchievementStore.record` after each accepted flashcard, quiz or listening answer.
Both persist nothing but `achievements.v1` in UserDefaults (unlock dates, ledger,
`didInitialSync`). Unlocks are permanent: falling metrics or deleted words never
revoke them, and removed catalog entries are ignored, not deleted. IDs are never reused.
The first sync after install/upgrade unlocks satisfied derived achievements silently;
later unlocks queue banners. `AchievementTracker` (root) syncs from `@Query` data and
scene phase. The store owns banner state (queue, one dismiss timer, announce-once), so
`.achievementBanner()` can be applied on the root, `AddWordView` and `ScanResultView`;
any new sheet that can save words needs the modifier too.
`recordNextUnlocksSilently` (set by `SyncStore` after a pull that changed vocabulary) is a
one-shot, in-memory, 10 s flag: the next `sync` that unlocks something records it without banner
or log.

To add: an achievement on an existing metric is one `AchievementDefinition` line in
`AchievementCatalog.all`; a derived metric is a new `AchievementMetric` case plus its
computation in `AchievementMetrics.vocabulary`; a recorded metric also needs a ledger
field (decoded with a default), an `AchievementEvent` and a call site; a new criterion
kind needs an `AchievementCriterion` case, an evaluator branch and a test.

## Study history

Per-day study history for the Account streak calendar. `StudyDay` (SwiftData, account-wide, one row per local
date; `id = StudyDayID.make(day:)`, `day` = `yyyy-MM-dd` from the device calendar at record time, never re-keyed)
holds `planDone`, `newWords`, `reviewedWords`, `gamesFinished` plus the usual `updatedAt` / `deletedAt` /
`serverUpdatedAt`. `DayKey` (Services/Achievements/StudyHistory.swift) is a civil date with integer math, so DST
and time-zone changes cannot move a stored day.

- Write points: `AchievementStore.record` for exactly the events that advance the streak (`.answer`,
  `.gameFinished`; not `.quizFinished`) calls `StudyHistoryStore.recordStudied` with the event's own `now`, the day's
  `DailyStudyStore.todayCounts` and the `planDone` closure wired in `AppResources` (`dayStatus(...).progress.isDone`).
  Everything goes through `StudyDayRepository.merge`.
- Merge rule everywhere (local, backfill, pull, server trigger): plan done OR, counters max; never decreases.
- Backfill: once per install (`studyHistory.backfill.v1`) days with local `ReviewLogEntry` rows become studied days
  (`planDone = false`); idempotent. Then `AchievementStore.reconcileStreak(silently: true)` raises (never lowers) the
  ledger from history; the unlocks that causes are silent.
- Sync: table `public.study_days` (migration `20261205120000_study_days.sql`, BEFORE UPDATE trigger
  `private.study_days_merge`), pulled after memberships and pushed before review logs. `applyStudyDays` bypasses
  `RemoteMergePolicy`; the push returns the merged server row (echo) which is merged into the local row before the ack
  stamps it clean. `SyncStore` reloads the store and reconciles the ledger on `studyDaysChanged`.
- UI: `StreakSection` in Account (cards + month calendar from `StreakCalendarMonth`); UI-test fixture `streakHistory`.

## Workspaces

A workspace is a language pair (studied `term` ← `translation`); its id is the uuid v5 of the pair
(`WorkspaceID`), so one pair is one workspace on every device. Words, folders, memberships, the daily ring
and practice are scoped to the active workspace (`WorkspaceScope`, in memory, `effectiveWorkspaceID`).
Achievements stay global. `Workspace.catalogTopicIDs` (synced as `workspaces.catalog_topics`) holds the preferred
catalog topics (`WordCategory.stableID`s in `allCases` order, never `other`; empty = all topics). It is set in
Account › Study plan › Topics (`StudyPlanTopicsView`, hidden for pairs without a catalog) and in wizard step
"Topics" (only for pairs with a catalog, so 5/4 steps); `WorkspaceStore.setCatalogTopics` logs `study_plan.topics_changed`.

- **Store.** `WorkspaceStore` is the single write entry point (create/restore, select, reorder, soft delete,
  input side of same-script pairs). `create` logs `workspace.created`, or `workspace.restored` when the pair
  revives a tombstone (`WorkspaceEnsureResult.outcome`). Changing the active workspace re-points
  `VocabularyStore`/`FolderLibraryStore` (`onActiveChange`). Deleting is soft: words and folders stay hidden
  and return when the pair is added again; the last active workspace cannot be deleted.
- **Plan.** `setDailyMinutes(_:for:source:)` (wizard, Account; logs `study_plan.changed` with
  `minutes` and `source`, a no-op for an unchanged value) and `create(term:translation:dailyMinutes:)`, which
  passes the plan through `WorkspaceCatalog.ensure` so insert, revive or an active row that differs is one save.
  The UI never clears a plan; the store and sync still accept nil.
- **Gate (`RootTabView`, `Services/Workspaces/WorkspaceGate.swift`).** No active workspace: `loading` while the session
  is restored (`AuthStore.unknown`), `waitingForAccount` while a signed-in, linked account's first workspace
  pull is running (`SyncStore.workspacePullFinished`, set after the pulled workspaces are loaded), else
  `needsSetup` = the first-launch wizard as a full-screen cover. One 10 s timer covers loading and waiting.
  A fresh install gets no workspace from `WorkspaceBackfill`; an existing install gets pl ← ru silently.
  A sign-in from the wizard's first step (`WorkspaceGate.restartsWaitAfterSignIn`: any transition into
  signed in while `needsSetup`) resets `setupShown`/`timedOut`, so the gate shows the loading view while the
  account's first pull runs, then opens the account's workspace or returns with a 3-step wizard.
- **UI.** `WorkspaceWizardView` (four steps on first launch while signed out: sign-in, studied, translation, daily load; three when signed in or from the «Новый язык…» sheet; `WorkspaceWizardSteps`), `.workspaceTitleMenu(words:)`
  on Сегодня and Словарь (inline title with the system `toolbarTitleMenu` chevron; the large-title menu has
  no chevron on iOS 26), `WorkspaceManagerView` («Языки»: select, reorder, delete with confirmation, add).
  A workspace switch dismisses sheets built with the old pair and resets folder/category/search filters.
  Same-script pairs show the «Ввожу на» control in `AddWordView` (remembered per workspace).
- **Fixtures.** `freshInstall`, `multiWorkspace`, `sameScriptWorkspace`, `dailyPlan` (goal 5, 6 new words, 1 review); sync state `remoteWorkspaces` (the German workspace has goal 20).

## Sync

Practice, game and guided-session screens (`defersSync()`) defer change-triggered cycles to session end
(`SyncStore.sessionDidBegin/End`, trigger `session_end`); background and sign-out still flush via `syncBeforeLeaving`.
`SwiftDataSyncStore` is an actor with a fresh context per step (a step whose rows were edited meanwhile saves nothing and
ends the cycle quietly), dirty rows are prefetched by a superset predicate, and the push phase builds its known ids once
(`pushPreparation`).

`public.workspaces.catalog_topics` (text[], allowlist CHECK: containment in the known topic ids, at most 16, no NULL
element), `public.words.catalog_entry_id` (concept id pattern) and `public.folders.catalog_set` (`<level>.<topic>`
pattern), migration `20261129120000_word_catalog.sql`. A new topic needs a new migration that replaces the topics
CHECK, together with the app. The client decodes topics as optional elements, rejects NULL elements, more than 16 items
and malformed ids (`invalidPlan`), keeps unknown well-formed ids verbatim, and rejects a set folder whose id is not
`CatalogFolderID.make` (`invalidID`). Two synced devices learning the same entry concurrently can produce two words with
the same `catalogEntryID` when their text differs; identical text is merged by the pair-key adoption. This is the
existing duplicate behaviour and is accepted; neither word is deleted.

`public.words.lapse_count` (migration `20261122120000_words_lapse_count.sql`, defaulted, CHECK >= 0)
syncs `Word.lapseCount`.
`public.words.game_tier_quarters` / `game_tier_base` (migration `20261202120000_words_game_tier.sql`, defaulted, CHECK ranges) sync the knowledge quarter accumulator (practice answers and games)
with the word (last-write-wins). `RemoteRecordValidator.validGameTier` never rejects a row: an out-of-range or inconsistent
counter becomes the defaults `(0, nil)`; push sends the validated values, pull sets tier and counter from the same row.

`public.words.fsrs_state/stability/difficulty/learning_step/last_review` (migration
`20261123100000_words_fsrs_state.sql`, nullable or defaulted, range CHECKs) sync the FSRS memory
(`Word.fsrs*`). `public.review_logs` (migration `20261123100100_review_logs.sql`, RLS owner-only,
insert and select grants only, no update/delete, no foreign key but `auth.users`) receives every
`ReviewLogEntry`: push-only for now (`SyncEngine.pushReviewLogs`, last in the cycle, batches of 200,
`INSERT ... ON CONFLICT (user_id, id) DO NOTHING`, a success marks the batch `uploadedAt`);
`prepareLink` clears `uploadedAt` so a re-link uploads everything again, and a word adopted under a
server id re-keys its not yet uploaded entries (uploaded ones are immutable). The pull is deferred to
the on-device optimizer follow-up. There is no backward compatibility with pre-FSRS builds: an old
build would ignore `fsrs_*` and overwrite schedules, so install the new build on every device.
Deploy order: apply both migrations to Supabase (separate authorization), run the security advisors,
then install the build. A pulled row with null `fsrs_*` (nobody reviewed it since) or an invalid block
gets a memory derived from its SM-2 fields (`FSRSMigration.derive`), local-only and clean, identical on
every device; there is no capability bump.

Workspaces, folders, words and memberships (with SRS state) sync with `public.workspaces`, `public.folders`,
`public.words` and `public.word_folders`;
achievements and daily activity stay per device. Local SwiftData is the source of truth and the
app works offline. Pieces: `Services/Sync/SyncEngine.swift` (one cycle), `Services/Sync/SwiftDataSyncStore.swift`
(the SwiftData side), `Services/Sync/SyncRemote.swift` (transport protocol, cursor), `Services/Sync/SyncState.swift`
(`sync.v1` in UserDefaults), `Backend/SupabaseSyncRemote.swift` (the only Supabase import),
`Stores/SyncStore.swift` (triggers, status). `InMemorySyncRemote` (DEBUG) serves unit and UI tests.

- **Cycle.** Every cycle pulls workspaces, folders, words and memberships (the foreign-key order), then
  pushes them in the same order, so a remote tombstone is seen before any push. A membership is pushed
  only when its word and folder are known synced (not held, not session-rejected). One cycle runs at a time; a trigger
  during a run schedules one follow-up. Triggers: sign-in/launch with a restored session, foreground
  (throttled to 30 s), 5 s after the last local edit (`LocalChangeSignal` from the three stores),
  background (inside a background task) and before sign-out (inside the 3 s bound), and the
  manual button in the account sheet.
- **Wire mapping (v2).** `workspace_id` (= `WorkspaceID`, the uuid v5 of `term>translation`; the server
  enforces it), `term` = `polish`, `translation` = `russian` (storage names), `entered_side` (`term` |
  `translation`) = `sourceLanguageCode` against the workspace's codes (an unknown code pushes `term`),
  `category` = `WordCategory.stableID`. Pulled text is stored with the per-language case rule
  (`Services/Language/LanguageCodes.swift`: only German keeps case). Workspace languages are validated against
  the supported list (`pl ru uk en de fr es it cs pt`); a word/folder whose workspace is unknown is
  held until it arrives. Text length counts Unicode scalars; interior tab/newline are allowed. Every
  upsert row encodes every key (explicit `null`s); the legacy columns no longer exist.
- **Memberships.** `FolderMembership` (id = `MembershipID`, a client-only uuid v5 of word and folder)
  mirrors `word_folders`; conflicts are per (word, folder). Removing one is a tombstone, adding it
  again revives it. A local or pulled word/folder tombstone tombstones its active memberships. A
  membership tombstone whose word or folder is unknown is skipped (`orphan_tombstone`), an active one
  is held. `Word.folderIDs` is frozen legacy storage, migrated once into memberships
  (`WorkspaceBackfill`, flag `legacyFolderIDsMigrated`).
- **Study plan column.** `public.workspaces.daily_minutes` (migration `20261128214520_workspaces_daily_minutes.sql`)
  is nullable with a CHECK of null or 5/10/20/30. A pulled row with another value is skipped
  (`RemoteRecordError.invalidPlan`, reason `invalid_plan`) and kept locally; mapping it to nil would let this client
  write null back. Apply the migration before installing the build: upserts that name `daily_minutes` fail
  against a database without the column.
- **Workspaces.** Ids are deterministic, so there is no workspace adoption. `RemoteMergePolicy` has one
  documented exception to «a remote tombstone with no local row creates nothing»: workspace tombstones
  are stored (clean), so words and folders of a workspace deleted elsewhere are stored hidden and come
  back when the pair is re-added.
- **Dirty tracking.** `serverUpdatedAt` on `Word`/`WordFolder` holds only a server `updated_at`, nil
  (never synced) or the re-link sentinel `Date.distantPast`; device time is never written to it.
  `isSyncDirty = serverUpdatedAt != lastModifiedAt` (equality, never ordering). After a push ack or an
  applied pull both `updatedAt` and `serverUpdatedAt` take the server time; an ack applies only if the
  row did not change during the request.
- **Server time.** A trigger (`private.set_server_updated_at`, `clock_timestamp()` truncated to ms, at
  least previous + 1 ms) assigns `updated_at`; clients never send it. Server hard deletes are revoked:
  soft delete (`deleted_at`) is the only deletion, tombstones are always pushed.
- **Cursor.** One cursor per table (four): `(updated_at millis, id)`; memberships use
  `(updated_at, word_id, folder_id)` (`SyncCursor.secondaryID`). A pull starts 60 s before it
  (out-of-order commits), filters `user_id`, orders by `(updated_at, id)` and pages by 500 with the
  keyset filter; the cursor is saved after each applied page. Content-invalid rows are skipped and
  counted and the cursor moves past them; their ids are held (`SyncState.heldIDs`, max 5 000) so the
  local copies are not pushed over a newer client's version. A foreign-owner row aborts the cycle.
  `capabilityVersion` bumps (now 2) clear all cursors and held ids; widening the supported languages or a
  validator later bumps it again.
- **Conflict rule** (`RemoteMergePolicy`): no local row inserts (or adopts a duplicate pair/folder name
  that was never synced); the re-link sentinel lets the server win unless the row was edited after the
  link (`SyncState.linkedAt`, device clock vs the row's own `updatedAt`); an echo or stale row keeps
  local; a clean local row follows the server; a dirty local row is kept and pushed (last device to sync
  wins), except that a remote tombstone beats an active local edit. Nothing hard-deletes a local word.
- **Linking.** The first signed-in account is linked automatically. Linking resets per-row state
  (clean synced rows get the sentinel, others nil). A different account pauses sync
  (`accountMismatch`); «Объединить» in the account sheet re-links after confirmation. Sign-out keeps
  local data and the link. Account deletion clears the link (`SyncState()`): the next sign-in, with any
  account, links like a first sign-in and uploads the local words (no merge prompt).
- **After a pull.** Changed workspaces reload `WorkspaceStore`, changed folders or memberships refresh
  `FolderLibraryStore.options`; `SyncStore.workspacePullFinished` is set after the workspace pull; changed vocabulary makes
  `AchievementStore.recordNextUnlocksSilently` skip banners for the next unlock (10 s, one-shot).
- **Logging.** `sync.completed/failed/rows_skipped/linked/account_mismatch` with counts, trigger and
  reason names, error domain/code; never text, ids or emails.

## Localization

- **Catalogs:** `Remember/Localizable.xcstrings` (UI copy) and `InfoPlist.xcstrings` (camera,
  microphone and speech usage descriptions). Source language `en`, translation `ru`; iOS picks the
  system language and falls back to English. Code gets strings through `Text("…")` /
  `String(localized:)`; key style is the English sentence (`language.<code>.<form>` for language
  names).
- **`LanguageNames`** (`Services/Language/Language.swift`): localized forms of a language name (name,
  inline, input option, genitive, adverb, placeholder) read from the catalog; `Language` keeps
  only codes, flags and endonyms.
- **`AppLocale.current`:** the language iOS resolved (`Bundle.main.preferredLocalizations`) with
  the system region; use it for dates and numbers instead of a fixed locale.
- **Plurals:** one numeric argument per key (`%lld words`, `%lld folders`, `%lld points`,
  `%lld days`) with en one/other and ru one/few/many/other variations; no `%#@` or
  substitutions. `WorkspaceLabels` has the helpers.
- **Data regions:** domain data that contains Cyrillic (`WordCategory` raw values, fixtures,
  language endonyms) is never localized and sits in `// l10n:data-begin` / `// l10n:data-end`
  blocks or on lines ending `// l10n:data`.
- **Checks:** `scripts/check-localization.sh <DerivedData>` compares the `.stringsdata` the
  compiler emits (`SWIFT_EMIT_LOC_STRINGS`) with the catalog (missing and dead keys; CI runs it
  after the build). `LocalizationCatalogTests` validates both languages and format specifiers;
  `SourceHygieneTests` rejects Cyrillic in comments everywhere and in app string literals outside
  data regions.
- **Test language:** the `RememberUnitTests` scheme pins `language: en`, `region: US`. E2E
  launches in Russian by default; `E2ETestCase.launch(language:)` takes `.russian`, `.english`,
  `.german` (falls back to English) or `.germanThenRussian` and passes `-AppleLanguages` /
  `-AppleLocale`.

## Study Folders

**Set folders.** Catalog words go into auto "Sets" folders (`WordFolder.catalogSetRawValue` = `<level>.<topic>`,
e.g. `a1.food`; `CatalogFolderID` = uuid v5 of workspace and set, so two devices converge on one row; display name
"Food & drinks" — one set per topic for now: A2 entries join the `a1.<topic>` set (`CatalogSetKey(topic:)`), and the
entry level only orders the planner until level selection exists; `a1.other` holds "Other" concepts). They are system folders: created by `CatalogWordStore`
with the first word (a soft-deleted one is revived), never renamed, deleted, reordered or edited by hand
(`FolderStore.requireUserFolder`, `StoreError.setFolderManaged`), listed only as navigation rows
(never a filter) in the Today and Dictionary folder sheets (`FolderPicker(sets:openSet:)`, section "Sets": the
rows come from the catalog, not from folders; a tap pushes the Set screen; hidden in edit mode) and never in Add Word,
the scanner or the word-row menu.
`removeFromAllFolders` keeps set memberships; deleting a word still tombstones all of them. A remote tombstone of a
set folder is ignored (the row stays active and dirty so the next push undeletes it). The folder achievement counts
user folders only (`AchievementMetrics.userFolderCount`).

`Models/WordFolder.swift` stores a UUID, display name, creation date and persisted
display order. Existing folders whose additive ordering value is equal retain a
deterministic legacy order by creation date and UUID; the first explicit reorder
replaces that fallback with contiguous saved positions. New folders append after
the current order, and deletion keeps the relative order of the remaining folders.
Memberships are `FolderMembership` rows (`Models/FolderMembership.swift`; `Services/Data/MembershipIndex.swift`
reads them): one vocabulary entry can belong to multiple folders, sharing its SRS progress.
`Word.folderIDs` is frozen legacy storage, migrated into memberships once. Categories remain independent.
`Services/Data/FolderStore.swift` validates folder names, prevents case-equivalent duplicates,
changes memberships and soft-deletes folders (`FolderLibraryStore` over `FolderRepository`)
without deleting vocabulary or SRS.
`Stores/FolderLibraryStore.swift` is the single app-scoped observable catalog, injected through
SwiftUI's environment at RememberApp. All selectors and dictionary folder menus
read its options; creation and deletion actions refresh the same catalog. SwiftData
remains persistent storage. Membership/deletion operations use isolated contexts;
creation uses the observed context. Names collapse whitespace and compare using
canonical Unicode and lowercase to reject duplicates.

Folder selection uses a dedicated sheet with a direct list and checkmarks.
Creation opens a SwiftUI Form destination (not a native alert TextField); failures
remain visible next to the entered name, and success selects the folder and closes the sheet. The
catalog is loaded explicitly when opening a selector; it does not rely on a nested
native Menu/Picker or on a per-view Query snapshot. Only the destination selection
and presentation state stay local to each screen, preserving the no-folder default
for a new scan. Removing a folder clears invalid local selections through the shared
catalog update.

The same self-contained `FolderPicker` sheet exposes `Править`: users can drag
folders into a new order, rename one in a prefilled form, or request deletion with
the existing named confirmation. Selection remains a one-tap checkmark action
outside edit mode; persistence and shared-catalog refresh remain in
`FolderStore`/`FolderLibraryStore`, not in individual screens.

`FolderPicker` is reused in dictionary, add, scan and training screens. It can create
and select a folder. AddWordView initializes its destination once through SwiftUI State, preserving
a newly created/selected folder across subsequent appearances. Scanner/add default to no destination; dictionary/training nil
means all words. The dictionary row folder menu adds/removes existing membership;
the selected folder can be deleted with confirmation. New manual words use idempotent
`ScanWordStore.add`: an existing exact pair is reused, retaining its SRS and category
unless category was explicitly changed.

In a selected scan folder, a card tap toggles membership only. Existing global words
are reused; removing from a folder never deletes the global word. Flashcards and quiz
filter through `FolderStore.words` before session/question generation, including all
quiz distractors. Empty folders never fall back to global vocabulary.

## Reusable Views

`Views/Components/` contains FolderPicker, CategoryMenu, PronounceButton,
SessionProgress, PrimaryButtonStyle, chipStyle, MarkerProgressBar, ProgressSegmentsBar
(learned/learning/new bar), KnowledgeTierBadge
(ring), AchievementBadge, AchievementBanner, the achievementBanner() modifier and the
errorAlert modifier. CategoryMenu shares available choices
and selected-state behavior while callers supply their label and persistence action.
SessionProgress shares practice-session progress rendering. errorAlert shares optional
error presentation and dismissal. Screens retain navigation, session state and content;
Theme.cardStyle handles shared surfaces instead of a universal card component.

## Presentation

The «Маркер» language: warm paper, ink type and highlighter-yellow fills. Practice is
hero-led with one primary action, and flashcards flip on tap. Tokens, components, icons,
motion and haptics are defined in [DESIGN.md](../DESIGN.md).

## Non-obvious Constraints

- Only Services/Practice/FSRSScheduler.swift imports FSRS (in tests only
  RememberTests/FSRSSchedulerTests.swift); scheduling goes through SRSEngine.
- Games never touch FSRS (no SRSEngine grade, no due/interval change); they write only the
  knowledge tier and its synced quarter counter, through `DailyStudyStore.recordGameRound`.
- Catalog data (`Remember/Resources/Catalog`): run `scripts/check-catalog.sh` after changes
  (CI also runs its self-test `scripts/test-check-catalog.sh`).
- E2E fixtures live in Services/UITestSupport/UITestFixtures.swift; new fixtures get unit tests.

- Achievements: catalog/evaluator in Services/Achievements/Achievements.swift, state in
  Stores/AchievementStore.swift (see docs/architecture.md).
- Stores/FolderLibraryStore.swift is injected once at the app root via environment;
  views keep only local selection/presentation state.
- Apple translation sessions exist only through a view's translationTask.
- Filter due words in memory with words.filter(\.isDue), not SwiftData #Predicate.

- Language detection checks Unicode `U+0400…U+04FF`: any Cyrillic means Russian;
  everything else means Polish. This is an alphabet heuristic, not full detection.
- The Today plan slots are pinned only by `DailyStudyStore.ensureDayPlan`, called from events (appear, scene active, workspace/goal/word-count change, guided session appear), never from a view `body`; `dayStatus` and `batchKind` are pure reads.
- New input cancels the previous translation task and clears the translation so
  an old value cannot be saved with a new word. Translation remains editable;
  insertion does not enforce pair uniqueness.
- `Translator` walks `TranslationProviderFactory.translationChain()`: on physical devices Apple
  (4-second timeout) → MyMemory; Apple is skipped in the simulator. Cancellation propagates
  without fallback; `translation.failed` is logged once when all providers fail.
- `TranslationProviderFactory` holds the provider order (`translateOrder` Apple → MyMemory) and
  builds providers via `make(_:)`; `AppleTranslationProvider` wraps availability check + timeout.
- Apple provides `TranslationSession` only through a view's `.translationTask`.
  `AppleTranslationModel.shared` connects the facade to the root modifier using
  a continuation. It holds one pending request; a new request cancels the previous
  one. Cancellation handling prevents session waiting from blocking the timeout.
- Google translation was removed (unofficial endpoint); it can return via a server proxy
  (.codex/plans/translation-providers.md). MyMemory rejects empty,
  unchanged and script-incompatible candidates (target script required, source-only
  script letters rejected, driven by `Language` descriptors); it tries the
  main response, then `matches` in descending score order. A non-200 `responseStatus`
  and `MYMEMORY WARNING` texts are never used as translations. This filters candidates
  but does not guarantee quality. Requests include the implementation's default contact email.
- Alternatives (`TranslationAlternativesService`) are fetched from MyMemory
  even when Apple translates, so entered text leaves the device. Each source fails
  silently (5 s resource timeout, ephemeral session), results are deduplicated
  case-insensitively, capped at 6 and never stored. `AddWordDraft` keeps its task until
  alternatives finish; dictation keeps visible chips and clears them only when the text changes.
- The camera requires permission and positive `DataScannerViewController.isSupported`
  and `isAvailable` checks. OCR languages are selected from supported ru/pl languages;
  if neither is supported, an empty list allows automatic selection. Polish
  diacritics are not guaranteed.
- Tokenization preserves punctuation. Alphanumeric characters, apostrophes and
  hyphens belong to words. Only tokens longer than one character are selectable
  in text and chips; repeated words are preserved.
- Words and folders are soft-deleted (`deletedAt`). Every read filters `isActive` in memory
  (`@Query` is stored as `stored…` plus a filtered computed property); no `#Predicate`.
  A write sets `updatedAt` only when a persisted field changed; `DailyStudyStore.review`
  and `recordPracticeAnswer` bump it unconditionally. Legacy `updatedAt == nil` reads as
  `createdAt` (`lastModifiedAt`). `achievements.v1`, `dailyStudyActivity.v1` (with the optional `gameMissedIDs`/`gameMasteredIDs`) and `games.records.v1` (`GameRecordBook`, version 1) formats are
  owned by `ProgressRepositories.swift` and must stay byte-compatible.
- Due words and search results are filtered in memory after `@Query`. Flashcards
  use all due words, or up to 10 random words if none are due. Again sets `dueDate`
  to 10 minutes later and also appends the word to the current session.
- SRS intervals use days × 86,400 seconds, not calendar days. Achievements' learned
  statistic means `repetitions >= 3` (Again resets that counter); everything else
  ("learned" on the Progress card, folders, sets, «Знаток», game credit) means ring tier 3.
- Scheduling is FSRS-6 (swift-fsrs 6.0.0, default weights, target retention 0.9, no fuzz,
  10-minute learning/relearning steps, `maximumInterval` 30 = `SRSEngine.maxScheduledIntervalDays`).
  The package is reached only through `Services/Practice/FSRSScheduler.swift` (the only app file
  that imports FSRS; in tests only `FSRSSchedulerTests`), used by `SRSEngine` and `FSRSMigration`.
  Intervals are the package's own, with no post-processing: the 30-day maximum is applied before
  Good > Hard and Easy > Good, so Hard <= 30, Good <= 31, Easy <= 32 days
  (`SRSEngine.maxLibraryIntervalDays`), and after a lapse Good may equal Easy. The grade buttons show no next-interval captions. Early reviews (free practice, hard words) may
  shorten an interval.
- After each review `SRSEngine` writes `dueDate`, `intervalDays` (scheduled days, 0 while
  (re)learning), `repetitions` (0 after Again, else +1), `lastReviewGradeRawValue`, `lapseCount` and
  the FSRS block. `easeFactor` is legacy SM-2: no longer written (kept, with `ease_factor`), read
  only by the conversion and the `KnowledgeProgressService.tier` fallback.
- `FSRSMigration` converts SM-2 once and deterministically (never changes the SM-2 fields or a due
  date, never dirties a row): never reviewed -> new; interval < 1 -> (re)learning with S = D = 0;
  otherwise review with S = interval and D from the ease (fsrs-rs `memory_state_from_sm2`). It runs
  at launch after `ScheduleNormalizer`, on pull, and defensively in the engine.
- Every answer appends one `ReviewLogEntry`, saved by the same `context.save()` as the word (a
  failed save deletes it and restores the word). Answers that leave the schedule alone are logged
  with `affectsSchedule = false`. Words without a sync uuid get no entry.
- `ScheduleNormalizer` clamps schedules longer than `maxLibraryIntervalDays` (32) at launch and,
  via `SwiftDataSyncStore.apply`, on pull; it is a safety net that never shortens what FSRS
  produced. It is local-only: it rewrites SRS fields but never `updatedAt`/`serverUpdatedAt`, so rows
  stay clean. A dirty normalized row would win the merge over a newer remote edit and overwrite
  the server. Already-overdue words keep their due date; words whose clamped due date falls in
  the past are spread over the next 7 days by a stable per-word offset. The validator and the
  outgoing clamp accept 36,500 days (`maxIntervalDays`).
- A lapse is FSRS's: `.again` on a card in review state (`lapseCount` grows by the package's lapse
  delta); Again in (re)learning does not count. A hard word has `lapseCount >= 6` and
  is not learned (ring below tier 3).
- Quiz requires at least 4 records and generates **up to** 10 questions. Options
  are deduplicated by exact text, so duplicate translations may yield fewer than
  four choices; questions without distractors are skipped.
- UI-test mode is DEBUG-only (`Services/UITestSupport/UITestLaunchConfiguration.swift`,
  `Services/UITestSupport/UITestFixtures.swift`) and is activated by `UITEST_FIXTURE=<name>` and/or
  `UITEST_PREFILL=<text>`. `UITEST_PREFILL` opens a scan result without the camera and
  implies fixture `empty` when no fixture is given. The app then uses an in-memory store
  seeded from `UITestFixture`, and the `Remember.UITest` defaults suite (daily study,
  achievements) wiped on every launch. Translation and alternatives are stubbed at
  `Translator`/`TranslationAlternativesService` (no network). Fixture dates are relative
  to launch time. An unknown fixture name crashes at launch. Release builds contain none
  of this code.

Regenerate with `xcodegen generate` after adding source files or changing project
configuration. Build and verification instructions: [AGENTS.md](../AGENTS.md).
Personal iPhone installation: [README.md](../README.md).

## Backend Readiness

Words and folders sync (see Sync). Local SwiftData stays the source of truth (offline-first);
rows are exchanged by id, server `updated_at` and `deleted_at`.

`Backend/SupabaseConfiguration.swift` holds the project URL, publishable key (public;
secret keys never ship in the app) and OAuth redirect. `Backend/SupabaseClientProvider.swift`
creates one `SupabaseClient` lazily, owned by `AppResources`; `AuthStore.start()` creates it at
launch in production only (UI tests, previews and the unit-test host use `StaticAuthBackend`).

Auth: `signInWithOAuth` (PKCE, ASWebAuthenticationSession, no entitlement, so it works with a
free Personal Team). The redirect `com.kirilltk.remember://auth-callback` must be in
Supabase → Authentication → URL Configuration; Apple and Google providers are configured in the
Supabase dashboard (README). The session lives in the SDK's Keychain storage.

Remote schema (`supabase/migrations`, normalized by `20261121090000_language_workspaces`):
`workspaces` (one row per language pair; the languages live only here; id = uuid v5 of the pair),
`folders` and `words` (both with `workspace_id`; `words.entered_side` is `term` or `translation`;
`category` is `WordCategory.stableID`), `word_folders` (memberships with composite foreign keys that
keep word and folder in one workspace and one owner) write-only `app_logs` and `feedback`. All RLS-scoped to
`user_id`; `anon` has no grants; no hard deletes. The migration dropped `term_language`,
`translation_language`, `entered_language` and `folder_ids`; their data is in
`private.words_backup_20261121` / `private.folders_backup_20261121`; `20261203120000_drop_workspace_backups` dropped them (they had no foreign key to `auth.users` and would have outlived a deleted account).
Pre-migration app builds cannot sync afterwards. The local `Word` keeps the ru/pl storage names
(`polish` → `term`, `russian` → `translation`).
`RemoteRecordValidator` runs on every pulled row (and on outgoing rows); `RemoteMergePolicy` decides.

Account deletion: Edge Function `supabase/functions/delete-account` (Deno, POST only). It validates the bearer token with `auth.getUser`, then `auth.admin.deleteUser` hard-deletes the `auth.users` row; every table's `user_id ... on delete cascade` removes the user's rows (`supabase/tests/account_deletion.sql`). An already-deleted user answers 200 (idempotent retry). The service-role key is read only from the function's environment (injected by Supabase, never committed; local `supabase/.env*` files are git-ignored). Deploy with `verify_jwt: true`; `getUser` stays the authoritative check. Deploy/verify steps are in `.codex/plans/account-deletion.md`. Apple identities: the function revokes the Apple token first (`apple.ts`: ES256 client_secret, REST `/auth/revoke`); secrets `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_CLIENT_ID` (the Supabase Services ID), `APPLE_PRIVATE_KEY` (the `.p8` text) live only in the function environment. Missing or invalid `apple_refresh_token` answers 400 `apple_reauth_required`, a failed revoke 502, and nothing is deleted. Tests: `deno test supabase/functions/delete-account/` (local).

Deploy: `scripts/deploy-supabase.sh <prod> [--dry-run|--yes]` (needs `SUPABASE_ACCESS_TOKEN` and `SUPABASE_DB_PASSWORD` in the environment) always dry-runs `db push` first; without `--dry-run` it asks to type the env name (`--yes` skips the prompt), then applies migrations and deploys every function in `supabase/functions` (not `_*`) with JWT verification on, via `--use-api`. Function secrets are not managed by it. Afterwards run the security advisors. CI job `deploy-supabase` (ci.yml) runs it with `--yes` on every push to `main` after `build-and-test` and `backend-checks` pass, without waiting for E2E; `SUPABASE_ACCESS_TOKEN` and `SUPABASE_DB_PASSWORD` are secrets of the `prod` GitHub environment.

Feedback (`20261204120000_feedback`): table `public.feedback` (client-generated id, `user_id` default `auth.uid()`, category/message/context/attachment_count CHECKs, `status` pending → complete) with insert (columns id, category, message, context, attachment_count) and select on own rows; the only client update is `status` pending → complete (column grant + RLS policy + a SECURITY INVOKER `BEFORE UPDATE` trigger in schema `private` that requires the stored object count under `<user_id>/<id>/` to equal `attachment_count`). Private Storage bucket `feedback` (15 MB per file since `20261205130000_feedback_15mb_files`; jpeg/png/heic/mp4/quicktime). Object names are slots `1.jpg`…`5.jpg` (screenshots) and `6.mp4`/`6.mov` (the single video), so at most 5 screenshots and 1 video exist by construction (names are unique, clients cannot update or delete); `storage.objects` insert is allowed only into the caller's own folder for the caller's own `pending` feedback, select only in the own folder. Tests: `supabase/tests/feedback.sql` against `supabase/ci/storage_stub.sql` (the real Storage API adds owner/size/MIME checks, so a device upload stays a manual check). Stale `pending` rows and partial objects are cleaned manually. The `delete-account` function removes the user's `feedback/<uid>/` objects before `deleteUser` (paginated list, batches of 100); any Storage error answers 500 and the account is kept, so no file is orphaned.

Remaining gaps:

- **A.** Closed: a pull that changes folders refreshes `FolderLibraryStore.options`.
- **B.** Closed: `updated_at` is server-assigned (trigger); conflicts compare server time only.
- **C.** Tombstones are never purged; purging needs server acknowledgement.
- **D.** Device-local by design: daily activity is not synced (keyed by `PersistentIdentifier`; adoption keeps identifiers).
- **E.** Closed: membership conflicts are per (word, folder) (`word_folders`).
- **F.** Accepted: SRS state merges per whole row (last device to sync wins).
- **G.** Device-local by design: achievements are not synced; unlocks caused by pulled vocabulary are recorded silently.
- **H.** RLS and category encoding done; the pair is unique per user on the server (`workspaces`); words
  and folders stay unique only by id, mitigated by duplicate adoption on pull (scoped to the workspace).

## Privacy

`Remember/PrivacyInfo.xcprivacy` is the privacy manifest: no tracking; required-reason APIs
UserDefaults (`CA92.1`) and system boot time (`35F9.1`, `GameClock` uses `systemUptime`); collected
data: email and user id (account), other user content (synced words; text sent to web translation),
product interaction and other diagnostics (`app_logs`), customer support (feedback text) and photos or videos (feedback attachments), all linked, none for tracking. The App
Privacy answers in App Store Connect must match it. `SourceHygieneTests` fails when the app calls a
required-reason API the manifest does not declare.

## Tests and CI

`RememberTests/` contains XCTest coverage for Word lowercase storage, category
assignment/overrides, normalized duplicate-pair matching, SwiftData round trips,
OCR tokenization, translation alternatives parsing/merging, language descriptors and MyMemory validation, SRS scheduling, and scan add/remove/category persistence, folder membership and scoped quiz options. The scanner reuses `Word.matches` for pair
lookup, so its duplicate-comparison rules are tested outside SwiftUI.
Run the isolated `RememberUnitTests` scheme (see AGENTS.md); it does not include
`RememberUITests`. New or changed nontrivial logic requires committed unit tests.
Network translation and physical-camera behavior are not exercised by these tests.

Follow-up (not implemented): an on-device FSRS optimizer over the review log (with a log pull), a per-user retention target, interval fuzz and log retention.

E2E: `RememberUITests/` holds XCUITest classes (AccountFlow, AddWordFlow, CatalogFlow, EditTranslationFlow,
FeedbackFlow, FlashcardsFlow, FoldersFlow, LocalizationFlow, QuizFlow, ScanAccessFlow, StudyPlanFlow,
StudyProgressFlow, SyncFlow, WorkspaceFlow) on the shared `E2ETestCase`, each launching a
named fixture. Rule: when a user-facing flow changes, add or update E2E scenarios; reuse
fixtures or add new ones (with unit tests in `UITestSupportTests`) and never seed data
through UI steps. Typed E2E input must be ASCII; Cyrillic sources arrive via
`UITEST_PREFILL`. Run with the `RememberE2E` scheme (parallel classes on simulator
clones). `UITEST_CATALOG` (`none`, the default, or `sample`: seven pl ← ru concepts decoded by the real loader) selects the catalog;
`UITEST_UNDO_SECONDS` sets the undo window; `UITEST_FEEDBACK` is `normal`, `fullImages` (draft pre-filled with 5 generated screenshots) or `failsOnce` (the first row insert fails), always on `StaticFeedbackBackend`; `UITEST_GAMES=quick` freezes the game clock, keeps the pool order and shortens rounds (the `wordGames` fixture: 8 words, goal 5, ryba the one due review one counted answer from green); the `catalogStart` fixture is day 1 with goal 5. Existing classes run in Russian (the `language:` default); `LocalizationFlowTests` covers English, Russian, an unsupported language and a preferred-language list. Camera, OCR and physical-device checks stay manual.

CI (`.github/workflows/ci.yml`, PRs to `main`, pushes to `main`, manual dispatch):
`Change scope`, `Build & unit tests`, `E2E build`, E2E shards and `Branch freshness`
(PR only; fails when the PR is more than 10 commits behind `main`).

**Runner image.** macOS jobs pin `macos-26` (not `macos-latest`). Bump the image
deliberately in all three jobs at once and confirm a green run.

**Shared build.** `E2E build` runs `build-for-testing` for `RememberE2E` once and uploads
the products directory (app, UI-test runner and the `.xctestrun`). The shards `practice`
(Flashcards, Quiz, Today, GuidedSession, StreakCalendar), `workspace` (Workspace, Account),
`study` (StudyProgress, StudyPlan, Games), `catalog` (Catalog, Sync) and `dictionary` run them with `test-without-building` on the same Xcode version.
Each shard boots its simulator in the background and fails if it executed 0 tests.

**Catch-all.** `dictionary` runs `-only-testing:RememberUITests` minus the
`-skip-testing` classes. A class moves to a named shard only by adding it to that shard's
`-only-testing` list and to `dictionary`'s `-skip-testing` list.
`.github/scripts/check-e2e-shards.sh` enforces this in `Change scope`. Rebalance by test count: on CI a test costs ~1 min and a
shard has ~7 min of fixed setup, so keep each shard under ~18 tests.

**Skipping E2E.** On PRs, E2E is skipped when the PR currently has the `skip-e2e` label
(read from the API) or when every changed path is documentation (`*.md` at any depth,
`docs/**`, `.codex/plans/**`; see `.github/scripts/e2e-needed.sh`). Pushes to `main` and
manual runs always run E2E. Toggling the label re-runs CI. The CI scripts have self-tests
(`.github/scripts/test-*.sh`) that run in `Change scope`.

**Choosing shards.** On PRs, `e2e:<shard>` labels (one per shard name in the `e2e` matrix,
e.g. `e2e:dictionary`) run only those shards; the others finish at their first step as
success. No e2e label, push and manual runs run every shard. An unknown `e2e:*` label fails
`Change scope`. Labels are read live, so a re-run sees the current set.

`ci-passed` is the single aggregate check; it accepts skipped E2E jobs only when `Change scope`
decided to skip them. `.github/rulesets/main.json` defines the `main` ruleset (PR
required, `ci-passed` required, no bypass, no force-push or deletion); apply it with
`gh api -X POST repos/KirillTK/Remember/rulesets --input .github/rulesets/main.json`.
`.github/scripts/pick-simulator.sh` prints a destination for the newest iPhone simulator.
