# UI localization: pl, uk, de, es + Spanish as a studied language

Base: `feature/study-reminders` @ d08903c. Mode: full. Branch for the work: `feature/ui-localization-languages`.

## Goal

The app UI is localized today only in `en` (source) and `ru`. Add full UI localizations for the
app's selectable languages that are not yet UI languages — Polish (`pl`), Ukrainian (`uk`),
German (`de`) — plus Spanish (`es`). iOS picks the UI language from the system preferences as it
does now; there is no in-app language switch. Spanish also becomes a selectable studied language
(wizard step 1 order pl, en, de, es) with a bundled word catalog, and therefore a translation
side for the other studied languages.

## Constraints (user instructions verbatim)

> "добавь в интерфейс все поддерживаемые языки в прилождении не толкьо ру и англ и добавь еще испанский"

Interpretation, confirmed by the user (see Decisions): new UI locales pl, uk, de, es; Spanish is
also selectable as a studied language.

Project rules that apply: AGENTS.md invariants (every user-facing string in the String Catalogs,
all plural forms; logging untouched; no SwiftData change), Verification section, Boundaries
(AGENTS.md/DESIGN.md are global; the one-line locale-list update is approved by the user).

## Acceptance criteria

- AC-1 Every key of `Remember/Localizable.xcstrings` (610 today, plus any added) has a
  `translated` value for each of `en, ru, pl, uk, de, es`; plural keys carry exactly the CLDR
  categories of their locale (en/de `one, other`; es `one, many, other`; ru/pl/uk
  `one, few, many, other`); format specifiers match the `en` source by position and type.
- AC-2 `Remember/InfoPlist.xcstrings` has the three usage descriptions in all six locales.
- AC-3 The built app bundle contains `en, ru, pl, uk, de, es` localizations
  (`Bundle.main.localizations`), and `CFBundleLocalizations` lists all six.
- AC-4 Launching with system language German shows German UI (tab "Wörterbuch", title menu
  "🇵🇱 Polnisch", "5 Wörter · 1 Ordner"); the same holds for pl/uk/es via unit lookups.
- AC-5 An unsupported system language (Japanese) still falls back to English; a preference list
  `(ja, ru)` still resolves to Russian.
- AC-6 Language-name forms read grammatically in each new UI language in every sentence that
  uses them (table below), checked by unit tests.
- AC-7 Plural output is correct: pl "1 słowo / 2 słowa / 5 słów / 22 słowa / 12 słów",
  uk "1 слово / 2 слова / 5 слів / 21 слово / 11 слів", de "1 Wort / 5 Wörter",
  es "1 palabra / 5 palabras".
- AC-8 Dates and numbers follow the resolved UI language (`AppLocale.current`, unchanged code);
  the privacy link stays the English page for every non-ru language.
- AC-9 No truncated or clipped text on the main screens in German at default and largest
  accessibility size (manual check).
- AC-10 The wizard's step 1 lists Polish, English, German, Spanish in that order; Spanish
  offers translations ru, uk, pl, en, de; Polish/English/German additionally offer es as the
  last translation option.
- AC-11 Every Spanish pair (es←ru/uk/en/pl/de) and every pair with es as translation
  (pl/de/en←es) shows the bundled catalog (≥ 350 joined entries, same order as the other
  pairs); `scripts/check-catalog.sh` passes with `catalog-terms-es.json` (772 entries).
- AC-12 A Spanish noun entered without its article ("agua") blocks the catalog entry
  "el agua" from being offered again, like German "Wasser" / "das Wasser".

## Changes by file

No model, store or view logic changes for the UI localization (Spanish-study changes are in
steps 7–9). The app already resolves the UI language
generically (`Bundle.main.preferredLocalizations` in `AppLocale`, `FeedbackContext`,
`SupportLinks`); the only `"ru"` branch in UI code is `SupportLinks.privacyPolicy` (ru page vs
English page) and it stays — there is no pl/uk/de/es privacy page.

### 0. Restore the catalog first

`git checkout -- Remember/InfoPlist.xcstrings` (local Xcode added `CFBundleDisplayName`,
`CFBundleName` and comments; HEAD has the 3 usage keys, which `LocalizationCatalogTests`
asserts). After every local build check `git status` again and restore it the same way before
committing; never `git commit -a`.

### 1. Translations into the catalogs (data only)

Produce translations with a one-off merge script kept in the session scratchpad (not committed;
the catalogs are the artifact):

1. Export `key, comment, en value(s), ru value(s)` for all keys to a JSON work file.
2. Translate per locale into `<scratchpad>/tr-<loc>.json`: `{key: "value"}` for plain keys,
   `{key: {"one": …, "few": …, "many": …, "other": …}}` for the 24 plural keys (categories per
   AC-1; es `many` = the `other` text). Translate from English, use the Russian value and the
   key comment as context (word order, which argument is which).
3. Merge: `json.load` the catalog (keeps Xcode's key order), add `localizations[loc] =
   {"stringUnit": {"state": "translated", "value": v}}` or `{"variations": {"plural": {cat:
   {"stringUnit": …}}}}`, then re-sort each `localizations` dict and each `plural` dict by key
   (Xcode writes them alphabetically: `de, en, es, pl, ru, uk`; `few, many, one, other`). Dump
   with `json.dumps(c, indent=2, separators=(',', ' : '), ensure_ascii=False)` and no trailing
   newline for Localizable (verified: this round-trips the current file byte-for-byte); for
   InfoPlist keep the file's existing trailing newline. Before merging, assert the round-trip
   of the unmodified file is identical, so the diff contains only added locales.
4. The script asserts: every key covered for every locale, no empty values, specifier multiset
   equal to `en` (same regex as `LocalizationCatalogTests.specifiers`), plural keys have exactly
   one `%lld`. Positional specifiers (`%1$@`, `%2$@`) are allowed when word order changes.

Translation rules (fixed, so the implementer does not decide):

- Address the user informally: pl "ty", uk "ти", de "du", es "tú" (consumer learning-app norm;
  ru uses impersonal/"вы" — Open decision 1 if the user wants formal).
- Keep brand "Remember", emoji, `·`, `–`, `→`, `…`, typographic quotes/apostrophes style of
  each language (de „…", pl „…", uk/es «…»), and non-breaking spaces where `en`/`ru` have them.
- Glossary (consistent everywhere): Dictionary = Słownik / Словник / Wörterbuch / Diccionario;
  Today = Dzisiaj / Сьогодні / Heute / Hoy; Practice = Ćwiczenia / Практика / Üben / Práctica;
  Account = Konto / Обліковий запис / Konto / Cuenta; Flashcards = Fiszki / Картки /
  Karteikarten / Tarjetas; word = słowo / слово / Wort / palabra; folder = folder / папка /
  Ordner / carpeta; streak = seria / серія / Serie / racha; review = powtórka / повторення /
  Wiederholung / repaso; translation = tłumaczenie / переклад / Übersetzung / traducción.
- German: prefer short forms where space is tight (tab and button labels, segment options);
  no line breaks inserted into strings.
- Sentences that embed language names must use the form from the table below as-is; rephrase
  the sentence instead of declining the name:
  - `Start: %@, translated into %@` → pl "Start: %1$@, tłumaczenie na %2$@";
    uk "Почати: %1$@, мова перекладу — %2$@"; de "Start: %1$@, Übersetzung: %2$@";
    es "Empezar: %1$@, traducido al %2$@".
  - `%@ and %@ use the same alphabet, …` (genitive form) → pl "Języki %1$@ i %2$@ mają ten sam
    alfabet, …"; uk "Мови %1$@ та %2$@ мають однаковий алфавіт, …" (uk genitive = lowercase nominative, like pl; the "Мови" prefix keeps the sentence from starting with a lowercase name or capitalizing the second name); de "%1$@ und %2$@ verwenden dasselbe
    Alphabet, …"; es "El %1$@ y el %2$@ usan el mismo alfabeto, …".
  - `I’m typing in` (label before the inputOption segment) → pl "Piszę po"; uk "Вводжу";
    de "Ich tippe auf"; es "Escribo en".
  - `Scan any text %@ …` / `Listen and write %@` use the adverb form.

Language-name forms (`language.<code>.<form>`, all 10 codes of `Language.all`, order
name | inline | inputOption | genitive | adverb | wordPlaceholder):

pl:
| code | forms |
|---|---|
| pl | Polski · polski · Polsku · polski · po polsku · Polskie słowo |
| ru | Rosyjski · rosyjski · Rosyjsku · rosyjski · po rosyjsku · Rosyjskie słowo |
| uk | Ukraiński · ukraiński · Ukraińsku · ukraiński · po ukraińsku · Ukraińskie słowo |
| en | Angielski · angielski · Angielsku · angielski · po angielsku · Angielskie słowo |
| de | Niemiecki · niemiecki · Niemiecku · niemiecki · po niemiecku · Niemieckie słowo |
| fr | Francuski · francuski · Francusku · francuski · po francusku · Francuskie słowo |
| es | Hiszpański · hiszpański · Hiszpańsku · hiszpański · po hiszpańsku · Hiszpańskie słowo |
| it | Włoski · włoski · Włosku · włoski · po włosku · Włoskie słowo |
| cs | Czeski · czeski · Czesku · czeski · po czesku · Czeskie słowo |
| pt | Portugalski · portugalski · Portugalsku · portugalski · po portugalsku · Portugalskie słowo |

uk (genitive = lowercase nominative = inline):
| code | forms |
|---|---|
| pl | Польська · польська · Польською · польська · польською · Польське слово |
| ru | Російська · російська · Російською · російська · російською · Російське слово |
| uk | Українська · українська · Українською · українська · українською · Українське слово |
| en | Англійська · англійська · Англійською · англійська · англійською · Англійське слово |
| de | Німецька · німецька · Німецькою · німецька · німецькою · Німецьке слово |
| fr | Французька · французька · Французькою · французька · французькою · Французьке слово |
| es | Іспанська · іспанська · Іспанською · іспанська · іспанською · Іспанське слово |
| it | Італійська · італійська · Італійською · італійська · італійською · Італійське слово |
| cs | Чеська · чеська · Чеською · чеська · чеською · Чеське слово |
| pt | Португальська · португальська · Португальською · португальська · португальською · Португальське слово |

de (nouns stay capitalized; inline = inputOption = genitive = name):
| code | name | adverb | wordPlaceholder |
|---|---|---|---|
| pl | Polnisch | auf Polnisch | Polnisches Wort |
| ru | Russisch | auf Russisch | Russisches Wort |
| uk | Ukrainisch | auf Ukrainisch | Ukrainisches Wort |
| en | Englisch | auf Englisch | Englisches Wort |
| de | Deutsch | auf Deutsch | Deutsches Wort |
| fr | Französisch | auf Französisch | Französisches Wort |
| es | Spanisch | auf Spanisch | Spanisches Wort |
| it | Italienisch | auf Italienisch | Italienisches Wort |
| cs | Tschechisch | auf Tschechisch | Tschechisches Wort |
| pt | Portugiesisch | auf Portugiesisch | Portugiesisches Wort |

es (inline = genitive = lowercase name; inputOption = name):
| code | name | adverb | wordPlaceholder |
|---|---|---|---|
| pl | Polaco | en polaco | Palabra en polaco |
| ru | Ruso | en ruso | Palabra en ruso |
| uk | Ucraniano | en ucraniano | Palabra en ucraniano |
| en | Inglés | en inglés | Palabra en inglés |
| de | Alemán | en alemán | Palabra en alemán |
| fr | Francés | en francés | Palabra en francés |
| es | Español | en español | Palabra en español |
| it | Italiano | en italiano | Palabra en italiano |
| cs | Checo | en checo | Palabra en checo |
| pt | Portugués | en portugués | Palabra en portugués |

Fixed strings used by the E2E (AC-4): de "Dictionary" = "Wörterbuch", "Today" = "Heute",
`%lld words` one "%lld Wort" / other "%lld Wörter", `%lld folders` one/other "%lld Ordner", "Manage languages" = "Sprachen verwalten",
"Languages" = "Sprachen".

### 2. `Remember/InfoPlist.xcstrings`

Add pl/uk/de/es for `NSCameraUsageDescription`, `NSMicrophoneUsageDescription`,
`NSSpeechRecognitionUsageDescription` via the same merge script (speech text keeps the
"may be processed on Apple servers" disclosure in every language).

### 3. `project.yml`

- `CFBundleLocalizations`: `en, ru, pl, uk, de, es`.
- Comment on line 56: "InfoPlist.xcstrings localizes them (en, ru, pl, uk, de, es)."
- Comment on line 112: "Unit tests run in English; other UI languages are checked through
  explicit `<code>.lproj` bundle lookups."
- Run `xcodegen generate` (`Remember.xcodeproj` is gitignored; XcodeGen derives
  `knownRegions` from the catalogs, so there is nothing to commit or check there).

### 4. `Remember/Services/Language/AppLocale.swift`

Comment only: "The UI language iOS resolved for this app (one of CFBundleLocalizations)
combined with the system region." No code change.

### 5. `docs/architecture.md` › Localization

- "source `en`, translations `ru, pl, uk, de, es`" (replace "translation `ru`").
- Add: "New keys need all five translations in the same change; plural categories per CLDR
  (ru/pl/uk one/few/many/other, de one/other, es one/many/other)."
- "Unit tests run in en/US; E2E in Russian by default".

### 6. Agent docs and global rules that name the UI languages

- `AGENTS.md` line 22 (approved): "…through the String Catalogs with `en`, `ru`, `pl`, `uk`,
  `de` and `es` (all plural forms) in the same change; …" — only the locale list changes.
- `DESIGN.md` line 170 (approved): "VoiceOver: localized labels (en, ru, pl, uk, de, es), …".

- `.claude/skills/mobile-ios-design/SKILL.md` line 10: "English + Russian UI copy" →
  "UI copy in en, ru, pl, uk, de, es (String Catalogs)" (the file has no line ~132; line 10 is
  the only mention).
- `.claude/agents/feature-ui-reviewer.md` line 8: "Russian UI copy" → "UI copy in every
  localization (en, ru, pl, uk, de, es)".

### 7. Spanish as a studied language — services

- `Remember/Services/Language/Language.swift`: `studyOrder = [.polish, .english, .german,
  .spanish]`; update the doc comment ("wizard step 1 order"). `translationOptions` code stays;
  its result now includes es for pl/en/de (`[ru, uk] + studyOrder − study`) and is
  `[ru, uk, pl, en, de]` for es. `Language.spanish` (speech es-ES, OCR es-ES, Apple `es`) and
  `LanguageCodes.supported` (already contains "es", sync validation in
  `Backend/RemoteRecords.swift` passes) need no change. `preservesCase` stays German-only.
- `Remember/Services/Catalog/CatalogLoader.swift`: `termLanguages = ["pl", "de", "en", "es"]`.
  `glossLanguages` unchanged: es as a translation side joins through the es term file
  (`join` uses "the gloss file of `translation` (else its term file)"), exactly like pl/de
  today; es studied with ru/uk/en uses the existing gloss files. No new gloss file.
- `Remember/Services/Catalog/CatalogPlanner.swift` `termKeys`: also strip the Spanish definite
  article for `termCode == "es"`: `["el ", "la ", "los ", "las "]` (same loop as German; one
  `switch termCode` returning the article list, `[]` otherwise).
- `scripts/check-catalog.sh`: `TERM_LANGUAGES="pl de en es"`.

### 8. Spanish catalog data — `Remember/Resources/Catalog/catalog-terms-es.json`

New file, same shape as `catalog-terms-de.json`: `{"version": 1, "language": "es",
"entries": [{"id", "term", "example"}]}`, all 772 concept ids of `catalog-concepts.json`
in the same order as the de file, every entry with an example (as in de/pl/en). Rules:

- Nouns (448): lowercase term with the definite singular article, consistent with German
  `das Wasser`: "el agua", "la casa", "el día"; plural-only concepts take "los/las". Feminine
  nouns with stressed a- keep "el" (el agua, el hambre).
- Verbs: infinitive ("hablar"); reflexive verbs with -se when that is the dictionary form for
  the concept ("llamarse"). Adjectives: masculine singular. Phrases/numerals/pronouns etc.:
  plain lowercase like the en/pl files.
- Neutral Castilian (es-ES, matching `speech: es-ES`); avoid region-only words when a general
  one exists. Proper accents and ñ; no leading/trailing spaces; ≤ 500 chars.
- Example: one short A1–B1 sentence, natural Spanish, capitalized, final punctuation, the same
  situation as the en example of that id (the joined pair shows the translation side's
  example next to it, so meaning must match), using the term (inflected form allowed).
- Produce with a one-off scratchpad script: dump `id, pos, en term, en example, de term` to a
  work file, translate, write the file with `json.dumps(indent=2, ensure_ascii=False)` matching
  the de file's formatting (check with `head` of the de file; keep its key order
  id/term/example and trailing newline). Validate with `scripts/check-catalog.sh` and
  `CatalogLoaderTests`.
- Bundling: project.yml takes all of `Remember/` as sources, so the new JSON is a resource after
  `xcodegen generate`; the bundled-catalog unit test fails if it is missing.

### 9. `docs/architecture.md`

- Line ~43: "the wizard offers study pl/en/de/es and `translationOptions(for:)`".
- Line ~141: "pl/de/es translations use the term file as the gloss".
- Line ~143: "(German and Spanish: article-insensitive)".

## Reuse

- `LocalizationCatalogTests` (structure/specifier checks) — generalize, do not duplicate.
- `LocalizationTestSupport` lproj-bundle lookups — generalize from `ru` to any code.
- `E2ETestCase.UILanguage` / `launch(language:)`; fixtures `.basicVocabulary`,
  `.multiWorkspace` (existing, no new fixture).
- `AppLocale.current`, `LanguageNames` (unchanged; only catalog data).
- No Theme/Components changes.
- Catalog join/fallback (`CatalogLoader.join`), `termKeys` loop, `check-catalog.sh`,
  `WorkspaceWizardChoices` — reused; only lists change.

## Data compatibility

No SwiftData, sync, Supabase or stored-data change. Stored words and language codes are
untouched. The server already accepts any language code by regex
(`term_language ~ '^[a-z]{2,3}…'` in `20261117230400_words_language_neutral.sql` and
`20261121090000_language_workspaces.sql`); the only `in ('ru', 'pl')` check belongs to the
dropped legacy `words` table. The client validates synced rows with `LanguageCodes.supported`,
which already contains "es". No migration. Existing es workspaces (legacy, if any) keep working
and now get the catalog.

## Verification

### Unit tests (RememberTests)

- `LocalizationTestSupport.swift`: replace the ru-only helpers with
  `static let uiLocales = ["en", "ru", "pl", "uk", "de", "es"]`,
  `static func bundle(_ code: String) -> Bundle` (fatalError if the lproj is missing),
  `static func lookup(_ key: String, _ code: String) -> String`,
  `static func words(_ n: Int, _ code: String) -> String` and `folders(_:_:)` (bundle + `Locale(identifier: code)`),
  and `languageNames: [String: [(code: String, forms: [String])]]` keyed by UI locale with the
  existing ru table plus the pl/uk/de/es tables above (de/es rows expanded to 6 forms). Keep
  `ru(_:)`, `ruWords`, `ruFolders`, `ruLocale`, `ruBundle` as one-line wrappers over the new
  helpers: `CatalogSyncAndWorkspaceTests` and `WordCategoryTests` call them too.
- `LocalizationCatalogTests`:
  - `testLocalizableCatalogIsCompleteAndConsistent`: loop over
    `["en": ["one","other"], "ru": 4 cats, "pl": 4, "uk": 4, "de": ["one","other"], "es": ["one","many","other"]]`;
    require every locale, same `isPlural` as en, same specifiers as en.
  - `testInfoPlistCatalogHasTheThreeUsageDescriptions`: loop over all six locales.
- `LocalizationRuntimeTests`:
  - bundle localizations superset of all six.
  - `testPreferredLocalizationRule`: available = all six; `["ru-RU"]` → ru, `["de-AT"]` → de,
    `["es-MX"]` → es, `["uk-UA"]` → uk, `["pl"]` → pl, `["ja", "ru"]` → ru; update the comment
    (fallback is covered by the E2E Japanese launch).
  - plural tests per AC-7 for pl, uk, de, es (keep existing ru/en tests).
  - `testLanguageNameForms`: for every UI locale except en, every code of `Language.all` and
    every form, lookup equals the table; assert each table's codes equal `Language.all` codes.
- `SupportLinksTests`: add "pl", "uk", "es" to the English-page loop (documents AC-8).
- `LanguageTests`: `studyOrder` codes `["pl", "en", "de", "es"]`; translationOptions pl
  `["ru","uk","en","de","es"]`, en `["ru","uk","pl","de","es"]`, de `["ru","uk","pl","en","es"]`,
  new es `["ru","uk","pl","en","de"]`.
- `WorkspaceLabelsTests`: loops over `studyOrder` adapt by themselves; check line ~107
  (`studyOrder + [.french, .russian]`) still holds, adjust only if it fails.
- `CatalogLoaderTests.testBundledCatalogJoinsEverySelectablePairWithTheSameOrder`: term list
  `["pl", "de", "en", "es"]`, translation list `["ru", "uk", "en", "pl", "de", "es"]` where
  term ≠ translation (adds es as a translation side and pl/de as sides for es); order check
  loops over the same lists.
- `CatalogPlannerTests`: `termKeys("el agua", termCode: "es") == ["el agua", "agua"]`,
  `termKeys("las gafas", termCode: "es")` contains "gafas", and `termKeys("el agua",
  termCode: "pl") == ["el agua"]`.
- `CatalogSyncAndWorkspaceTests` (TERM_LANGUAGES ↔ `termLanguages`) passes after step 7.

### E2E (RememberUITests, classes `LocalizationFlowTests` and `WorkspaceFlowTests`)

- `WorkspaceFlowTests` line ~20: keep the fr/ru absence asserts, add
  `XCTAssertTrue(element("wizardLanguage-es").exists)` and update the message to "only pl, en,
  de and es are offered". No new wizard test: the es pair and catalog are covered by unit
  tests; the existing wizard flow proves the list renders.

- `E2ETestCase.UILanguage`: replace `germanThenRussian` with `japaneseThenRussian`
  (`"(ja, ru)"`, locale `ja_JP`), add `japanese` (`"(ja)"`, `ja_JP`); keep `german` (`"(de)"`,
  `de_DE`). Grep `RememberUITests` for `.germanThenRussian` — only LocalizationFlowTests uses it.
- `testUnsupportedSystemLanguageFallsBackToEnglish`: launch `.japanese` (German is now supported).
- `testFirstSupportedPreferredLanguageWins`: launch `.japaneseThenRussian`; assertions unchanged.
- New `testGermanLaunchShowsGermanCopy`: `launch(.multiWorkspace, language: .german)`,
  `waitForDictionary()`, tabs "Wörterbuch" and "Heute" exist, nav button "🇵🇱 Polnisch" exists,
  open the languages sheet with `openLanguagesSheet(menuTitle: "🇵🇱 Polnisch",
  manage: "Sprachen verwalten", sheetTitle: "Sprachen")`, assert "5 Wörter · 1 Ordner" and "2 Wörter · 1 Ordner". (`waitForDictionary` uses the tab index and
  `addWordButton`, so it is language-independent.)
- pl/uk/es get no E2E: the bundle/lookup unit tests prove they ship; one German launch proves
  runtime resolution of a new locale end to end.
- Locally: `-only-testing:RememberUITests/LocalizationFlowTests` and
  `-only-testing:RememberUITests/WorkspaceFlowTests` on one iOS 26 simulator; also any class
  that opens the wizard (grep `wizardLanguage-` / `wizardContinueWithoutAccount` in
  RememberUITests before running). PR: `skip-e2e` label (see Decisions).

### Build and checks

```sh
git checkout -- Remember/InfoPlist.xcstrings
xcodegen generate
xcodebuild -project Remember.xcodeproj -scheme Remember -destination 'platform=iOS Simulator,id=<iOS 26 id>' build
scripts/check-localization.sh <DerivedData>       # unchanged script: keys, not locales
xcodebuild -project Remember.xcodeproj -scheme RememberUnitTests -parallel-testing-enabled NO \
  -destination 'platform=iOS Simulator,id=<iOS 26 id>' test
xcodebuild -project Remember.xcodeproj -scheme RememberE2E \
  -destination 'platform=iOS Simulator,id=<iOS 26 id>' -only-testing:RememberUITests/LocalizationFlowTests \
  -only-testing:RememberUITests/WorkspaceFlowTests test
scripts/check-catalog.sh
git status   # restore InfoPlist.xcstrings / Localizable.xcstrings if Xcode rewrote them
```

Zero warnings. Read unit totals from the xcresult summary. `scripts/check-localization.sh`
needs no change (it compares keys, locale completeness is the unit test's job).

### Manual checks (simulator, then device)

- Switch the simulator language to each of pl, uk, de, es: Today, Dictionary, Add word (input
  picker segments), Flashcards, Practice/games results, Account (incl. reminder settings and
  the `AccountView` line with `.lineLimit(1)`/`minimumScaleFactor`), workspace wizard, offline
  pack labels, achievements dates; German at default and AX5 text size — no clipping, buttons
  wrap rather than truncate (DESIGN.md: long words wrap).
- System permission prompts (camera, microphone, speech) show the localized texts.
- Reminders: switch the system language, open the app once, the next reminder shows in that
  language (ReminderService localizes at schedule time, so already-scheduled ones keep the old
  language until the app reschedules).
- Native-speaker spot read of each locale (Open decision 2).
- Wizard: create es←ru and pl←es workspaces; catalog sets appear, Spanish TTS speaks es-ES,
  dictation in es; OCR scan of Spanish text (device).

## Risks

- Translation quality: 610 × 4 machine/LLM translations without native review may read
  unnaturally; grammar of embedded names is pinned by the tables and tests, the rest is not.
- Maintenance: every future string needs five translations; the catalog test fails a PR that
  adds only en/ru — intended, but slows feature work.
- German length: segmented `inputSidePicker` and tab labels may truncate; mitigated by short
  glossary forms and the manual AX check.
- Spanish `many` category: if the toolchain's CLDR has no `many` for es the extra entry is
  ignored at runtime (harmless); the test pins what we write.
- Local Xcode rewrites the catalogs on build — restore before committing.
- Spanish catalog quality: 772 LLM-written terms/examples without native review; the
  `/catalog-translation-review` skill (manual-only) can audit them later.
- Article stripping is prefix-based: es terms starting with "la"/"el" as part of the word are
  unaffected because the article must be followed by a space.
- `skip-e2e` with a changed wizard flow: CI runs no E2E; the local run of the affected classes
  is the only E2E evidence.
- Existing E2E assumed German is unsupported; missed callers would fail CI (only
  LocalizationFlowTests uses `.german`/`.germanThenRussian`).

## Decisions (user instruction)

- UI locales: pl, uk, de + es (confirmed).
- Spanish is also a selectable studied language (wizard order pl, en, de, es), with a bundled
  catalog term file; nouns carry the definite article like German.
- AGENTS.md and DESIGN.md:170 get the full UI locale list (approved).
- `skip-e2e` stays the user's instruction even though the wizard flow changes; the local run
  therefore includes the affected wizard E2E classes.

- After implementation: validate every translation (merge-script asserts plus
  `LocalizationCatalogTests`: completeness, specifiers, plural categories), then run locally
  the build, `scripts/check-localization.sh`, the unit tests and
  `-only-testing:RememberUITests/LocalizationFlowTests`.
- Then open a PR from the new branch `feature/ui-localization-languages` with the `skip-e2e`
  label (overrides the no-`e2e:`-label note in Verification).

## Open decisions

1. Formality: default informal (ty/ти/du/tú). Alternative: formal (Pan/Pani is awkward in
   Polish UI; Sie/usted).
2. Native-speaker review before release (recommended for pl/uk/de/es UI copy and the es
   catalog), or ship LLM translations and fix from feedback.
3. Privacy page: default keep English for non-ru languages; translating docs/privacy.html into
   pl/uk/de/es is out of scope.

## Review notes (final pass)

- `RememberTests/LanguageTests.swift:21`: `options.count == 4` becomes 5 (es in `studyOrder`).
- Specifier check compares by position and type (`%n$` needed only when order changes).
- Manual: wizard step 1/2 `LanguageChoiceCard` with 4 study / 5 translation options, German, largest text size.
- Follow-up (out of scope): `.claude/skills/catalog-translation-review` is hardcoded to pl/de/en terms.

## Approval

2026-12-18 — approved by user (with decisions: UI pl/uk/de/es, Spanish also studied, AGENTS.md/DESIGN.md locale line updated, PR with `skip-e2e` after local validation).

- 2026-12-19, user: defaults accepted — informal address (ty/ти/du/tú), no native review before release, privacy page stays English for new locales.
