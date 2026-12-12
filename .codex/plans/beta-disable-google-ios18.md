# Beta: remove unofficial Google Translate, minimum iOS 18 (lite)

Base: HEAD 5071c30. Preserve the pre-existing uncommitted changes listed in the task (auth/delete-account work,
feedback-todo.md, docs/architecture.md, Localizable.xcstrings, ...). Edit feedback-todo.md and architecture.md
in place, do not revert other hunks; no `git commit -a`.

## Goal
For the beta, stop calling the unofficial Google gtx endpoint (guideline 5.2.2; it already answers with a
"Sorry..." captcha page) and require iOS 18 so Apple Translation is always the primary translator.
Chain: Apple (device, installed packs) → MyMemory. Alternatives: MyMemory only. All Google translation code is
deleted; it can return later via a server proxy (.codex/plans/translation-providers.md). Google sign-in is untouched.

## Acceptance criteria
- AC-1: project.yml deployment target is iOS 18.0; regenerated Remember.xcodeproj shows
  IPHONEOS_DEPLOYMENT_TARGET = 18.0 for all targets.
- AC-2: no `#available(iOS 18…)` / `@available(iOS 18…)` remain in Remember, RememberTests, RememberUITests;
  other `#if` (simulator, canImport, DEBUG) unchanged.
- AC-3: `Translator.translate` walks `TranslationProviderFactory.translationChain()` = Apple → MyMemory and never
  calls `GoogleWebTranslator`; on Apple failure/skip it calls MyMemory; cancellation propagates without fallback or log;
  when every provider fails (not cancelled) it logs `translation.failed` once with language codes only and rethrows.
  Unit tests cover order, fallback, all-fail logging and cancellation.
- AC-4: `TranslationAlternativesService.fetch` makes only the MyMemory request; result is `[myMemoryCandidates]`.
- AC-4b: `grep -rniE "GoogleWebTranslator|parseGoogle|googleCode|gtx|translate\.googleapis|interfaceLanguage" Remember RememberTests RememberUITests`
  → empty. Google sign-in code/assets (GoogleLogo, `.google` auth provider, UI test sign-in taps) unchanged.
- AC-5: user-facing docs say iOS 18+ and list only Apple on-device + MyMemory (Translated srl) as translation
  services; Google sign-in text untouched.
- AC-6: clean build with zero warnings on an iOS 26 simulator; RememberUnitTests green.

## Changes

### project.yml
- Line 5-6: `deploymentTarget: iOS: "17.0"` → `"18.0"` (only place it is set; targets inherit). Run `xcodegen generate`.

### Remember/Services/Translation/AppleTranslator.swift
- Remove `@available(iOS 18.0, *)` at lines 12, 66, 84 (attributes only; the enclosing `#if canImport(Translation)` stays).
- `AppleTranslationHost.body` (~line 97-108): replace the `if #available(iOS 18.0, *) { … } else { content }` with
  `content.modifier(AppleTranslationHost18())` inside the existing `#if canImport(Translation)`; keep `#else content`.
  Update its doc comment ("does nothing on iOS < 18" → "hosts the Apple translation session").
  Keep the type name `AppleTranslationHost18` (rename is churn).

### NEW Remember/Services/Translation/TranslationProviderFactory.swift (run `xcodegen generate`)
Minimal slice of translation-providers.md (factory only; no remote config, no server/DeepL, no pack prompt).
Reuses the existing `TranslationService` protocol as the provider type (no new protocol).
```swift
enum TranslationProviderID: Equatable { case apple, myMemory }

enum TranslationProviderFactory {
    /// Beta order. Google was removed; it can return via a server proxy (translation-providers.md).
    static let translateOrder: [TranslationProviderID] = [.apple, .myMemory]

    static func make(_ id: TranslationProviderID) -> any TranslationService  // .apple → AppleTranslationProvider(), .myMemory → MyMemoryTranslator()
    static func translationChain() -> [any TranslationService] { translateOrder.map(make) }
}
```
- `AppleTranslationProvider: TranslationService` (same file): moves the current Apple block out of
  `Translator.translate` unchanged in behaviour: inside `#if canImport(Translation) && !targetEnvironment(simulator)`,
  `guard await AppleTranslationAvailability.canTranslateSilently(...) else { throw TranslationError.badResponse }`,
  then `try await Translator.withTimeout(seconds: 4) { AppleTranslationModel.shared.translate(...) }`;
  `#else throw TranslationError.badResponse` (simulator: skipped → next provider). Skip/failure is not logged.

### Remember/Services/Translation/TranslationService.swift
- `Translator.translate`: keep the DEBUG UI-test stub branch first, then
  `return try await translate(text, from: source, to: target, chain: TranslationProviderFactory.translationChain())`.
- Delete the inline Apple block (line ~31-45, incl. `#available`), the `GoogleWebTranslator` call and `webFallback`.
- Add the chain walk (replaces webFallback; testable with fakes):
  ```swift
  /// Tries providers in order. Cancellation propagates immediately (no fallback). Logs
  /// `translation.failed` (language codes + error only, never text) once, when all providers
  /// failed and the request was not cancelled; rethrows the last error.
  static func translate(_ text: String, from source: Language, to target: Language,
                        chain: [any TranslationService]) async throws -> String
  ```
  Body: `var lastError: Error = TranslationError.badResponse`; `for p in chain { do { return try await p.translate(...) }
  catch is CancellationError { throw CancellationError() } catch { lastError = error } }`;
  `if !Task.isCancelled { await AppLog.record(.translationFailed, error: lastError, [.language: .name(source.code), .targetLanguage: .name(target.code)]) }`; `throw lastError`.
  Note: unlike before, the Apple error is now also a candidate for `lastError` only if MyMemory is absent; with the beta chain the logged error is MyMemory's (same as today).
- `withTimeout`: `private` → internal (used by AppleTranslationProvider).
- Doc comment: "Walks TranslationProviderFactory.translationChain(): Apple offline (installed packs, device only)
  → MyMemory. Google was removed; it can return via a server proxy (translation-providers.md)."

### Remember/Services/Translation/TranslationAlternatives.swift
- Delete `static let interfaceLanguage = "ru"` and its comment (lines 173-174); its only caller is line 191.
- Delete `parseGoogle(_:)` (lines 84-117, incl. its doc comment).
- `fetch`: drop `async let google`; `return [await load(MyMemory url) { parseMyMemory }]` (keep the existing
  MyMemory `async let`/load call, just return it alone). No factory/order indirection for alternatives.
  Doc comment: "Returns [myMemoryCandidates]; never throws, [] on failure."
- `AddWordDraft.swift:30` consumes groups generically via `merge` — no change.
- Remove `TranslationAlternative.partOfSpeech` (line 5; struct keeps only `let text: String`). Every
  `TranslationAlternative(text: x, partOfSpeech: …)` → `TranslationAlternative(text: x)` (remaining MyMemory/merge sites
  ~127, 137, 145, 160 after parseGoogle is gone). `merge` (~154-157): delete the `if kept[index].partOfSpeech == nil …`
  POS backfill; the duplicate branch becomes empty → rewrite as `if indexByKey[key] == nil { indexByKey[key] = kept.count;
  kept.append(TranslationAlternative(text: text)) }`. Dedup/ordering otherwise unchanged.

### Remember/Stores/AddWordDraft.swift
- Line 56: `TranslationAlternative(text: primaryTranslation, partOfSpeech: nil)` → `TranslationAlternative(text: primaryTranslation)`.

### Remember/Views/Dictionary/AddWordView.swift (`alternativeChip`, ~300-329)
- Delete the `if let pos = option.partOfSpeech { Text(pos)… }` block (312-316). Keep the `VStack(alignment: .leading, spacing: 2)`
  wrapper (one child; avoids layout churn) or collapse to the `Text` — implementer keeps the VStack.
- Line 326: `.accessibilityLabel(option.text + …)` → `.accessibilityLabel(option.text)`. Identifier unchanged.
- No localization impact: POS text was raw provider data, not a catalog key. The catalog "noun" key belongs to
  the catalog `PartOfSpeech` domain type (CatalogIntroCard) — untouched. No xcstrings edit.

### DELETE Remember/Services/Translation/GoogleWebTranslator.swift (run `xcodegen generate`)

### Remember/Services/Language/Language.swift
- Delete `let googleCode: String // gtx sl/tl` (line 32) and `self.googleCode = code` (line 47). Not persisted
  (in-memory descriptor), no data impact.

### Remember/Services/UITestSupport/UITestLaunchConfiguration.swift
- Line 265 comment: "Raw groups `[google, myMemory]`…" → "Raw candidate groups so the real merge/validation
  still runs."
- Lines 269-273: drop the `partOfSpeech:` arguments: `TranslationAlternative(text: "дом")`, `(text: "жилище")`,
  `(text: "pies")`, `(text: "psina")`; keep `// l10n:data` markers and the `[…, []]` group shape.
  File has pre-existing uncommitted edits: touch only lines 265 and 269-273.

### RememberTests
- `AppleTranslationAvailabilityTests.swift` lines 10, 17: remove the `guard #available(iOS 18.0, *) else { throw XCTSkip… }`.
- `TranslatorLoggingTests.swift`: replace the `webFallback` helper with `Translator.translate("x", from: .russian, to: .polish, chain: [...])`
  using a private `FakeProvider: TranslationService` (closure-backed, records call order into a shared array). Cases:
  1. first succeeds → returns its value, second not called, no log;
  2. first throws, second succeeds → second's value, order [0,1], no log (Apple → MyMemory fallback);
  3. all fail → rethrows last error, `translation.failed` logged once with language codes, no text in values;
  4. first throws CancellationError → rethrows, second not called, nothing logged;
- NEW `RememberTests/TranslationProviderFactoryTests.swift`: `translateOrder == [.apple, .myMemory]`,
  `make(.myMemory) is MyMemoryTranslator`, `make(.apple) is AppleTranslationProvider`,
  `translationChain().count == 2`. (Guards against Google reappearing.)
- `TranslationAlternativesTests.swift`: delete the `googleZamek` fixture + its comment (lines 17-26),
  `testParseGoogleReadsTranslationDictionaryAndAlternatives`, `testParseGoogleSkipsMultiSegmentAlternativesAndHandlesNullDictionary`,
  `testParseGoogleReturnsEmptyForHtmlAndMalformedInput` (lines 28-~62), `testGoogleURLUsesDescriptorCodesAndInterfaceLanguage`
  (lines 142-154), and the `googleCode` assert in `testEveryLanguageBuildsPairsWithItsCodes` (line 168). Remove any
  helper/property left unused afterwards (check `pl_ru`, `de_ru` still used by MyMemory tests; keep if used).
- `TranslationAlternativesTests.swift`: `alt(_ text:, _ pos:)` helper (13-14) → `alt(_ text: String)` returning
  `TranslationAlternative(text: text)`; in `testMergeDedupesCaseInsensitivelyExcludesPrimaryAndSourceAndCaps`
  (106-111) drop the `"сущ."` args (`alt("замок")`, `alt("ЗАСТЁЖКА")`, `result.first == alt("застёжка")`).
  The Google fixture asserts at 32-33 go away with the parseGoogle tests.
- `AddWordDraftTests.swift`: helper 47-48 same change; lines 183/185 drop `"сущ."`.
- `LanguageTests.swift:31`: delete the `googleCode` assert.
- RememberUITests: no iOS 18 sites, no Google translation references (Google hits there are sign-in — untouched).

### Comments mentioning iOS 17 (accuracy only)
- `Views/Catalog/CatalogRoute.swift:4` and `Services/Workspaces/WorkspaceBackfill.swift:36` describe iOS 17
  behaviour as rationale; leave them (still valid history, no code branch).

### Docs
- AGENTS.md:4 "iOS 17+" → "iOS 18+".
- README.md lines 64-72: rewrite the whole "Перевод" bullet list. Drop the iOS 17/Google bullet (64-66) and the
  "обновите до iOS 18" bullet (67-69); rewrite 70-72 (currently "Apple → Google → MyMemory … в Google и MyMemory")
  to: "Требуется iOS 18+. Перевод: офлайн-перевод Apple, если языковой пакет скачан, иначе MyMemory по сети.
  Короткие записи (до 4 слов и 60 символов) дополнительно отправляются в MyMemory, чтобы показать варианты —
  даже при офлайн-переводе Apple." Keep line 73 (editable translation).
- docs/index.html:34 "iOS 17 and later" → "iOS 18 and later"; docs/ru/index.html:34 "iOS 17" → "iOS 18".
- docs/privacy.html:38: only change the service list and plural: "Google Translate and MyMemory (Translated srl)" →
  "MyMemory (Translated srl)", "services" → "service". docs/ru/privacy.html:39: same, list + plural only
  ("веб-сервису перевода MyMemory (Translated srl)"). No other wording changes.
  Lines 47/53 (sign-in) untouched.
- docs/architecture.md: line 3 and 46 → iOS 18; line 38 drop `GoogleWebTranslator.swift` from the implementations
  list; ~74 "(Google `dt=bd/at`, MyMemory `matches`)" → "(MyMemory `matches`)";
  ~614-615 "On physical devices: Apple with a 4-second timeout → MyMemory. Apple is skipped in the simulator.";
  ~614 chain sentence → "`Translator` walks `TranslationProviderFactory.translationChain()`: on physical devices Apple
  (4-second timeout) → MyMemory; Apple is skipped in the simulator. Cancellation propagates without fallback;
  `translation.failed` is logged once when all providers fail." ~620-621: replace only the first sentence
  ("Google uses an unofficial endpoint without a key.") with "Google translation was removed (unofficial endpoint);
  it can return via a server proxy (.codex/plans/translation-providers.md)." — keep the
  MyMemory filtering description that follows verbatim. Add one bullet: "`TranslationProviderFactory` holds the
  provider order (`translateOrder` Apple → MyMemory) and builds providers via
  `make(_:)`; `AppleTranslationProvider` wraps availability check + timeout." ~626 alternatives "fetched from
  MyMemory".
- .codex/plans/feedback-todo.md:36: mark the Google decision `[x]`: Google translation removed (this plan), minimum iOS 18;
  next step translation-providers.md.

## Verification
- New files: `Remember/Services/Translation/TranslationProviderFactory.swift`,
  `RememberTests/TranslationProviderFactoryTests.swift`; deleted `GoogleWebTranslator.swift` → `xcodegen generate` required.
- Build Remember on an iOS 26 simulator (by id), zero warnings;
  `scripts/check-localization.sh` (no catalog changes expected).
- RememberUnitTests on the same simulator; check totals via xcresult.
- `grep -rn "available(iOS" Remember RememberTests RememberUITests` → empty;
  AC-4b grep → empty.
- Unit tests: TranslatorLoggingTests (chain order/fallback/logging/cancellation), TranslationProviderFactoryTests.
- No E2E change: grep shows no RememberUITests assertion on POS text ("существительное"/"rzeczownik" appear only in the
  stub); chips are found by `translationOption-<text>` identifiers, which are unchanged. Small visual change only
  (chip loses its POS caption), no flow change → no new E2E.
- `grep -rn "partOfSpeech" Remember RememberTests RememberUITests | grep -v Catalog` → only catalog-domain hits
  (CatalogIntroCard, CatalogTestSupport, CatalogSyncAndWorkspaceTests); none on `TranslationAlternative`.
- Manual on device (iOS 18+): add a new word with the language pack downloaded (Apple result, offline works)
  and not downloaded (MyMemory result); «Варианты» chips still appear (from MyMemory, text only, VoiceOver reads just the text).

## Risks
- Factory is a static order, not remote config; Google re-enable needs an app update (accepted, remote config out of scope).
- Users on iOS 17 can no longer install the update (accepted: not in production).
- MyMemory quality/rate limits now carry all non-Apple translations; daily anonymous quota may be hit in beta.
- Variants list shrinks (no Google dictionary terms); chips no longer show a part-of-speech caption — expected.
- Re-adding Google later means rewriting the client/parser (via the proxy); accepted.
- Pre-existing uncommitted edits in architecture.md/feedback-todo.md: edit hunks carefully, do not stage unrelated work.

## Decisions
- Factory included in this task (user, 2026-12-11). Only the factory part of translation-providers.md;
  out of scope: Edge Function/server proxy, DeepL, remote config, language pack download prompt.
- Factory reuses `TranslationService` as the provider protocol (no new `TranslationProvider` protocol).
- Google translation code removed (user, 2026-12-11): GoogleWebTranslator, parseGoogle, `Language.googleCode`,
  their tests.  No `alternativesOrder` (dead `.apple` branch dropped); empty-chain test dropped (unreachable).
- partOfSpeech removed from alternatives (user, 2026-12-11). Catalog `PartOfSpeech` domain type and its
  "noun" etc. catalog keys untouched (not used by this field).

## Approval

2026-12-11 — approved by user.
