# Offline translation pack (Apple Translation) — wizard step + Account row

Base: HEAD b1f7f0c. Pre-existing ` M Remember/InfoPlist.xcstrings` is not ours — do not touch or stage it.
Context: `.codex/plans/translation-providers.md` step 1 (Apple on-device first, MyMemory fallback).
Design: `.codex/plans/offline-translation-pack/mockups.html`, direction A (approved).

## Goal

Offer the user the Apple Translation language pack for their pair so that main translation
runs on the device (Google is gone; without a pack only MyMemory remains):
a wizard step after the translation language and an "Offline translation" row in Account.

## Constraints (user instructions, verbatim)

> Предложить пользователю скачать языковой пакет Apple Translation для его пары (iOS 18+), чтобы основной перевод шёл на устройстве (Google отключён, дальше только MyMemory).
> 1. Мастер: после выбора языка перевода — шаг «Офлайн-перевод» с кнопкой скачать (системный диалог через TranslationSession.prepareTranslation() в .translationTask) и «Пропустить».
> 2. Настройки/Аккаунт: строка «Офлайн-перевод» со статусом пары (LanguageAvailability: installed / supported / unsupported) и кнопкой скачать.
> Не показывать на iOS 17 и для неподдерживаемых пар.
> Код: статус и запуск загрузки — в Services/Translation (рядом с AppleTranslationAvailability in AppleTranslator.swift), во View только вызов. Логи (AppLog): только languages + status, без текста. Строки en+ru в каталогах.
> Тесты: unit на маппинг статуса → состояние UI; E2E (UITEST_FIXTURE) — шаг мастера виден и пропускается. Реальную загрузку проверить вручную на устройстве (симулятор не поддерживает Translation).

Approved-design constraints (from the caller): wizard step only when the pair status is `.supported`;
step numbering counts it only when shown; Account row lives inside the existing "Study plan · pair"
section; `prepareTranslation` must run from a `.translationTask` attached to the wizard / Account view
itself, never the root `AppleTranslationHost` while a sheet is up.

iOS 17: `project.yml` deploymentTarget is `iOS: "18.0"`, so "not on iOS 17" is satisfied by the
target; no `#available` checks are added.

## Acceptance criteria

- AC-1 After "Translate into which language?" → Next, if the pair's pack status is `supported`, a step
  "Download the official Apple translation?" appears (no message) with the card (green "Recommended" header strip, icon, pair line, 2 checks, iOS-dialog note),
  "Download" and "Skip". Kicker counts it ("Step 3 of 4" without sign-in/topics; it is absent from the total otherwise).
- AC-2 Status `installed` or `unsupported` (or a language with no `appleIdentifier`) → no step; numbering unchanged from today.
- AC-3 "Skip" → next step (topics if the pair has a catalog, else daily load). No log, no download.
- AC-4 "Download" → the iOS download dialog appears over the wizard (device); after it returns
  (downloaded, cancelled or error) the wizard goes to the next step. Back from the next step returns to this step.
- AC-5 Account › "Study plan · pair": status `supported` → row "Offline translation", subtitle "Not downloaded",
  "Download" button; `installed` → subtitle "Works without internet" + green "Downloaded" badge with checkmark;
  `unsupported` → no row. After a download from Account the row refreshes.
- AC-6 After a download the next translation of that pair uses Apple on-device (existing `canTranslateSilently` = installed).
- AC-7 Each download attempt logs one `translation.pack_download` event with only term/target language codes and the resulting status name.
- AC-8 All new strings exist in `Localizable.xcstrings` with `en` and `ru`; `scripts/check-localization.sh` passes.
- AC-9 No crash: the system dialog is presented from the wizard/Account presentation, not the root host (device check).

## Design spec

Tokens only (DESIGN.md / Theme.swift); no new tokens, no new shared components.

Wizard step — variant A·2 (mockups.html section 1b; `WizardPage`, no tile, no message):
- Title "Download the official Apple translation?" / RU "Скачать официальный перевод Apple?". No message text under the title: `WizardPage.message` becomes optional (`LocalizedStringKey?`, default nil; the header skips the `Text` when nil). Existing call sites stay unchanged.
- Content: one `.cardStyle(cornerRadius: AppRadius.card)` with `.clipShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))` so the strip follows the corners:
  - Header strip, full width: `Label("Recommended", systemImage: "checkmark")`, `.font(.footnote.weight(.bold))`, `.frame(maxWidth: .infinity)`, padding v `AppSpacing.xs`, background `Color.appMastery`, foreground `Color.appMasterySurface` (the on-colour pair: light #E3F1E8 on #25704C ≈ 5.4:1, dark #1C3125 on #8BD3A8 ≈ 7.5:1, both pass 4.5:1; white would fail on the dark-mode green). Text + icon, not colour-only. No new token.
  - Body, centered (`VStack(alignment: .center, spacing: AppSpacing.s)`, padding `AppSpacing.m`, `multilineTextAlignment(.center)`):
    - `Image(systemName: "arrow.down.circle")` `.font(.largeTitle)`, `.foregroundStyle(Color.appAccentText)`, no background tile, `accessibilityHidden`.
    - Pair line `Text(verbatim: "\(term.flag) \(term.localizedName) ← \(translation.flag) \(translation.localizedName)")` `.font(.body.weight(.semibold))`; a11y label "Pack: <term> – <translation>" (`names.inline`).
    - Two rows `Label(text, systemImage: "checkmark")`, icon `Color.appMastery`, text `Color.appInk`, `.font(.subheadline)`: "Better translation quality", "Works offline". Each row is one VoiceOver element. Keep them left-aligned as a group inside the centered body (`fixedSize` VStack), so wrapped lines stay readable.
    - Note `.font(.footnote)`, `Color.subtleText`: "About 100–200 MB. iOS will show the download dialog." (grey, A1 style) (inside the card, not the `WizardPage` footnote).
- Action (unchanged): primary `Button("Download")` `PrimaryButtonStyle()` id `wizardOfflinePackDownload`; plain "Skip" styled like "Continue without an account", id `wizardOfflinePackSkip`; both disabled while the download runs.
- AX sizes: `WizardPage` already scrolls the action; the strip and body wrap.

Account row (in the study-plan card, after Per day / Topics, same divider pattern):
- HStack, padding `AppSpacing.m`, minHeight 44: VStack(title "Offline translation" `.body` `appInk`, subtitle `.subheadline` `subtleText`), Spacer, trailing:
  - `.notDownloaded`: `Button("Download")` `.buttonStyle(.bordered)` `.tint(Color.appAccentText)` `.controlSize(.small)`, id `offlinePackDownload`; disabled while running.
  - `.downloaded`: the same badge as the wizard but text "Downloaded", icon `checkmark`.
- Whole row `.accessibilityElement(children: .contain)`, id `offlineTranslationRow`; AX sizes: switch HStack to VStack like `studyPlanRow` does.

## Changes by file

### Services

`Remember/Services/Translation/AppleTranslator.swift`
- Remove the `#if canImport(Translation)` guards (the iOS 18 target always has the framework; `import Translation` unconditional). Keep `AppleTranslationHost` as is otherwise.
- Add next to `AppleTranslationAvailability`:
  ```swift
  /// What the wizard step / Account row show for the pair's Apple language pack.
  enum OfflinePackState: Equatable { case hidden, notDownloaded, downloaded }
  ```
- In `enum AppleTranslationAvailability` add:
  - `static func packState(_ status: LanguageAvailability.Status) -> OfflinePackState` — `.installed → .downloaded`, `.supported → .notDownloaded`, `.unsupported`/`@unknown default → .hidden`.
  - `static func packState(from source: Language, to target: Language) async -> OfflinePackState` — `#if DEBUG` if `UITestLaunchConfiguration.current` is set, return `UITestLaunchConfiguration.current.offlinePack.state`; missing `appleIdentifier` → `.hidden`; else `packState(await LanguageAvailability().status(from:to:))`. Extract the identifier → `Locale.Language` conversion into a private `static func languages(_:_:) -> (Locale.Language, Locale.Language)?` and reuse it in `canTranslateSilently(from:to:)`.
  - `static func downloadConfiguration(from: Language, to: Language) -> TranslationSession.Configuration?` — nil for missing identifiers, and `#if DEBUG` nil under UI tests (the simulator has no Translation; the view then just advances/refreshes).
  - `static func download(with session: TranslationSession, from: Language, to: Language) async -> OfflinePackState` — `try? await session.prepareTranslation()` (errors/cancel are fine: we re-read the status), then `let state = await packState(from:to:)`, log `AppLog.shared.log(.translationPackDownload, [.termLanguage: .name(source.code), .targetLanguage: .name(target.code), .status: .name(<status raw name>)])` (use the state names `hidden`/`notDownloaded`/`downloaded`; give `OfflinePackState` `String` raw values for `.name(_:)`), return state. (Use whatever `AppLog` call form `TranslationService.swift` uses for `translationFailed`.)
- Update the comment on `canTranslateSilently`: packs are now downloaded only via the explicit offer (wizard / Account), where the dialog is presented from that view's own `.translationTask`.

`Remember/Services/Logging/AppLog.swift`
- `LogEvent.translationPackDownload = "translation.pack_download"`; `LogKey.status`. Update any exhaustive event/key list tests in `RememberTests/AppLogTests.swift` if they enumerate cases.

`Remember/Services/Workspaces/WorkspaceGate.swift`
- `WizardStep` gains `offlinePack`. `WorkspaceWizardSteps.steps(offersSignIn:includesOfflinePack: Bool = false, includesTopics:)` → order `signIn?, studied, translation, offlinePack?, topics?, dailyLoad`.
- `static func includesOfflinePack(_ state: OfflinePackState, onStep: Bool) -> Bool { onStep || state == .notDownloaded }` — the step stays counted once the user is on it or past it, so a download that flips the status does not renumber the steps.

`Remember/Services/UITestSupport/UITestLaunchConfiguration.swift` (DEBUG only)
- `static let offlinePackKey = "UITEST_OFFLINE_PACK"`; `var offlinePack: UITestOfflinePack = .unsupported`; parse like `games` (unknown → `ParseError.unknownOfflinePack` with known list); include in the "any key set" guard and the initializer.
- `enum UITestOfflinePack: String, CaseIterable, Sendable { case unsupported, supported, installed; var state: OfflinePackState }`. Default `unsupported` keeps every existing test's wizard unchanged.

### Stores

None — pack state is transient view state read from the service; nothing persisted.

### Views

`Remember/Views/Workspaces/WorkspaceWizardView.swift`
- `@State private var offlinePack: OfflinePackState = .hidden`, `@State private var packConfiguration: TranslationSession.Configuration?`.
- `.task(id: "\(studied.code)-\(translation?.code ?? "")")` on the NavigationStack: first `offlinePack = .hidden` (before the await, so a stale status from the previous pair never shows or skips the step), then `offlinePack = translation == nil ? .hidden : await AppleTranslationAvailability.packState(from: studied, to: translation!)` (write with `guard let`).
- `steps` passes `includesOfflinePack: WorkspaceWizardSteps.includesOfflinePack(offlinePack, onStep: path.contains(.offlinePack))` (rule lives in the service, see WorkspaceGate.swift).
- Translation step Next: `offlinePack == .notDownloaded ? path.append(.offlinePack) : continueAfterTranslation()` where `continueAfterTranslation()` = `hasCatalog ? showTopics() : showDailyLoad()` (also used by the new step).
- `stepView` case `.offlinePack: offlinePackStep(position)` per the Design spec (pass no message; make `WizardPage.message` optional as specified). Download: `packConfiguration = AppleTranslationAvailability.downloadConfiguration(from:to:)`; if nil → `continueAfterTranslation()`.
- `.translationTask(packConfiguration) { session in offlinePack = await AppleTranslationAvailability.download(with: session, from: studied, to: translation); packConfiguration = nil; continueAfterTranslation() }` attached to the `offlinePackStep` page view (inside the wizard's own presentation, not the root). Guard against double advance (`isDownloading` flag, buttons disabled while set).

`Remember/Views/Account/AccountView.swift`
- `@State private var offlinePack: OfflinePackState = .hidden`, `@State private var packConfiguration: TranslationSession.Configuration?`.
- `.task(id: workspaces.active?.id)` → `offlinePack = await AppleTranslationAvailability.packState(from: pair.term, to: pair.translation)` (hidden without an active workspace).
- In `studyPlanSection` card: when `offlinePack != .hidden`, divider + `offlinePackRow` (Design spec). Download → `downloadConfiguration`; nil → nothing.
- `.translationTask(packConfiguration) { session in offlinePack = await …download(with:from:to:); packConfiguration = nil }` attached to the study-plan section (inside the Account sheet).

`Remember/Localizable.xcstrings` — add en + ru (reuse keys that already exist; "Download"/"Skip"/"Downloaded" do not exist yet):

| en | ru |
|---|---|
| Download the official Apple translation? | Скачать официальный перевод Apple? |
| Recommended | Рекомендуем |
| Better translation quality | Качественнее перевод |
| Works offline | Работает без интернета |
| Works without internet (Account subtitle) | Работает без интернета |
| About 100–200 MB. iOS will show the download dialog. | Около 100–200 МБ. iOS покажет окно загрузки. |
| Pack: %@ – %@ (a11y) | Пакет: %@ – %@ |
| Download | Скачать |
| Skip | Пропустить |
| Offline translation | Офлайн-перевод |
| Not downloaded | Не скачан |
| Downloaded | Скачан |

`docs/architecture.md` — Translation row: one sentence on `OfflinePackState`, the wizard step / Account row and that the download dialog runs from their own `.translationTask`, not the root host.

### Tests

- `RememberTests/AppleTranslationAvailabilityTests.swift`: `testPackStateMapping` (installed→downloaded, supported→notDownloaded, unsupported→hidden); `testLanguageWithoutAppleIdentifierHidesPack` (async, like the existing nil-identifier test; note unit tests run without UITest env so the stub is off).
- `RememberTests/CatalogSyncAndWorkspaceTests.swift` (next to existing `WorkspaceWizardSteps` asserts): steps with `includesOfflinePack: true` with/without sign-in and topics; position of `.offlinePack`; `includesOfflinePack`: notDownloaded → true, downloaded/hidden → false when not on the step, any state → true with `onStep: true`.
- `RememberTests/UITestSupportTests.swift`: `UITEST_OFFLINE_PACK=supported` parses; unknown value throws; default is `.unsupported`.
- `RememberUITests/E2ETestCase.swift`: `enum OfflinePackState: String { case unsupported, supported, installed }`, `launch(..., offlinePack:)` → `UITEST_OFFLINE_PACK`.
- `RememberUITests/WorkspaceFlowTests.swift`: `testOfflinePackStepShownAndSkipped` and Account row (see Verification).

## Reuse

`WizardPage` (+ its `footnote` info line), `PrimaryButtonStyle`, the "Continue without an account" plain-button style, `cardStyle`, study-plan divider pattern, `Color.appMastery`/`appMasterySurface`/`appAccentText`/`subtleText`/`appInk`, `AppSpacing`/`AppRadius`, `Language.appleIdentifier`/`flag`/`localizedName`/`names.inline`, `AppLog` `.name` values and existing `termLanguage`/`targetLanguage` keys, `UITestLaunchConfiguration` parse pattern, `E2ETestCase.launch` helpers (`kicker`, `tapRow`, `waitForHittable`, `openAccount`).

## Data compatibility

No SwiftData or Supabase changes; nothing persisted (status is re-read from `LanguageAvailability` on each appearance). Existing words/workspaces untouched. Translation chain unchanged (`canTranslateSilently` still requires `.installed`).

## Verification

Unit (RememberUnitTests): the tests listed above, plus existing `AppleTranslationAvailabilityTests`, `UITestSupportTests`, `AppLogTests` green.

E2E (`RememberE2E`, locally only `-only-testing:RememberUITests/WorkspaceFlowTests`; PR label `e2e:workspace`):
1. `testOfflinePackStepShownAndSkipped`: `launch(.freshInstall, offlinePack: .supported)` → `wizardContinueWithoutAccount` → `wizardNextButton` → `wizardTranslationNextButton` → assert `wizardOfflinePackSkip` hittable, `wizardOfflinePackDownload` exists, `kicker("Шаг 4 из 5")` → tap `wizardOfflinePackSkip` → `dailyLoad-10` hittable → `wizardStartButton` → `waitForToday()` → `openAccount()` → `offlineTranslationRow` exists (same supported stub, cross-screen check, no extra launch).
2. Existing `testFreshInstallWizardCreatesWorkspace` (default `unsupported`) still asserts "Шаг 1 из 4" and goes translation → dailyLoad directly — covers AC-2 without a new test.
Fixtures: reuse `freshInstall`; only the new `UITEST_OFFLINE_PACK` stub, no new fixture. No visual asserts.

Build: `xcodegen generate` not needed (no new files); `xcodebuild -scheme Remember build` zero warnings on the iOS 26 simulator; `scripts/check-localization.sh <DerivedData>`.

Manual (physical device, iOS 18+ and 26; simulator has no Translation):
- Fresh install pl ← ru with the pack not installed: step appears; Download shows the iOS dialog over the full-screen wizard (no crash); after download the wizard proceeds; Account shows "Downloaded".
- Same from "New language…" sheet (wizard as a sheet over the tabs) — no `_setSheetConfiguration:` crash.
- Cancel in the iOS dialog → wizard proceeds; Account shows "Not downloaded" + Download; download from Account works and the row flips.
- Pack installed → no step; unsupported pair (if any) → no step, no row.
- Add Word after download translates offline (airplane mode).
- Light/dark and AX5 screenshots of the step and the Account row; VoiceOver reads badge text and the 2 checks.
- Console: `translation.pack_download` has only language codes + status.

## Risks

- `prepareTranslation()` presentation from a view inside a full-screen cover/sheet is the crash area noted in `AppleTranslationAvailability`; mitigated by attaching `.translationTask` to the wizard page / Account section, but only verifiable on device.
- `prepareTranslation()` may return before the download finishes (status still `supported`); the wizard advances anyway and Account shows "Not downloaded" until reopened. Acceptable; Account re-reads on appear.
- Status is read asynchronously; a very fast Next tap before the read finishes skips the step (falls back to today's flow). Acceptable.
- The step total can change while an earlier step is on screen ("Step 1 of 4" → "Step 1 of 5") when the status read finishes or the pair changes. Accepted; the status is known before the step itself is reached.
- Pack direction: status is checked term → translation (the main Add Word direction); the reverse direction is not checked separately.
- Removing `#if canImport(Translation)` is a small unrelated-looking diff; it is safe with the iOS 18 target.

## Decisions

- After the iOS download dialog returns (downloaded, cancelled or failed), the wizard always moves on to the next step; Account offers a retry.
- The `#if canImport(Translation)` guards in `AppleTranslator.swift` are removed (iOS 18 target).
- The Account "Download" button is a small bordered accent button (`.bordered`, `.controlSize(.small)`, `.tint(Color.appAccentText)`).
- Wizard step uses variant A·2 (mockups.html section 1b).
- 2026-12-11 device feedback: Downloading… state, wizard can continue during download.

## Open decisions

None.

- 2026-12-11: user approved the wizard design (mockups.html section 1b, A·2 final). Plan approval still pending.

- Plan review: mark `AppleTranslationAvailability.download(with:from:to:)` `@MainActor` (AppLog is main-actor; called only from `.translationTask`).

## Approval

2026-12-11 — approved by user.
