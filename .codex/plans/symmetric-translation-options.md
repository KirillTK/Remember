# Symmetric "Translate into" options

## Goal
For any studied language, the translation choices are ru, uk, then every other `Language.studyOrder`
language except the studied one: pl → ru, uk, en, de; en → ru, uk, pl, de; de → ru, uk, pl, en.
The same-language pair stays impossible.

## Constraints (user instructions verbatim)
- Replace the static translationOrder with one helper derived from studyOrder (e.g. translationOptions(for study: Language)). Every picker uses it: onboarding/wizard, Account language settings, and any workspace/pair creation path. Grep every translationOrder caller.
- If the user changes the study language and the current target becomes invalid (same language), choose a valid default (ru, else the first option) in the store, not the view.
- Check that every new pair works end to end: Apple Translation availability and the offline language pack card (current branch feature/offline-translation-pack), MyMemory langpair, TTS/dictation and OCR codes, Script-based side detection. Latin↔Latin pairs (en↔de, pl↔de) can't be told apart by script. Find where LanguageDetector/Script picks the side and handle same-script pairs.
- Existing pairs and stored words remain unchanged (no migration, legacy pairs still load).
- en + ru strings for any new or changed copy.
- Tests: unit tests for translationOptions (each study language, no same-language pair, ru/uk always first) and for side detection on a same-script pair. Add or update an E2E scenario on a fixture that picks learn en → translate into de in the language picker.

## Findings (why the change is small)
- Only production caller of `translationOrder`: `WorkspaceLabels.translationLanguages(for:)`
  (Services/Workspaces/WorkspaceLabels.swift:72). Every picker (onboarding in RootTabView, "New
  language" in WorkspaceTitleMenu, Account/WorkspaceManagerView) goes through `WorkspaceWizardView`,
  which reads `choices.translationLanguages(for:)` (line 168) and `choices.translation(afterStudying:current:)`
  (line 330). So one change in `Language` + `WorkspaceLabels` covers all paths.
- The "valid default on study change" logic already lives outside the view in
  `WorkspaceLabels.translation(afterStudying:current:)` (Services value type); it returns ru
  unless the studied language is ru. No new store code needed; its existing behaviour already
  satisfies "ru, else first option" for every selectable study language (ru is never studied in
  studyOrder).
- Same-script pairs are already handled: `LanguagePair.isSameScript` makes `detectSide` return nil,
  `AddWordDraft` then uses the explicit `inputSide` control (AddWordView shows `inputSideControl`
  and `sameScriptInfo` when `pair.isSameScript`), `ScanResultDraft` defaults to `.term`,
  `WorkspaceStore.swift:77` already special-cases same-script. pl↔en (same script) ships today, so
  en↔de / pl↔de / de↔en reuse that path. No detector change.
- Provider codes are per-language, not per-pair: AppleTranslator uses `appleIdentifier` (all of
  pl/en/de non-nil), MyMemory uses `myMemoryCode|myMemoryCode`, TTS/OCR use `speechCode`/`ocrCode`.
  The offline pack card asks Apple availability for the active pair's identifiers, so it works for
  any pair with both identifiers. No change.

## Decisions
- D1 (user): new pairs get the full guided catalog in this task. Checked: catalog-terms-pl/de.json
  hold the same 772 ids as the gloss files, each with term + example (no missing examples).
  catalog-glosses-en.json is identical to catalog-terms-en.json (0 term/gloss or example
  differences), so a terms file already is a gloss file in content. Choice: `CatalogLoader.join`
  falls back to the terms of `translation` when no gloss file exists for it (no duplicated
  content, no new JSON). German glosses keep their articles ("das Wasser"): acceptable and useful
  (gender), consistent with how de terms are shown; no stripping.
- D2 (user): ru/uk are never study languages (legacy exception only); `defaultTranslation` stays
  as is. The default after a study-language change lives in `WorkspaceLabels`
  (Services, `translation(afterStudying:current:)`), not in the view; the view only calls it.

## Acceptance criteria
- AC-1 Wizard step 2 after choosing en lists ru, uk, pl, de (in that order); en is not listed.
- AC-2 After choosing de: ru, uk, pl, en. After choosing pl: ru, uk, en, de.
- AC-3 ru stays preselected after any study-language change among pl/en/de; switching study from pl
  (with en chosen) to en resets the target to ru.
- AC-4 Creating learn en → translate into de creates the workspace "🇬🇧 English" and opens it.
- AC-5 Restorable legacy pairs still append their translation (e.g. fr) after the options; existing
  workspaces and words load unchanged.
- AC-6 In an en→de workspace, Add Word shows the input-side (direction) control as for pl↔en.
  Covered by unit tests (`isSameScript`/`detectSide` nil for en→de, pl→de) plus the existing
  pl↔en path (`testSameScriptDirectionControl`); no new E2E.
- AC-7 en→de, de→en, pl→de, de→pl, en→pl and pl→en have a guided catalog (wizard shows the
  topics step, `CatalogStore.hasCatalog` true); pl←ru/uk and en/de←ru/uk unchanged.

## Changes by file
1. `Remember/Services/Language/Language.swift`
   - Delete `static let translationOrder`.
   - Add, next to `studyOrder`:
     ```swift
     /// Wizard step 2 for `study`: ru, uk, then the other studied languages; never `study` itself.
     static func translationOptions(for study: Language) -> [Language] {
         ([.russian, .ukrainian] + studyOrder).filter { $0 != study }
     }
     ```
     (Doc comment of `studyOrder` unchanged.)
2. `Remember/Services/Language/LanguageCodes.swift:5` — comment: replace
   `Language.translationOrder` with `Language.translationOptions(for:)`.
3. `Remember/Services/Workspaces/WorkspaceLabels.swift:72` — `to: Language.translationOptions(for: term)`.
   Nothing else; `translation(afterStudying:)` and `defaultTranslation` stay.
4. `Remember/Services/Catalog/CatalogLoader.swift` `join` (line ~130): replace the guard with
   ```swift
   guard let terms = bundle.terms[term] else { return nil }
   // Study languages have no gloss file; their term file is the gloss (identical shape, same ids).
   guard let glosses = bundle.glosses[translation]
           ?? bundle.terms[translation]?.mapValues({ CatalogBundle.Gloss(gloss: $0.term, example: $0.example) })
   else { return nil }
   ```
   Update the doc comment ("the gloss file of `translation`, else its term file"). Same-language
   pairs never reach here (wizard forbids them). Do not touch `glossLanguages` or the files.
5. Views: none. Strings: none (language names already exist in en+ru for pl/en/de).

## Reuse
`WorkspaceLabels` (choices + default), `LanguagePair.isSameScript`/`detectSide`, AddWordView
input-side control, `WorkspaceWizardView`, `LanguageChoiceCard`. No new Theme/Components.

## Data compatibility
No SwiftData or server change; `LanguageCodes.supported` unchanged, so no `capabilityVersion`
bump. Existing pairs (incl. pl→en, legacy fr pairs) load as before; new pairs (en→pl, en→de,
de→pl, de→en, pl→de) use existing supported codes and `WorkspaceID.make`.

## Verification
Unit tests (RememberTests):
- `LanguageTests.swift:11` — replace the translationOrder assertion with
  `testTranslationOptions`: for pl → [ru, uk, en, de], en → [ru, uk, pl, de], de → [ru, uk, pl, en];
  for every `studyOrder` language: first two are ru, uk, does not contain itself, count == 4.
- `LanguageTests` same-script: add `en→de` case: `LanguagePair(term: .english, translation: .german)`
  `isSameScript == true`, `detectSide("Haus") == nil`; and `pl→de` same.
- `WorkspaceLabelsTests.swift:77` — uniqueness check over `translationOptions(for:)` for each study language.
- `WorkspaceLabelsTests.swift:104-106` — expected values become
  `Language.translationOptions(for: .french)` (= [ru, uk, pl, en, de]),
  `translationOptions(for: .russian) + []` → note `.russian` options = [uk, pl, en, de] and the
  deleted pair's `.polish` translation is already in the list, so expect `translationOptions(for: .russian)`;
  `.polish` → `translationOptions(for: .polish)`. Re-read the fixture setup at lines ~95-106 and
  keep each test's intent (legacy translation appended only when absent).
- `CatalogLoaderTests`: decode a small inline bundle with terms en+de and no de glosses;
  `join(term: "en", translation: "de")` is non-nil and the entry's gloss/example equal the de
  term/example. Plus one test on the real bundle: `CatalogStore(source: BundleCatalogSource(bundle: Bundle(for: CatalogStore.self)))`
  (follow how CatalogLoaderTests already loads the bundle) → `hasCatalog` true for
  `LanguagePair(term: .english, translation: .german)` and `(term: .polish, translation: .german)`.
- Add to WorkspaceLabelsTests: `translation(afterStudying: .english, current: .english) == .russian`
  and `translation(afterStudying: .english, current: .german) == .german`.

E2E (RememberUITests/WorkspaceFlowTests.swift, fixture `.freshInstall`, existing):
- Update `testFreshInstallWizardCreatesWorkspace`: tap `wizardLanguage-en` instead of de; on step 2
  assert `wizardTranslation-ru` selected, `wizardTranslation-pl` exists, `wizardTranslation-en`
  does not exist; tap `wizardTranslation-de`; continue as today; nav title assertion becomes
  `"🇬🇧 Английский"`. Use `waitForHittable`/`E2ETestCase.defaultTimeout` per the skill; replace
  the numeric `waitForExistence(timeout: 10)` lines touched with the shared timeout.
- Also switch the two `waitForExistence(timeout: 10)` lines (WorkspaceFlowTests.swift:37-38) to
  `E2ETestCase.defaultTimeout`.
- No offline-pack branch: pack state is `.unsupported` under UITest, so the step never shows here.
- Catalog/topics step: not asserted in E2E. The `sample` UITest catalog covers only pl←ru and this
  test runs with `none`; D1 is covered by the unit tests above.
- Run locally only `-only-testing:RememberUITests/WorkspaceFlowTests` (scheme RememberE2E).
Build: `xcodegen` not needed (no new files); build Remember scheme zero warnings; run
`scripts/check-localization.sh`; unit tests via scheme RememberUnitTests on iOS 26 sim.
PR label: shared `Language` change → no shard label (all shards).

Manual checks: on device, create en→de, add "house" with input side English → German translation
appears (Apple Translation / MyMemory); offline pack card in Account shows en/de pack; TTS speaks
English for term, German for translation; scan an English text with OCR.

## Risks
- Same-script pairs rely on the user's input-side choice; auto-detection stays off for en/de/pl
  combos (as for pl↔en today). Accepted.
- Apple Translation may not support some pairs offline on older iOS 18 builds; the card already
  handles "unsupported".
- E2E title text "Английский" must match the ru catalog name for en.

## Open decisions
- None (D1, D2 decided).

## Plan review notes (apply during implementation)
- CatalogLoader fallback comment: "pl/de have no gloss file; their term file is the gloss" (en has glosses-en).
- Update docs/architecture.md:38: `translationOptions(for:)` (ru, uk, then other study languages) + catalog join falls back to the translation's terms file when no glosses file exists.
- WorkspaceFlowTests:27-28: drop the old "only ru, uk and en" assertion; for study en assert `wizardTranslation-en` is absent and `wizardTranslation-pl`/`-de` exist.

## Approval
2026-12-12 — approved by user.
