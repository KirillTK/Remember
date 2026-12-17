# Product analytics with PostHog (finish PR #86)

Worktree `/Users/kirilltkachyov/Documents/my-dictionary-posthog`, branch `posthog/wizard-01a27bc8e2d9`
(PR #86). Base for "task changes" = merge-base with `main` (`5be15f2`). Starting point: wizard commit
`671d46c` ("Set up PostHog"); everything in it may be changed or removed. Mode: full.

## Goal

Pre-release, fully anonymous product analytics in PostHog EU that answers "which features are used most" across all
current features, guests and signed-in users alike, with privacy by construction: events come only from the existing
enum-based `LogEvent` pipeline (no user text), one SDK file in `Backend/`, no sending from DEBUG/UI-test
runs, and a user-facing opt-out in Account.

## Research

- Apple App Analytics: free and private, but only App Store/TestFlight aggregates (sessions, retention); no in-app feature events.
- Own Supabase `app_logs`: already exists, but signed-in only, write-only from clients and needs our own dashboards/SQL; guests are invisible.
- TelemetryDeck / Aptabase: privacy-first and simple, but thin funnels/retention tooling (Aptabase) or a paid tier sooner for our volume (TelemetryDeck).
- Firebase / Mixpanel / Amplitude: strong tooling, but Google/US data flows (Firebase), heavier SDKs, identity/marketing features we must switch off, and less generous EU free tiers.
- PostHog EU: 1M events/month free, EU hosting, native iOS SDK with explicit opt-out/opt-in, lifecycle events, insights/funnels/retention; autocapture/replay can all be turned off. Chosen.

## Constraints (user instructions, verbatim)

## Decisions

Decisions (user, binding):
1. Identity (revised 2026-12-16 after a GDPR/ePrivacy discussion, replaces "identify with the Supabase user UUID"): analytics is fully ANONYMOUS — no identify at all (no UUID), no reset() on sign-out, no account-change hook into analytics. Reason: an opt-out toggle that is ON by default is defensible only for genuinely anonymous audience measurement (CNIL-style exemption); sending the account UUID would make the events pseudonymous personal data. The SDK keeps its random per-device anonymous distinct id; no person profiles.
2. Crash tracking: NO PostHog error tracking (Xcode Organizer is enough). Remove errorTrackingConfig.autoCapture and the PostHog Logs (config.logs, info()).
3. User-facing toggle "Share anonymous usage statistics" (wording up to plan; en+ru in Localizable.xcstrings) in AccountView, ON by default, persisted (UserDefaults via the existing settings pattern), applied via SDK optOut/optIn immediately. Needs a fixture-based XCUITest scenario.
4. practice_answered is NOT forwarded per answer; instead one event per finished practice session (mode, answered count, correct count — Int/ASCII only). Find where sessions end (Flashcards/Quiz/Listening/TodaySession/GuidedSession, Remember/Services/Practice) and add a LogEvent there; it can go to app_logs too.

5. GeoIP ON — user wants per-country stats. Enable GeoIP in config; privacy manifest: add CoarseLocation (linked false per decision 1, tracking false, purpose Analytics); privacy pages en/ru mention country derived from IP; manual step: App Store Connect "Coarse Location" answer; keep "Discard client IP data" project setting as manual step.

Required fixes (user):
- DEBUG builds (simulator runs AppResources.production()) must not send to PostHog: compile PostHog setup only in non-DEBUG or opt out in DEBUG. UI tests never start it.
- project.yml: PostHog `from: 4.0.0` → `exactVersion`; Package.resolved must be committed (CI uses -onlyUsePackageVersionsFromResolvedFile).
- Remove .env.example, the .gitignore .env entry, and the POSTHOG_* environment overrides (embedded public phc_ token + EU host constants are enough).
- RootTabView must not import PostHog: the SDK import stays in exactly one file in Remember/Backend/ (like Supabase). Set PostHogConfig options explicitly: no session replay, no element autocapture, no IDFA/advertising, decide on captureApplicationLifecycleEvents and captureScreenViews.
- AppLogQueue must not call the Backend enum directly: smallest testable seam injected in AppResources (like `uploader`); unit tests assert the allowlist + snake_case mapping + session events with a fake, no network.
- Feature coverage audit → map every feature to an existing or new LogEvent; feature opened/used once per action, not per keystroke; keep error/diagnostic events out. Logging rules: enum keys, Int/Bool/ASCII values, never user text.
- Privacy (linked = true superseded for PostHog by decision 1; see Changes › privacy): PrivacyInfo.xcprivacy Product Interaction (analytics, linked = true, tracking = false); NSPrivacyTracking false, no tracking domains; check the SDK's manifest; update privacy/support pages; App Store Connect answers as a manual step; docs/architecture.md short Analytics note.
- Starter dashboard (PostHog project 402183) built on practice_answered → list insights to re-point (manual).

Project invariants that apply: logic in Stores/Services; only Backend/ imports a backend SDK; logging
values Int/Bool/ASCII; every new string en+ru in the same change; AGENTS.md/DESIGN.md untouched; no
SwiftData change (none needed).

## Acceptance criteria

- AC-1 `import PostHog` appears in exactly one file, `Remember/Backend/PostHogAnalytics.swift` (enforced by a SourceHygieneTests case). `RootTabView`, `AppLogQueue` and every other file reference no PostHog type.
- AC-2 DEBUG builds (simulator, unit-test host, UI tests, previews) never create the PostHog client: `AppResources.production()` creates `PostHogAnalytics` only under `#if !DEBUG`; every other wiring passes `analytics: nil`. A Release build compiles.
- AC-3 The SDK runs with: EU host + embedded `phc_` token (no env overrides), lifecycle events ON, screen views OFF, element autocapture OFF, session replay OFF, surveys OFF, swizzling OFF, push capture OFF, error tracking OFF, no PostHog Logs, feature-flag preload OFF, GeoIP ON (country only; client IP discarded by project setting), no default person properties, `personProfiles = .never`. No IDFA (the SDK has none; no AdSupport added).
- AC-4 No identify, alias, reset or person properties anywhere: the sink has no identity API and nothing in the app passes an account id to analytics. Signed-in and guest events are indistinguishable by identity (random per-device distinct id); `personProfiles = .never`.
- AC-5 Only allowlisted `LogEvent`s reach the sink, as `event.rawValue` with `.` → `_` (`study_day.plan_done` → `study_day_plan_done`), carrying the same `LogValue` properties as the app_logs row. `practice.answered` and all failure/diagnostic events are never forwarded.
- AC-6 Each practice session with at least one answer logs exactly one `practice.session_finished` (`mode`, `count` = answered, `correct_count`, `completed`) when its screen closes; a guided Today session logs one event (mode `today`) covering its cards, quiz, spelling and listening, not one per stage. Sessions with zero answers log nothing. Quiz/Listening "Try again" ends the finished round as its own event before the next round starts.
- AC-7 Account shows a "Share anonymous usage statistics" toggle (signed in and signed out), ON on a fresh install; switching it calls opt-out/opt-in immediately; the value survives closing the sheet (E2E) and relaunching (UserDefaults `analytics.enabled`, covered by `AnalyticsConsentStoreTests` because UI tests wipe defaults per launch).
- AC-8 Feature coverage table below is implemented: every listed feature produces at least one allowlisted event; screen opens log `screen.viewed` once per appearance; nothing logs per keystroke.
- AC-9 `PrivacyInfo.xcprivacy`, `docs/privacy.html`, `docs/ru/privacy.html`, `docs/support.html`, `docs/ru/support.html`, `docs/architecture.md` describe PostHog usage statistics and the toggle; `.env.example` and the `.env` gitignore entry are gone.
- AC-10 `project.yml` pins PostHog `exactVersion: 4.5.10`; the committed `Remember.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` contains both the `posthog-ios` 4.5.10 and the `ohhttpstubs` pins; the CI build with `-onlyUsePackageVersionsFromResolvedFile` passes.
- AC-11 Clean build with zero warnings, green RememberUnitTests, green `AccountFlowTests`, `check-localization.sh` and `check-secrets.sh` pass.

## Feature coverage audit

Lifecycle events (`Application Installed/Updated/Opened/Backgrounded`) come from the SDK and give
DAU/retention; `app.launched` is therefore not forwarded.

| Feature | Event (existing / NEW) | Notes |
|---|---|---|
| Today tab | NEW `screen.viewed` screen=`today` | logs on launch and tab switch (each tab owns its NavigationStack, pushes do not re-log) |
| Today guided session | NEW `practice.session_finished` mode=`today` | stages run inside it; existing `study_day.plan_done` |
| Dictionary tab / word list | NEW `screen.viewed` screen=`dictionary`; `word.deleted`, `word.category_changed`, `word.folders_changed` | search typing not logged |
| Add word (manual) | `word.added` source=`manual` + NEW props `translation` (`auto`/`alternative`/`manual`), `dictated` (Bool) | covers auto-translation, alternatives and dictation |
| Scanner (OCR) | `word.added` source=`scan` | |
| Quick action (Home Screen "Scan text") | NEW `quick_action.used` source=`scan-text` | |
| Flashcards (review) | NEW `practice.session_finished` mode=`flashcards` | |
| Hard words | NEW `practice.session_finished` mode=`hard_words` | |
| Quiz | NEW `practice.session_finished` mode=`quiz` | |
| Listening | NEW `practice.session_finished` mode=`listening` | |
| Achievements | `achievement.unlocked`; NEW `screen.viewed` screen=`achievements` | |
| Games (memory / timed pairs / true-false) | `game.started`, `game.finished`, `game.abandoned` (prop `game`) | |
| Catalog sets | `word.added` source=`catalog`; NEW `practice.session_finished` mode=`catalog_set`; NEW `screen.viewed` screen=`catalog_sets` | |
| Folders | `folder.created/deleted/renamed/reordered` | |
| Account (streak section is shown here) | NEW `screen.viewed` screen=`account` | streak has no action of its own |
| Feedback | `feedback.sent` | |
| Study plan per day / topics | `study_plan.changed`, `study_plan.topics_changed` | |
| Sign-in / sign-out / delete account | `auth.signed_in`, `auth.signed_out`, `auth.account_deleted`, `sync.linked` | |
| Workspaces | `workspace.created/switched/deleted/restored` | |
| Pronounce button | NEW `word.pronounced` | listening auto-play excluded (it calls `speak` directly) |
| Offline translation pack | `translation.pack_download` | |
| Study reminders | not on this branch (`feature/study-reminders`, unmerged) | follow-up, see Risks |

Allowlist (exact set, `ProductAnalytics.events`):
`word.added, word.deleted, word.category_changed, word.folders_changed, word.pronounced,
folder.created, folder.deleted, folder.renamed, folder.reordered, practice.session_finished,
achievement.unlocked, auth.signed_in, auth.signed_out, auth.account_deleted, sync.linked,
workspace.created, workspace.switched, workspace.deleted, workspace.restored, study_plan.changed,
study_plan.topics_changed, game.started, game.finished, game.abandoned, feedback.sent,
study_day.plan_done, translation.pack_download, screen.viewed, quick_action.used`.

Not forwarded (app_logs only): `app.launched, word.removed, practice.answered, auth.sign_in_cancelled,
auth.failed, storage.failed, translation.failed, sync.completed, sync.failed, sync.rows_skipped,
sync.link_choice, sync.replaced, feedback.failed, study_history.backfilled`.

## Changes by file

### Revert wizard leftovers
- `.env.example`: delete.
- `scripts/check-secrets.sh`: add the PostHog personal API key pattern (see Verification).
- `.gitignore`: remove the 3 added lines (`# Local environment …`, `.env`, blank line).
- `Remember/Backend/PostHogConfiguration.swift`: delete (replaced by `PostHogAnalytics.swift`, below).

### Services — Logging
- `Remember/Services/Logging/AppLog.swift`:
  - `LogEvent` add: `practiceSessionFinished = "practice.session_finished"`, `screenViewed = "screen.viewed"`,
    `wordPronounced = "word.pronounced"`, `quickActionUsed = "quick_action.used"` (all match `serverPattern`; no migration: the server checks only the pattern).
  - `LogKey` add: `screen`, `completed`, `translation`, `dictated`, `correctCount = "correct_count"`.
- NEW `Remember/Services/Logging/ProductAnalytics.swift` (no PostHog import):
  ```swift
  /// Destination for anonymous product analytics (no identity API by design). Implemented by Backend/PostHogAnalytics.swift.
  @MainActor protocol ProductAnalyticsSink: AnyObject {
      func capture(_ name: String, properties: [String: LogValue])
      /// The user's "Share anonymous usage statistics" choice; applied immediately.
      func setEnabled(_ enabled: Bool)
  }
  enum ProductAnalytics {
      static let events: Set<LogEvent> = [ /* exact allowlist above */ ]
      /// `word.added` -> `word_added`; nil for events that stay in app_logs.
      static func eventName(for event: LogEvent) -> String? { … }
  }
  /// Screens logged with `screen.viewed` (ASCII names).
  enum AppScreen: String { case today, dictionary, achievements, account, catalogSets = "catalog_sets" }
  ```
- `Remember/Services/Logging/AppLogQueue.swift`: replace the wizard line with
  `var analytics: (any ProductAnalyticsSink)?` (next to `uploader`) and in `log(...)`, after building
  `row`: `if let analytics, let name = ProductAnalytics.eventName(for: event) { analytics.capture(name, properties: row.properties) }`.
  Forwarding is independent of sign-in (guests included) and of the app_logs upload.

### Services — other
- `Remember/Services/Speech/SpeechService.swift`: add
  `@MainActor func pronounce(_ text: String, language: Language) { AppLog.shared.log(.wordPronounced); speak(text, language: language) }`.
- `Remember/Stores/QuickActionStore.swift` `handle(shortcutType:)`: after the guard,
  `AppLog.shared.log(.quickActionUsed, [.source: .name(action)])`.

### Backend
- NEW `Remember/Backend/PostHogAnalytics.swift` — the only `import PostHog`:
  - `@MainActor final class PostHogAnalytics: ProductAnalyticsSink` with
    `static let projectToken = "phc_qWLWqzXMkk9RqmC8sJz9uDYmsXhjR4j2os95ftgWzG95"`, `static let host = "https://eu.i.posthog.com"`.
  - State: only `private var isSetUp = false`.
  - `setEnabled(_:)`: on the first call run `setup(optOut: !enabled)` (lazy: an opted-out user never sends a
    lifecycle event at launch) and set `isSetUp = true`; then always call `enabled ? optIn() : optOut()`. Right
    after setup this overrides an SDK-stored opt-out state that disagrees with our UserDefaults (the stored
    value wins over `config.optOut` at setup); later calls apply the toggle. Do not use `persistOptOut` (SPI).
  - `setup(optOut:)`: `PostHogConfig(projectToken:host:)` and set explicitly:
    `optOut`, `captureApplicationLifecycleEvents = true`, `captureScreenViews = false`, `enableSwizzling = false`,
    `capturePushNotificationSubscriptions = false`, `capturePushNotificationOpened = false`,
    `autocapture.captureElementInteractions = false` (and `captureSwiftUIElementInteractions = false`; use the exact property path in 4.5.10's `PostHogConfig`),
    `sessionReplay = false`, `surveys = false`, `errorTrackingConfig.autoCapture = false`,
    `preloadFeatureFlags = false`, `disableGeoIp = false` (GeoIP ON, decision 5), `setDefaultPersonProperties = false`,
    `personProfiles = .never` (4.5.10 offers `.never/.always/.identifiedOnly`; `.never` sends every event with
    `process_person_profile: false`). No `config.logs`, no `info()`.
  - No `identify`, `alias`, `reset` or `register` calls anywhere.
  - `capture(_:properties:)`: map `LogValue.storage` → `Int`/`Bool`/`String` (the wizard's switch) and
    `PostHogSDK.shared.capture(name, properties:)`.

### App root
- `Remember/RememberApp.swift`:
  - `AppResources`: new init parameter `analytics: (any ProductAnalyticsSink)? = nil`; new
    `let analyticsConsent: AnalyticsConsentStore`, built as `AnalyticsConsentStore(defaults: defaults, sink: analytics)`
    before `auth` is wired.
  - `auth.onAccountChange`: remove the wizard's `PostHogConfiguration.accountDidChange(account)` line; analytics gets no account hook (decision 1).
  - `production()`: remove `PostHogConfiguration.setup()`; add
    ```swift
    #if DEBUG
    let analytics: (any ProductAnalyticsSink)? = nil  // simulator/debug runs never send to PostHog
    #else
    let analytics: (any ProductAnalyticsSink)? = PostHogAnalytics()
    #endif
    queue.analytics = analytics
    ```
    and pass `analytics: analytics` to `AppResources(...)`. `unitTestHost()`, `uiTest(...)` and `preview` stay without analytics.
  - `RememberApp`: `@State private var analyticsConsent`, initialised from resources, and `.environment(analyticsConsent)` on `RootTabView`.

### Stores
- NEW `Remember/Stores/AnalyticsConsentStore.swift`: `@MainActor @Observable final class AnalyticsConsentStore`
  holding `UserDefaults` directly (as `StudyHistoryStore` does):
  `static let defaultsKey = "analytics.enabled"`; `var isEnabled: Bool { didSet { defaults.set(isEnabled, forKey: Self.defaultsKey); sink?.setEnabled(isEnabled) } }`;
  `init(defaults:sink:)` reads `defaults.object(forKey:) as? Bool ?? true` and calls `sink?.setEnabled(isEnabled)` once. Sink and defaults are `@ObservationIgnored`.
- `Remember/Stores/DailyStudyStore.swift`:
  - NEW top-level `enum PracticeSessionMode: String { case today, flashcards, hardWords = "hard_words", catalogSet = "catalog_set", quiz, listening }`.
  - `@ObservationIgnored private var session: (mode: PracticeSessionMode, answered: Int, correct: Int)?`.
  - `func beginPracticeSession(_ mode: PracticeSessionMode)`: no-op if a session is running (re-appear, nested views).
  - `func endPracticeSession(completed: Bool)`: if `answered > 0` log `.practiceSessionFinished` with
    `[.mode: .name(mode), .count: .int(answered), .correctCount: .int(correct), .completed: .bool(completed)]`; always clear `session`.
  - `logAnswer(...)`: keep `practice.answered` (app_logs only) and add `session?.answered += 1`, `if isCorrect { session?.correct += 1 }`.
    All three answer paths already go through `logAnswer` (lines ~704, ~834, ~866); games do not, by design.
- `Remember/Stores/AddWordDraft.swift`: `private(set) var usedDictation = false` (set true in `commitDictation`);
  `var logProperties: [LogKey: LogValue]` → `.translation`: `auto` when the trimmed text equals `primaryTranslation`
  (normalized via `TranslationAlternatives.normalized`), `alternative` when `alternatives.contains(where: isSelected)`, else `manual`; `.dictated: .bool(usedDictation)`.
- `Remember/Stores/VocabularyStore.swift` `add(_:category:folderID:)`: new trailing parameter
  `details: [LogKey: LogValue] = [:]`, merged into `addedProperties(...)` (`merging(details) { $1 }`).

### Views
- `Remember/Views/Components/ScreenLogging.swift` (NEW, used by 5 screens):
  `extension View { func logsScreen(_ screen: AppScreen) -> some View { onAppear { AppLog.shared.log(.screenViewed, [.screen: .name(screen)]) } } }`.
- `Remember/Views/RootTabView.swift`: remove `import PostHog` and both `.postHogScreenView(...)`; add `.logsScreen(.today)` / `.logsScreen(.dictionary)` in the same places.
- `.logsScreen(...)` on the root view of: `Practice/AchievementsView.swift` (`.achievements`), `Catalog/CatalogSetListView.swift` (`.catalogSets`),
  `Account/AccountView.swift` (`.account`, on the `NavigationStack`'s root content). Add word, scanner, games,
  catalog set and workspaces are covered by their action events (`word.added`, `game.*`, `practice.session_finished`, `workspace.*`).
- `Remember/Views/Components/PronounceButton.swift`: `SpeechService.shared.pronounce(text, language: language)`.
- `Remember/Views/Dictionary/AddWordView.swift` `save()`: pass `details: draft.logProperties`.
- Practice sessions (begin on appear, end on disappear; embedded stage views do neither):
  - `Practice/TodaySessionView.swift`: in `.onAppear` inside `if dayBefore == nil` → `dailyStudy.beginPracticeSession(.today)`; add `.onDisappear { dailyStudy.endPracticeSession(completed: stage == .done) }`.
  - `Practice/FlashcardsView.swift`: only when `onFinish == nil`: in `startSession()` after `sessionStarted = true` → `beginPracticeSession(session.practiceMode)`;
    in the existing `.onDisappear` → `endPracticeSession(completed: queue.resolveCurrent(using: resolveWord) == nil)`.
    Add `var practiceMode: PracticeSessionMode` to `FlashcardSession` (`Services/Practice/FlashcardSession.swift`): `.review/.today → .flashcards`, `.hardWords → .hardWords`, `.set → .catalogSet`.
  - `Practice/QuizView.swift`: only when `run == nil`: begin in `startQuiz()` after `quizStarted = true`; end in `.onDisappear` with `completed: currentIndex >= questions.count`. In the "Try again" button (~line 255) call `dailyStudy.endPracticeSession(completed: true)` first, before the state reset and `startQuiz()`, so each round is its own event.
  - `Practice/ListeningPracticeView.swift`: only when `run == nil`: begin in `startSession()` once questions exist; end in the existing `.onDisappear` with `completed:` = the same condition `body` uses to show `resultView`. "Try again" (~line 407): `dailyStudy.endPracticeSession(completed: true)` first, as in Quiz (the button exists only on the standalone result screen).
- `Remember/Views/Account/AccountView.swift`: `@Environment(AnalyticsConsentStore.self) private var analyticsConsent`; in `supportSection`, insert a row between Feedback and Privacy policy (with the same hairline divider):
  ```swift
  Toggle(isOn: Bindable(analyticsConsent).isEnabled) {
      HStack(spacing: AppSpacing.s) {
          IconTile("chart.bar", size: 36, font: .body)
          VStack(alignment: .leading, spacing: AppSpacing.xxs) {
              Text("Share anonymous usage statistics").font(.body).foregroundStyle(Color.appInk)
              Text("Which features you use. Not linked to your account, never your words.").font(.footnote).foregroundStyle(Color.subtleText)
          }
      }
  }
  .tint(Color.appAccentStrong)  // DESIGN.md: control tint
  .padding(AppSpacing.m)
  .frame(minHeight: 44)
  .accessibilityIdentifier("analyticsToggle")
  ```
  Update the `supportSection` doc comment. Previews at the end of the file: add `.environment(AppResources.preview.analyticsConsent)`.
  Design: this is the app's first `Toggle`. Make the row follow the AX rule of the study plan rows
  (AccountView.swift ~236-248): at `dynamicTypeSize.isAccessibilitySize` the icon + texts stack vertically
  (`AnyLayout(VStackLayout)`) so the switch keeps its own line and nothing clips. Design gate (mobile-ios-design §1.4):
  after implementing, capture simulator screenshots of the Support card with the row in light, dark and
  accessibility XXXL (AX5) into the scratchpad and get the user's approval before the PR leaves draft.

### Localization
- `Remember/Localizable.xcstrings`: add `Share anonymous usage statistics` → ru `Отправлять анонимную статистику`;
  `Which features you use. Not linked to your account, never your words.` → ru `Какие функции вы используете. Без привязки к аккаунту и без ваших слов.`

### Project, privacy, docs
- `project.yml`: `PostHog: url: https://github.com/PostHog/posthog-ios, exactVersion: 4.5.10` (latest 4.x tag on 2026-12-15 via `git ls-remote`); dependency `- package: PostHog` + `product: PostHog`.
- `Remember.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` (tracked; the wizard did not update it): after `xcodegen generate` run
  `xcodebuild -resolvePackageDependencies -project Remember.xcodeproj -scheme Remember` and commit the new pins (expect `posthog-ios` 4.5.10 and possibly `ohhttpstubs`, a package-level dependency of posthog-ios). Do not touch other pins.
- `Remember/PrivacyInfo.xcprivacy`: keep `NSPrivacyTracking` false and empty tracking domains. Product Interaction: PostHog events are not linked, but the existing entry also covers app_logs, which are linked to the signed-in account; a manifest/App Store Connect data type has one linked answer, so the existing entry stays `linked = true` (Analytics) and only its comment changes to "app_logs (linked, signed-in) and anonymous PostHog usage statistics (not linked)". If app_logs product events are dropped one day, flip it to false. Do NOT touch the `UserID` entry (no Analytics purpose). Add `NSPrivacyCollectedDataTypeCoarseLocation` (linked false, tracking false, Analytics; country from GeoIP). Add `NSPrivacyCollectedDataTypeOtherUsageData` (linked false, tracking false, Analytics) for SDK lifecycle events — mirrors what the SDK's own manifest declares (ProductInteraction + OtherUsageData, unlinked, Analytics; required-reason APIs UserDefaults CA92.1, SystemBootTime 35F9.1, FileTimestamp C617.1, shipped in the SDK bundle).
- `docs/privacy.html` / `docs/ru/privacy.html`: new section "Usage statistics" / "Статистика использования" after "Account": the app sends feature-usage events (which screens and features are used, counts, app/iOS version, device model) to PostHog (EU servers); PostHog derives the country from the IP address and does not store the IP to decide what to improve; anonymous: never words, text or email, not linked to the account (signed in or not), only a random per-install id; no ads, no tracking; turn off in Account › Share anonymous usage statistics. No deletion request is needed or possible: the data cannot be tied to a person. Add PostHog to the providers sentence.
- `docs/support.html` / `docs/ru/support.html`: one Q: "How do I turn off usage statistics? Account › Share anonymous usage statistics."
- `docs/architecture.md`: new `## Analytics` section (≤6 lines): PostHog EU via `Backend/PostHogAnalytics` (only importer); `AppLogQueue.analytics` forwards `ProductAnalytics.events` (snake_case); release builds only; consent in `AnalyticsConsentStore` (`analytics.enabled`, default on); anonymous: no identify/reset/person profiles (`.never`), so account deletion has nothing to delete in PostHog; `practice.session_finished` via `DailyStudyStore.begin/endPracticeSession`; `screen.viewed` via `logsScreen`. One line under Privacy pointing to it.

## Reuse

`LogEvent`/`LogValue` privacy-by-construction pipeline and `AppLogQueue` (one call site for all events);
`AppLog.shared` for code outside AppResources (same as `AppleTranslator`); `AppResources` injection
pattern (`uploader`); `AppLogSpy` and `RepositoryFakes` in tests; `IconTile`, `cardStyle`, `AppSpacing`,
support-row divider in AccountView; `TranslationAlternatives.normalized`; `E2ETestCase` helpers
(`openAccount`, `scrollTo`, `waitForValue`, `waitForHittable`).

## Data compatibility

No SwiftData change. New UserDefaults key `analytics.enabled` (absent = ON). No Supabase schema
change: new event names match the existing `app_logs.event` CHECK pattern and new property keys fit the
jsonb object (≤2048 bytes). Not in production, so no old-client concerns.

## Verification

Unit tests (RememberTests):
- `ProductAnalyticsTests` (new): `eventName` maps `study_day.plan_done` → `study_day_plan_done`, `word.added` → `word_added`; the set of events with a name equals the exact allowlist (fails when a new event is added without a decision); `practiceAnswered`, `storageFailed`, `syncFailed`, `authFailed`, `appLaunched` map to nil.
- `AppLogQueueTests`: with a `FakeAnalyticsSink` (records captures and setEnabled calls; put in `AppLogSpy.swift`): allowlisted event → one capture with snake name and the row's properties; `practice.answered` and `log(.syncFailed, error:)` → no capture; capture happens the same while signed out and signed in (`currentAccountID` set) — the sink receives no account id. No identity test: the protocol has no identify method, which is the smallest guarantee.
- `AnalyticsConsentStoreTests` (new): fresh defaults → `isEnabled == true`, sink got `[true]` at init; set false → defaults key false, sink got `false`; a second store on the same defaults reads false (this is the relaunch-persistence check; E2E cannot do it because `uiTest` wipes defaults per launch).
- `DailyStudyStoreTests` (or `StoreLoggingTests`) with `AppLogSpy`: begin(.quiz) + 3 practice answers (2 correct) + end(completed: true) → one `practice.session_finished` with count 3, correct_count 2, completed true, mode quiz; no begin → no session event; begin + end with 0 answers → none; begin(.today) then begin(.quiz) (nested) + answers → one event with mode today; flashcards `review(...)` answers are counted; begin(.quiz) + answers + end(completed: true) + begin(.quiz) + answers + end → two events (the "Try again" sequence).
- `AddWordDraftTests`: `logProperties` → `auto` for an untouched translation, `alternative` after `select(_:)`, `manual` after `setTranslation`, `dictated` true after `commitDictation`.
- `StoreLoggingTests`: `vocabulary.add(..., details:)` merges `translation`/`dictated` into `word.added`.
- `SourceHygieneTests`: `testOnlyTheAnalyticsBackendImportsPostHog` (copy of the FSRS test): `Remember` → `["Remember/Backend/PostHogAnalytics.swift"]`, tests and UI tests → `[]`.
- Unit tests for trivial one-liners (`logsScreen`, `pronounce`, quick action) are not added.

E2E (`RememberUITests/AccountFlowTests.swift`, shard `workspace`):
- `testUsageStatisticsToggleSwitchesOff` (on by default → off → still off after reopening the sheet): `launch(.basicVocabulary, auth: .signedOut)`; `openAccount()`; `scrollTo(element("analyticsToggle"))`; `waitForValue(… equals: "1")`; tap the switch (tap `app.switches["analyticsToggle"]`; if the tap lands on the label and the value does not change, tap `.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))` — decide once while running it locally and keep one form); `waitForValue "0"`; close with `Готово`; `openAccount()`; scroll; `waitForValue "0"`. Functional only; no frame asserts.
- DEBUG/UI-test never sends: guaranteed by construction (AC-2: UI tests use `AppResources.uiTest`, DEBUG `production()` has no client) and checked by code review + the manual check below; no E2E network assertion is possible.
- Fixture: existing `basicVocabulary` (no new fixture).

Commands (iOS 26 simulator by id; example `BB6497BE-CFF7-4D85-9787-67DFCFF4AA4D` = iPhone 17 Pro, iOS 26.5 — re-check with `xcrun simctl list devices available`):
```sh
cd /Users/kirilltkachyov/Documents/my-dictionary-posthog
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate
xcodebuild -resolvePackageDependencies -project Remember.xcodeproj -scheme Remember
xcodebuild -project Remember.xcodeproj -scheme Remember -onlyUsePackageVersionsFromResolvedFile \
  -destination 'platform=iOS Simulator,id=<ios26-id>' build | grep -E 'error:|warning:|SUCCEEDED|FAILED'
xcodebuild -project Remember.xcodeproj -scheme Remember -configuration Release \
  -destination 'platform=iOS Simulator,id=<ios26-id>' build | grep -E 'error:|warning:|SUCCEEDED|FAILED'   # compiles the #if !DEBUG path
scripts/check-localization.sh <DerivedData>
scripts/check-secrets.sh
xcodebuild -project Remember.xcodeproj -scheme RememberUnitTests -parallel-testing-enabled NO \
  -destination 'platform=iOS Simulator,id=<ios26-id>' test   # totals from the xcresult summary
xcodebuild -project Remember.xcodeproj -scheme RememberE2E -parallel-testing-enabled NO \
  -destination 'platform=iOS Simulator,id=<ios26-id>' -only-testing:RememberUITests/AccountFlowTests test
bash .github/scripts/check-e2e-shards.sh .github/workflows/ci.yml RememberUITests
```
`scripts/check-secrets.sh`: add to `patterns` the line `'phx_[A-Za-z0-9]{20,}'  # PostHog personal API key`. The embedded `phc_` project token is a public client key and matches no pattern.

PR labels: the change touches shared code (Stores/, Services/, `Localizable.xcstrings`, components used across screens) → per AGENTS.md no `e2e:` label (all shards). The changed E2E class `AccountFlowTests` is in shard `workspace`.

Manual checks:
- TestFlight/Release build on a device: PostHog EU › Activity shows `Application Opened`, `screen_viewed`, `word_added`, `practice_session_finished`; no `$exception`, no `$screen`, no `$autocapture`, no replay, no `$set` person properties beyond the distinct id.
- Toggle off → no new events after it (Activity); toggle on → events resume; sign in/out → distinct id unchanged and no person profile in PostHog › Persons; opt-out survives sign-out and relaunch; events carry `$geoip_country_code`.
- Debug simulator run with production wiring → no events in PostHog.
- AccountView toggle row: screenshots light/dark/AX5 approved by the user (design gate), VoiceOver reads title, subtitle and on/off.
- Ship privacy pages (GitHub Pages) before the build goes to testers.
- App Store Connect › App Privacy: Other Usage Data and Coarse Location → Analytics, "Not linked to you", not tracking; Product Interaction keeps Analytics and stays "Linked" only because of app_logs (see manifest note); User ID unchanged (no Analytics purpose); no Crash Data added.
- PostHog project 402183: re-point the starter dashboard insights built on `practice_answered` (answers per day, correct rate, answers by mode) to `practice_session_finished` (sum of `count`, sum of `correct_count`/sum of `count`, breakdown by `mode`; session count = event count). Project settings: enable "Discard client IP data" — required before any release build sends events.

## Risks

- Session events are logged on `onDisappear`; an app killed mid-session loses that session's event (acceptable; app_logs still has per-answer rows).
- `screen.viewed` logs on launch and every tab switch/sheet open: counts are "views", not "visits"; volume stays far below 1M/month pre-release.
- posthog-ios 4.5.10 has `swift-tools-version:6.2` and default traits (SessionReplay, CrashReporting, Surveys) → PLCrashReporter/libwebp are linked but inactive (binary size). XcodeGen cannot disable package traits; accepted.
- `enableSwizzling = false` reduces session-rotation precision (sessions rotate on open/background only); acceptable without replay.
- Anonymous by design: no cross-device or signed-in/guest analysis, and reinstalling creates a new id (inflates unique users slightly). Our UserDefaults and the SDK's stored opt-out can disagree only before the first `setEnabled` after setup, which re-applies ours; verify with the manual check.
- Follow-up: study reminders (`feature/study-reminders`, 3cc958f) are not on this branch; whichever PR merges second adds a `reminder.changed` event (enabled Bool, minutes Int) to the allowlist.
- The toggle in DEBUG builds changes only UserDefaults (no client); release behaviour is verified only manually.
- Remote PostHog project settings (error tracking, replay) cannot turn features on because the integrations are disabled locally; keep them off in the project anyway.

## Open questions

None. GeoIP (decision 5) and reminders (Risks › follow-up) are resolved.

## Approval

2026-12-16 — approved by user.
