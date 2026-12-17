# Build the word (letter tiles) practice

Base: `main` = 5be15f2 (PR1 knowledge scoring is merged). Mode: full. Branch: `feature/letter-tiles-practice`
from `main`. Mockups: `.codex/plans/letter-tiles-practice/mockups.html` — **direction A «Собери слово»**
(user decision 2026-12-15, see D1). Where the mockup and this plan differ, this plan wins (header text,
tile order, no speaker button).

## Goal

1. A new practice, «Собери слово» / "Build the word". The translation is shown; below it is one empty
   cell per letter of the Polish word (spaces, hyphens, apostrophes and other non-letters are shown in
   place, not filled). The tiles are all letters of the word plus 2–3 look-alike decoys. The user taps
   tiles into the cells, then Check. Right = the built word equals the term (case-insensitive).
2. It is step 3 of the guided Today session: cards → quiz? → **build the word** → listening → spelling →
   done (step 2 of 4 without the quiz).
3. Listening's knowledge gain drops to +0.5 (dictation was +1); build the word is ±0.5.
4. "Other practice" gets two rows: «Собери слово» and «Написание» (keyboard input of the word from the
   translation, until now only inside the guided session). Row order follows the session.

## Constraints (user instructions, verbatim)

2026-12-10 (order superseded on 2026-12-15):
> "я хочу сделать доп тренировку - где бы человек выбирал часть букв из предоложенных чтоб ввести слово- нужен макет и план тестов и тд - также я хочу чтобы этот шаг был после аудио шага и до ввода полностью с клавиатуры и также был в Other Practice"

2026-12-15:
> "делай план(перепроверь его) с фичей про заполнить слова вставм нужные буквы - вставь этот шаг перед аудированием, занись коэфф знание слова на аудированиее до 0.5 и этоот новый этап тоже будет 0.5 - нарисуй мокапы дизайна с вариантами имлементации. и добавь этот этап в other practise как и ввод с клавы(ее нет)"

> "вроде был дизайн - возьму его за основу"

2026-12-15, via the coordinator (user decision): use direction A «Собери слово»; no pronunciation in this
step at all — "не делай функционал прослушивания слова".

From the coordinator (binding): smallest solution; reuse `ListeningPracticeView`; the only new view is
`LetterTilesAnswer`; no new `PracticeMode`; no DB change; record through
`dailyStudy.recordPracticeAnswer(word:answer:exercise:context:affectsPlan:)`; all strings en + ru;
tiles ≥ 44 pt, VoiceOver labels, Reduce Motion, AX sizes wrap.

## Decisions

- **D1 (user, 2026-12-15): direction A «Собери слово», replaces direction B «Заполни пропуски».**
  - Prompt card: tier badge, prompt title "Build the word in Polish" (pair-aware: `names.adverb`), the
    translation. **No Replay button, no auto-speak, no speech after the answer.**
  - One slot per letter of the term; non-letters are fixed cells. Tiles = every letter (lowercased,
    duplicates kept) + 2–3 decoys, sorted by the term language's alphabet (deterministic, unit-testable,
    reveals no positions). Tap a tile → it fills the lowest empty slot and dims. Tap a filled slot → the letter
    returns. «Стереть» (Clear) empties all slots. Check is enabled when every slot is filled.
  - After Check: per-slot ✓/✕ (A2), then the shared listening feedback, auto-advance after 4 s on a
    correct answer (A3) and Next.
  - Graded as `.choice(isCorrect: ListeningQuestion.matches(assembled, correctAnswer: term))`, i.e. the
    built word equals the term after trim, canonical composition and lowercasing. No `.typed` /
    similarity, so no near miss.
- **D2 (user): guided order** cards → quiz? → letters → listening → typing → done. Header
  «Шаг 3 из 5 · Собери слово» («Шаг 2 из 4 …» without the quiz). Done capsules in stage order: quiz,
  build the word, listening, spelling.
- **D3 (user): coefficients** (quarters, 4 = one tier) in `PracticeExercise.steps`:
  - new `.letters` = `KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2)` (+0.5 / −0.5 / −0.5; nearMiss
    is never reached for `.choice`);
  - `.dictation` → `KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2)` (+0.5 / −0.5 / −0.5; user
    answer to Q1 on 2026-12-15, option a).
  - `.listeningChoice` is already +0.5 / −0.5. `.quiz` and `.typing` unchanged.
- **D4 (user): Other practice** rows: Flashcards, Quiz, **Build the word**, Listening, **Spelling**.
  Build the word and Spelling are disabled when the scope has no words. Both reuse the listening result
  screen ("N of M", "Try again").
- **D4a (user answer to Q2, 2026-12-15, option b): standalone Listening stays as is.** The row keeps
  `ListeningFormat.adaptive` (tier 0–1 choices, 2 typed translation, 3 dictation), `mode(for:)`, its
  subtitle "Listen and write %@" and its tests. Spelling (`.typing`) is a separate row anyway, so the
  overlap at tier 2 is accepted.
- **D5: no new `PracticeMode`.** `PracticeExercise.mode` is `self == .quiz ? .quiz : .listening`
  (verified in `KnowledgeProgressService.swift`), so `.letters` logs `listening`. `PracticeMode` is
  persisted in `ReviewLogEntry.mode`, validated in `Backend/RemoteRecords.swift` and limited by the
  server constraint `review_logs_mode_known`; a new case would need a migration.
- **D7 (critic, 2026-12-15): "Sharp ear" counts audio answers only.** `ListeningPracticeView` today
  records `achievements.record(.answer(mode: .listening, …))` for every answer, so typed answers count
  toward "Sharp ear" (50 correct listening answers). New `ListeningAnswerMode.achievementMode`:
  `.choices`/`.dictation` → `.listening`, `.letters`/`.translation` → `.quiz`. The event is still
  recorded for every answer: the achievement event is not stored; the ledger keeps counters only
  (`totalAnswers`, `correctAnswers`, the streak day, `listeningCorrect`), and only `listeningCorrect`
  reads the mode, so `.quiz` here changes nothing else. (Skipping the event would drop the other
  counters and the streak day.) `AchievementEvent.answer` takes `PracticeMode`, which is persisted in
  review logs (D5), so no new case. This also applies to the adaptive Listening row's tier-2 typed
  questions. No existing test or doc asserts that spelling counts as listening; the
  achievement text "50 correct answers in “Listening”" stays correct.
- **D6: host view.** `ListeningAnswerMode.letters` inside `ListeningPracticeView` (progress, prompt card,
  tier badge, feedback, Next, auto-advance, result screen, recording, achievements are reused). New
  subview `LetterTilesAnswer` only. `PracticeRun.Format` is deleted; `PracticeRun.format` becomes
  `ListeningFormat` (`QuizView` keeps passing `.audio` and ignores it).

### Tile rule (`LetterTilesPuzzle`, pure, unit-tested)

Input `word.term`, trimmed and `precomposedStringWithCanonicalMapping`, plus the term `Language`
(`workspaces.pair.term`; the app studies pl, en, de). Cells are the term's `Character`s.

1. **Slot** = `c.isLetter` (any case). Every other character is a fixed cell.
2. **Alphabets** (one string per language, same `// l10n:data` region), keyed by `language.code`:
   - pl `aąbcćdeęfghijklłmnńoópqrsśtuvwxyzźż`
   - de `aäbcdefghijklmnoöpqrsßtuüvwxyz`
   - en (and any other code, e.g. a soft-deleted pair's language) `abcdefghijklmnopqrstuvwxyz`
3. `init?` returns nil when the term has no letters ("", "123", "?!") or more than
   `maxLetters = 16` letters (long phrases would give 20+ tiles). The question then falls back to
   `.translation` (typed spelling), like choices fall back today.
4. **Decoys** (2…3): walk the distinct lowercased letters of the term in term order; for each, take its
   twins in table order; skip a twin that is not in the language's alphabet, is a letter of the term
   or is already taken; stop at 3. If fewer than 2, pad from `"aeiouy"` with the same skips until there
   are exactly 2.
   Twins (`// l10n:data` region): a→ą ä, ą→a, ä→a, c→ć, ć→c, e→ę, ę→e, l→ł, ł→l, n→ń, ń→n,
   o→ó ö, ó→o u, ö→o, u→ó ü, ü→u, s→ś ß, ś→s, ß→s, z→ż ź, ż→z ź, ź→z ż, i→y, y→i, b→p, p→b, d→t,
   t→d, g→k, k→g, w→f, f→w.
5. **Tiles** = the term's letters lowercased (duplicates kept) + decoys, sorted by their index in the
   language's alphabet; a letter outside it (e.g. "é" in an English loan word) sorts after, by its
   string (generic fallback, no per-letter rule).
6. Worked examples (these are the unit-test expectations):
   - "kot" → decoys g, ó, d → tiles `d g k o ó t`.
   - "jabłko" → decoys ą, p, l → tiles `a ą b j k l ł o p`.
   - "mama" → decoys ą, e → tiles `a a ą e m m`. "w" → f, a → `a f w`.
   - "dzień dobry" → space fixed, 10 slots, decoys t, ż, ź → `b d d e i ń o r t y z ź ż`.
   - "Łódź" → decoys l, o, u → `d l ł o ó u ź`; `assembled` keeps the cell's case → "Łódź".
   - de "Haus" → decoys ä, ü, ß (ą, ó, ś skipped: not German) → `a ä h s ß u ü`.
   - en "cat" → decoys d, e (ć, ą not English; padded to exactly 2) → `a c d e t`.
7. **Placements** `[Int: Int]`: key = **cell index** (into `cells`), value = tile index. `slotCells:
   [Int]` lists the slot cell indices in order; a slot's **letter ordinal** n (1-based) is its position
   in `slotCells` + 1, used for "Letter n of m" and the `letterSlot-<n>` id (m = `slotCount`).
   `placing(tile:in:)` puts an unused tile into the lowest empty slot cell; no-op if the tile is used or
   all slots are full. Removing one = `placements[cell] = nil`; Clear = `placements = [:]` — plain
   assignments in the view, covered by the E2E wrong path and manual checks. `isComplete` =
   `placements.count == slotCount`.
8. `assembled(_:)` = cells with each slot replaced by its tile in the cell's case (empty slots dropped;
   used for "Your answer" and grading). `isSlotCorrect(_:_:)` = lowercased tile == lowercased cell
   (display only: per-slot ✓/✕; either duplicate tile is accepted).

## Acceptance criteria

- **AC-1** Today → Other practice lists, in order: Карточки, Викторина, **Собери слово** («Собери слово
  по-польски», glyph `textformat`), На слух (unchanged: «Слушать и писать по-польски»), **Написание** («Напиши
  слово по-польски», glyph `keyboard`). Собери слово and Написание are disabled when the scope has no words.
- **AC-2** «Собери слово» opens up to 10 questions titled «Собери слово». Each shows the tier badge,
  «Собери слово по-польски», the translation, one cell per letter (non-letters fixed), and the tiles per
  the Tile rule. No pronunciation plays at any time and there is no Replay button.
- **AC-3** Tapping a tile fills the lowest empty cell and dims/disables the tile; tapping a filled cell
  empties it and re-enables its tile; «Стереть» empties all cells (disabled when none is filled). Check
  is enabled only when every cell is filled.
- **AC-4** After Check each cell shows ✓/✕ (surface colour + strikethrough on wrong letters + VoiceOver
  value); tiles, Clear and Check disappear. Wrong: «Правильный ответ: term — translation» and «Ваш
  ответ: built word», Next. Right: «Верно!» + "term — translation", auto-advance after 4 s or Next.
- **AC-5** After the last question the standalone mode shows the result screen ("N of M", badges,
  «Попробовать снова»).
- **AC-6** A term with no letters or with more than 16 letters is asked as the typed translation task
  in the same session.
- **AC-7** Guided session: cards → quiz (pool ≥ 4) → build the word → listening → spelling → done.
  Header «Шаг 3 из 5 · Собери слово» (or «Шаг 2 из 4 · Собери слово»). The done screen shows capsules
  quiz, «Собери слово: X из Y», listening, spelling.
- **AC-8** Each build-the-word answer (Today and Other practice) moves the ring +0.5 tier when right and
  −0.5 when wrong; each dictation answer +0.5 right, −0.5 wrong.
- **AC-9** «Написание» row opens the typed task («Напиши слово по-польски» + the translation, keyboard focused) for up
  to 10 words, titled «Написание», graded as `.typing`. Standalone «На слух» is unchanged (adaptive).
- **AC-10** Cells, tiles and Clear are ≥ 44×44 pt; both rows wrap at every Dynamic Type size up to AX5
  without clipping; VoiceOver reads cells as "Letter n of m, empty" / "Letter n of m: x" (n = letter
  ordinal, non-letters not counted), tiles by their letter, and announces "Letter n of m: x" after each
  placement; Reduce Motion removes the placement animation.
- **AC-12** Practice prompts name the workspace's language (choices, typed task, build the word), e.g.
  «Собери слово по-немецки» in a German workspace; decoys only use letters of that language.
- **AC-13** "Sharp ear" progress grows only from correct choice/dictation answers; build-the-word and
  spelling answers still count toward total/correct answers and the streak.
- **AC-11** Every new string has en and ru; removed keys ("Listen and choose the Polish word", "Enter the translation into Polish", the old hero hint) are deleted from the catalog.

## Changes by file

### Services

**`Remember/Services/Practice/LetterTilesPuzzle.swift` (new, ~90 lines)**

```swift
/// The "Build the word" task for one term. Pure and deterministic; rules in the plan's Tile rule.
struct LetterTilesPuzzle: Equatable {
    struct Cell: Equatable { let character: Character; let isSlot: Bool }
    static let maxLetters = 16
    let cells: [Cell]
    let tiles: [Character]
    init?(term: String, language: Language)
    var slotCells: [Int]                                   // cell indices of the slots, in order
    var slotCount: Int
    func placing(tile: Int, in placements: [Int: Int]) -> [Int: Int]
    func isComplete(_ placements: [Int: Int]) -> Bool
    func assembled(_ placements: [Int: Int]) -> String
    func isSlotCorrect(_ cell: Int, _ placements: [Int: Int]) -> Bool
}
```
Twins table, filler and the three alphabets in one `// l10n:data` region. `xcodegen generate` (new file).

**`Remember/Services/Practice/KnowledgeProgressService.swift`**
- `PracticeExercise`: add `case letters`; row `.letters: KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2) // +0.5 / -0.5 / -0.5`.
- `.dictation` row → `KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2) // +0.5 / -0.5 / -0.5` (D3).
- `mode` unchanged (letters → `.listening`, D5).

**`Remember/Services/Practice/ListeningQuestion.swift`**
- `ListeningAnswerMode`: add `case letters`; `exercise`: `.letters: .letters`. New
  `var achievementMode: PracticeMode { self == .choices || self == .dictation ? .listening : .quiz }`
  with the comment `// Only .listening feeds "Sharp ear"; other answers still count as answers (D7).`
- `ListeningFormat`: `case adaptive, typing, audio, letters`. Doc: `.adaptive` follows the tier (the
  Listening row); Other practice rows and the guided session force `.typing`, `.audio` or `.letters`.
- `ListeningQuestion`: add `var letters: LetterTilesPuzzle? = nil` (memberwise init stays compatible).
- New `func knowledgeAnswer(_ submitted: String) -> KnowledgeAnswer`: `.choices` →
  `.choice(isCorrect: submitted == correctAnswer)`; `.letters` →
  `.choice(isCorrect: Self.matches(submitted, correctAnswer: correctAnswer))`; `.translation`,
  `.dictation` → `.typed(expected: correctAnswer, submitted: submitted)`. (Moves the existing ternary out
  of the view so it is unit-testable.)
- `termLanguage: Language = .polish` is threaded only to build the puzzle: added to
  `generate(from:count:)` (plus `format: ListeningFormat = .adaptive`), `generate(questions:pool:count:format:)`
  and `question(for:among:format:)`. The default keeps every existing test call unchanged; the view
  always passes `workspaces.pair.term`. Choices fallback unchanged
  (`format == .audio ? .dictation : .translation`). For `.letters`:
  `let letters = LetterTilesPuzzle(term: word.term, language: termLanguage)`; nil → `mode = .translation`. Prompt =
  `word.translation` for `.translation` and `.letters`, else `word.term`. Pass `letters`.
- `mode(for:format:)`: add `.letters` → `.letters`; `.adaptive`, `.typing`, `.audio` and `mode(for:)`
  unchanged.

**`Remember/Services/Practice/GuidedSession.swift`**
- `Stage`: add `letters`.
- `stagesAfterCards` → `(quizAvailable ? [.quiz] : []) + [.letters, .listening, .typing, .done]`.
- `steps` → `[.cards] + (quizAvailable ? [.quiz] : []) + [.letters, .listening, .typing]`.
- Doc comments: "flashcards, then a quiz, word building, listening and spelling".
- `PracticeRun`: delete `enum Format`; `let format: ListeningFormat`.

**`Remember/Services/UITestSupport/UITestFixtures.swift`**
- New case `buildWord`, appended after `streakHistory`. Doc: "pl ← ru with one not-due word at derived
  tier 2 (kot): a one-question Build the word session (tiles d g k o ó t)."
- Seed: `case .buildWord: words = [word("кот", "kot", .translation)] // l10n:data`.

### Views

**`Remember/Views/Practice/LetterTilesAnswer.swift` (new, ~120 lines incl. layout)**
- `struct LetterTilesAnswer: View { let puzzle: LetterTilesPuzzle; @Binding var placements: [Int: Int]; let isChecked: Bool; let onCheck: () -> Void }`.
- Renders the cell row; while not checked: the tile row, «Стереть», Check. Spec in Design spec.
- On a tile tap: `placements = puzzle.placing(tile:in:)`, then post
  `AccessibilityNotification.Announcement(<filled cell's label, "Letter n of m: x">).post()` so VoiceOver
  users hear where the letter went.
- Private `WrapLayout: Layout` (~35 lines, centered rows). Comment:
  `// shortcut: wraps between any cells, not only at spaces; upgrade if long phrases read badly.`
- One screen uses it → stays in `Views/Practice`.

**`Remember/Views/Practice/ListeningPracticeView.swift`**
- `var format: ListeningFormat = .adaptive` (standalone; the Listening row passes nothing); `private var listeningFormat: ListeningFormat { run?.format ?? format }`.
- `startRun`: `format: run.format, termLanguage: workspaces.pair.term` (drop the ternary). `startSession`:
  `ListeningQuestion.generate(from: words, count: 10, format: format, termLanguage: workspaces.pair.term)`.
- `@State private var placements: [Int: Int] = [:]`; reset in `advanceToNextQuestion` next to `answer = ""`.
- `navigationTitle`: `.typing` "Spelling", `.letters` "Build the word", otherwise "Listening".
- `promptTitle`, all pair-aware with `let adverb = workspaces.pair.term.names.adverb` (the Spelling row
  now shows the typed task to de/en workspaces too):
  - `.choices` → `String(localized: "Listen and choose the word \(adverb)")` (replaces "Listen and choose the Polish word");
  - `.translation` → `String(localized: "Type the word \(adverb)")` (replaces "Enter the translation into Polish"; same key as the Spelling row subtitle);
  - `.dictation` → unchanged "Listen and write the word";
  - `.letters` → `String(localized: "Build the word \(adverb)")`.
- Prompt card: translation `Text` (id `listeningPrompt`) when mode is `.translation` or `.letters`;
  `replayButton` only when mode is `.choices` or `.dictation`.
- Answer area: `switch question.mode` — `.choices` → `choiceAnswers`; `.letters` →
  `if let puzzle = question.letters { LetterTilesAnswer(puzzle:, placements: $placements, isChecked: submittedAnswer != nil) { submit(puzzle.assembled(placements), for: question) } }`;
  otherwise `spellingAnswer`.
- Focus (`.task`, `onChange(of: currentIndex)`): only `.translation`/`.dictation`.
- `speakCurrentQuestion`: guard `question.mode == .choices || question.mode == .dictation` (no speech
  for `.translation` and `.letters`).
- `submit`: `let knowledgeAnswer = question.knowledgeAnswer(answer)`; rest unchanged (records with
  `question.mode.exercise`, `affectsPlan: run == nil`; score and auto-advance shared).
  `achievements.record(.answer(mode: question.mode.achievementMode, isCorrect: isCorrect))` (D7). "Your answer" shows the built word (already `mode != .choices`).
- Result "N of M" `Text`: `.accessibilityIdentifier("listeningResultScore")` (E2E).

**`Remember/Views/Practice/TodaySessionView.swift`**
- `@State private var lettersScore: (correct: Int, total: Int)?`.
- `case .letters:` → `ListeningPracticeView(folderID: folderID, run: PracticeRun(wordIDs: reinforcement, format: .letters) { lettersScore = ($0, $1); advance() })`.
- `stageName(.letters)` = "Build the word".
- `scoreCapsules`: quiz, `scoreCapsule(Text("Build the word: \(c) of \(t)"), icon: "textformat")`,
  listening, spelling (spelling icon `pencil` → `keyboard`).
- Header doc comment: new order.

**`Remember/Views/Today/TodayView.swift`** (`modeList(wordCount:)`)
- After the Quiz link: divider + `NavigationLink { ListeningPracticeView(folderID: selectedFolderID, format: .letters) } label: { ModeRow(title: "Build the word", subtitle: "Build the word \(workspaces.pair.term.names.adverb)", icon: "textformat") }`, `.disabled(wordCount == 0)`, id `lettersModeRow`.
- Listening row: unchanged.
- After Listening: divider + Spelling row → `ListeningPracticeView(folderID:, format: .typing)`,
  `ModeRow(title: "Spelling", subtitle: "Type the word \(workspaces.pair.term.names.adverb)", icon: "keyboard")`,
  `.disabled(wordCount == 0)`, id `spellingModeRow`.
- `hint(for: .start/.continue)`: "Flashcards, then a quiz, word building, listening and spelling with the same words".

### Tests support

**`RememberUITests/E2ETestCase.swift`**: add `buildWord` to `enum Fixture`.

### Localization: `Remember/Localizable.xcstrings` (en + ru; no plural forms: "X of Y" patterns)

| Key (en) | ru | Comment |
|---|---|---|
| Build the word | Собери слово | row title, stage name, nav title |
| Build the word %@ | Собери слово %@ | row subtitle and prompt; %@ = language adverb ("in Polish") |
| Type the word %@ | Напиши слово %@ | Spelling row subtitle and typed-task prompt; %@ = language adverb (replaces "Enter the translation into Polish"; delete the old key) |
| Listen and choose the word %@ | Прослушайте и выберите слово %@ | listening choices prompt; %@ = language adverb (replaces "Listen and choose the Polish word"; delete the old key) |
| Build the word: %lld of %lld | Собери слово: %1$lld из %2$lld | guided summary capsule |
| Clear | Стереть | clears all letters |
| Letter %lld of %lld, empty | Буква %1$lld из %2$lld, пусто | VoiceOver, empty cell |
| Letter %lld of %lld: %@ | Буква %1$lld из %2$lld: %3$@ | VoiceOver, filled cell (%@ = letter) |
| Returns the letter to the tiles | Возвращает букву к плиткам | VoiceOver hint, filled cell |
| Puts the letter in the next empty cell | Ставит букву в следующую пустую клетку | VoiceOver hint, tile |
| Flashcards, then a quiz, word building, listening and spelling with the same words | Карточки, потом викторина, сборка слова, «На слух» и написание с теми же словами | hero hint (delete the old key) |

Reused: "Spelling", "Listening", "Check", "Correct answer"/"Wrong answer", "Correct!", "Correct answer:
%@", "Your answer: %@", "Next question", "To results", "Listen and write the word".

### Docs: `docs/architecture.md` (match by text; line numbers differ on the reminders branch)

- Knowledge ring bullet: "quiz/listening/letters/typing/games move it by `PracticeExercise.steps`".
- Bullet "Quiz/listening answers on a due word schedule like Good/Again…" → "Quiz, listening, build
  the word and spelling answers on a due word schedule like Good/Again…" (verified:
  `SRSEngine.practiceGrade` grades `.choice` Good/Again and `.typed` Good/Again/soft miss whenever the
  word is due and `affectsPlan`).
- "Listening format by tier…" → keep it for the Listening row (`.adaptive`) and add: "Practice formats
  (`ListeningFormat`): `.audio` = choices at tier 0–1, dictation from 2; `.typing` = spelling from the translation; `.letters` = build the word from tiles
  (`LetterTilesPuzzle`, decoys per term language; no letters or > 16 → typing). Only choice/dictation
  answers count toward "Sharp ear" (`achievementMode`). Other practice: Build the word (`.letters`),
  Listening (`.adaptive`), Spelling (`.typing`)."
- Guided bullet: "flashcards → quiz (pool ≥ 4) → build the word `.letters` → listening `.audio` →
  typing → summary".
- No other doc carries coefficient numbers; old plans (`knowledge-scoring-service.md`) are history and stay.

## Reuse

- Recording/grading: `DailyStudyStore.recordPracticeAnswer` + `PracticeExercise` table (one new row);
  `ListeningQuestion.matches` for the built-word comparison.
- `ListeningPracticeView`: progress, prompt card, tier badge, feedback, Next, auto-advance, result screen.
- Achievements: the existing `.answer` call, with the mode from `ListeningAnswerMode.achievementMode` (D7).
- UI: `PrimaryButtonStyle`, `cardStyle`, `KnowledgeTierBadge`, `ModeRow`/`modeDivider`/`TileButtonStyle`,
  `StepCapsules` via `GuidedSession.steps`, `scoreCapsule`; tokens `AppSpacing`, `AppRadius` and the
  colours below. No new token or shared component → DESIGN.md unchanged.

## Design spec (direction A, mobile-ios-design)

**Prompt card** (unchanged `cardStyle(cornerRadius: AppRadius.hero)`): tier badge; `.subheadline.weight(.medium)`
`subtleText` "Build the word in Polish"; translation `.largeTitle.weight(.bold)` `appInk`. No speaker.

**Cell row** (`WrapLayout`, spacing `AppSpacing.xs`, rows centered). `@ScaledMetric(relativeTo: .title2)`
cell `44 × 52`; letters `.title2.weight(.bold)`; shape `RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)`.

| Cell | Look |
|---|---|
| Fixed non-letter (-, ', ?) | `appInk` text, no chrome, height = cell height |
| Space | empty, width `AppSpacing.s`, hidden from VoiceOver |
| Empty slot | clear fill, 1.5 pt dashed `subtleText` stroke (`StrokeStyle(lineWidth: 1.5, dash: [4, 3])`) |
| Next empty slot (not checked) | 2 pt solid `appAccentStrong` stroke |
| Filled slot | `cardBackground` + 1 pt `appCardEdge`, `appInk` letter |
| Checked right | `appMasterySurface` + 1.5 pt `appMastery`, `appMastery` letter |
| Checked wrong | `appErrorSurface` + 1.5 pt `appError`, `appError` letter + `.strikethrough()` |

Filled slot = `Button(.plain)` that empties it; disabled after check. Checked colours are the existing
answer-feedback pairs (no new contrast pair); wrong is not colour-only (strikethrough + VoiceOver value).

**Tile row** (`WrapLayout`, spacing `AppSpacing.xs`, centered), only before check: `@ScaledMetric` min
`48 × 52`, horizontal padding `AppSpacing.s`, `.title2.weight(.semibold)` `appInk`, `cardBackground` + 1 pt
`appCardEdge`, radius `AppRadius.control`, `.buttonStyle(.plain)`. Used tile: `.disabled(true)` +
`.opacity(0.3)`, keeps its place.

**Clear** «Стереть»: text button `.subheadline.weight(.semibold)` `appAccentText`, `.plain`,
`.frame(minHeight: 44)`, centered under the tiles, disabled when no slot is filled, hidden after check.

**Check**: `PrimaryButtonStyle()` (the one primary action), id `listeningCheckButton`, disabled until
complete, hidden after check. Feedback and Next: existing listening ones.

**Spacing** `AppSpacing.xl` between card, cells and tiles (parent `VStack`). **Motion**
`.animation(reduceMotion ? nil : .snappy(duration: 0.2), value: placements)`. **Haptics**: none per tap
(DESIGN: never on every tap); success/error come from the parent.

**Accessibility**: slot labels "Letter n of m, empty" / "Letter n of m: x" + hint "Returns the letter to
the tiles", `.isButton` when filled; after check value "Correct answer"/"Wrong answer". Tiles: label =
letter (`Text(verbatim:)`), hint "Puts the letter in the next empty cell". Fixed cells read as their
character and are not counted in n/m. Each placement posts an `AccessibilityNotification.Announcement`
with the filled cell's label. IDs: slots `letterSlot-<n>` (n = letter ordinal, 1-based), tiles `letterTile-<letter>-<occurrence>` (e.g. `letterTile-o-0`,
`letterTile-ó-0`), clear `letterTilesClear`. AX sizes: rows wrap inside the existing ScrollView.

**Other practice rows**: `ModeRow` glyphs `textformat` (Build the word, the mockup's "Aa") and `keyboard`
(Spelling; its done capsule changes from `pencil` to `keyboard` too). **Done capsule**: `textformat`.

## Data compatibility

- No SwiftData model change, no migration, no DB change. `ReviewLogEntry.mode` stays `listening` for
  letters (D5); `RemoteRecords` validation untouched.
- Existing ring state (`gameTierQuarters`, `gameTierBase`) keeps working: only future dictation answers
  move less; nothing stored is rewritten.
- A build-the-word `.choice` answer on a due word in Other practice schedules Good/Again exactly like a
  listening choice (existing `recordPracticeAnswer` behaviour); guided answers use `affectsPlan: false`.
- Fixture `buildWord` appended to `UITestFixture` (DEBUG only).

## Verification

### Unit tests (RememberTests)

**`LetterTilesPuzzleTests.swift` (new)** — every puzzle built with `language: .polish` unless noted.
- `testKotHasThreeSlotsAndLookAlikeDecoys`: tiles `[d, g, k, o, ó, t]`.
- `testDecoysFollowLetterOrderThenTableOrder`: "jabłko" → `[a, ą, b, j, k, l, ł, o, p]`; a term letter
  is never a decoy.
- `testDecoysPadFromVowels`: "mama" → `[a, a, ą, e, m, m]`; "w" → `[a, f, w]`.
- `testNonLettersAreFixedCells`: "dzień dobry" (10 slots, `slotCells == [0, 1, 2, 3, 4, 6, 7, 8, 9, 10]`
  so cell 6 "d" is letter ordinal 6 of 10 — the space is skipped; tiles `[b, d, d, e, i, ń, o, r, t, y, z, ź, ż]`),
  "e-mail" (5 slots), "co?" (2 slots).
- `testDecoysUseOnlyTheTermLanguage`: de "Haus" → decoys `[ä, ü, ß]`, tiles `[a, ä, h, s, ß, u, ü]`, no
  ą/ó/ś; en "cat" → decoys `[d, e]`, every tile in a–z.
- `testUppercaseIsLowercasedTileAndAssembledKeepsCase`: "Łódź" tiles `[d, l, ł, o, ó, u, ź]`; right
  placement assembles "Łódź".
- `testNoLettersOrTooManyGivesNil`: "", " ", "123", "?!", a 17-letter term → nil; "przedsiębiorstwo"
  (16) → non-nil.
- `testPlacingFillsLowestEmptySlotIgnoresUsedTilesAndFullPuzzle`: keys are cell indices ("dzień dobry":
  the 6th placement lands on cell 6, never on the space 5); after `placements[cell] = nil` the next
  placement fills that freed cell.
- `testDuplicateLettersAcceptEitherTile` ("mama", both `a` tiles in either `a` cell → `isSlotCorrect`).
- `testSameTermGivesSamePuzzle`.

**`ListeningQuestionTests.swift`**
- New: `testLettersFormatAsksTheTranslationWithAPuzzle` (tiers 0 and 3: mode `.letters`, prompt =
  translation, `letters` non-nil); `testLettersFormatFallsBackToTypingWithoutLetters` ("123");
  `testOnlyLettersQuestionsCarryAPuzzle` (`.audio`, `.typing`);
  `testKnowledgeAnswerPerMode`: letters "kot" right order → `.choice(true)`, "tok" → `.choice(false)`,
  " KOT " → true; choices exact match; translation/dictation → `.typed`.
- `testAnswerModeMapsToItsExercise`: add `.letters → .letters`.
- `testOnlyAudioAnswersCountAsListeningForAchievements` (D7): `.choices`/`.dictation` → `.listening`,
  `.letters`/`.translation` → `.quiz`.
- Existing tests stay as they are (`.adaptive` is kept); the new `termLanguage` parameter defaults to
  `.polish`, so no call changes.

**`KnowledgeProgressServiceTests.swift`** (dictation +0.5 / −0.5 / −0.5)
- `testCoefficientTableMatchesTheSpec`: dictation `(2, -2, -2)`, add letters `(2, -2, -2)`.
- `testEveryTableRow` dictation rows from tier 1/0q: exact `(true, 1, 1, 2, false)`, near `(false, 0.6, 1, -2, false)`,
  boundary `(false, 0.5, 1, -2, false)`, far `(false, 0.1, 1, -2, false)`; add letters rows
  `.choice(true)` → `(1, 2, false)`, `.choice(false)` → `(1, -2, false)`.
- `testSimilarityExactlyHalfIsAMissNotANearMiss`: dictation tuple `(-2, -2)`; delete the dictation-only
  `if` branch (both exercises use the generic asserts).
- `testBoundsAtZeroAndThree`: unchanged (verified: clamping gives the same tuples with ±2).
- `testOneDayToTierThreeWithoutCap`: after typing (tier 2) apply `.letters` correct then `.dictation`
  exact → `[3, 0]` (the session order).
- `testPracticeAnswersNeverTouchSoftMisses`: add `.letters` to the list.

**`DailyStudyStoreTests.swift`**
- `testAWrongReinforcementAnswerAfterGoodLowersTheTierButKeepsTheWordDone`: record the wrong dictation
  twice (−0.5 each) → tier 1.
- `testReinforcementMovesKnowledgeLikeAPlanAnswer`: add `(.letters, .choice(true))`, `(.letters, .choice(false))`.
- `testGuidedReinforcementCanReachTierThreeTheSameDay…`: unchanged (Good 2 → quiz 2q2 → dictation +2 = 3; verified).

**`DailyStudyGameTests.swift`**
- `testStickyCreditSurvivesLosingTierPendingAndFreePractice`: the "loses tier 3" step records the wrong
  dictation twice. `testAWordAlreadyCountedBySlotGainsNoExtraCreditFromPractice`: unchanged (2 → 2q2 → 3).

**`GuidedSessionTests.swift`**
- `testStagesAfterCards` → `[.quiz, .letters, .listening, .typing, .done]` / `[.letters, .listening, .typing, .done]`.
- `testHeaderStepsAreFourOrThree` → rename `…FiveOrFour`; letters is step 3 of 5 / 2 of 4, listening 4 / 3.

**`UITestSupportTests.swift`**
- `testFixtureNamesArePinned`: append `"buildWord"`.
- New `testBuildWordHasOnlyKot`: one active word kot, not due, derived tier 2;
  `LetterTilesPuzzle(term: "kot", language: .polish)` tiles
  `[d, g, k, o, ó, t]`.

### E2E (RememberUITests, Russian UI; per `xcuitest-e2e`: fixtures only, ids, shared waits, few taps)

**`GuidedSessionFlowTests`** (shard `practice`)
- `testGuidedAnswersMakeTheWordLearnedAndKeepTodayDone` (`guidedSession`): headers «Шаг 1 из 5 · Карточки»,
  «Шаг 2 из 5 · Викторина»; then `waitForStep("Шаг 3 из 5 · Собери слово")`, tap `letterTile-k-0`,
  `letterTile-o-0`, `letterTile-t-0` (each `waitForHittable`), `waitForEnabled` + tap
  `listeningCheckButton`; the right answer auto-advances to «Шаг 4 из 5 · На слух» (type "kot", Check),
  then «Шаг 5 из 5 · Написание» as now. Doc comment: Good (2) + quiz (+0.5) + build (+0.5) = tier 3, so the
  "выучено 1" assertion stays; +4 taps.
- `testLearnedCatalogWordIsPractisedInTheQuiz`: «Шаг 2 из 5 · Викторина».
- `testSessionAfterThePlanReportsWordsBeyondThePlan` (`offPlanDue`) — the wrong build path: «Шаг 1 из 4 ·
  Карточки»; «Шаг 2 из 4 · Собери слово»: tap `letterTile-t-0`, `letterTile-o-0`, `letterTile-k-0`; remove-one: tap
  `letterSlot-1` (t returns), `wait(for: \.isEnabled, toEqual: false)` on `listeningCheckButton`, tap
  `letterTile-t-0` again (refills the freed first cell); Check,
  `waitFor(element("listeningFeedback"), "label CONTAINS 'Ваш ответ: tok'", …)`, tap `listeningNextButton`
  (no auto-advance on a wrong answer, so no timer race); «Шаг 3 из 4 · На слух» "x" + Check + Next
  (kot stays at tier ≥ 2 after −0.5, so it is still dictation); «Шаг 4 из 4 · Написание» as now. +7 taps.

**Header strings in other classes**: `FlashcardsFlowTests` (practice), `StudyPlanFlowTests`,
`StudyProgressFlowTests` (study): «Шаг 2 из 4 · Викторина» → «Шаг 2 из 5 · Викторина».

**`TodayFlowTests`** (practice): add `lettersModeRow`, `spellingModeRow` to the scrolled row list (no taps).

**`ListeningFlowTests`** (shard `dictionary`)
- `testWrongAnswerShowsTranslationAndNextIsReachableAtLargestText`: unchanged (the Listening row stays
  adaptive).
- New `testSpellingRowGradesTheTypedWord` on `buildWord` (one word, kot; the fixture fits, so no new
  fixture): `spellingModeRow` → `scrollTo` → tap; `waitForTabBarHidden`; `listeningAnswer` →
  `waitForHittable`, tap, `typeText("kot")`; `waitForEnabled` + tap `listeningCheckButton`; then
  `waitForLabel(element("listeningResultScore"), equals: "1 из 1")` (auto-advance; no Next tap). ~3 taps.
  This is the "Spelling opens and grades" scenario.
- New `testBuildTheWordRowSolvesAndShowsTheResult` on `buildWord`: `lettersModeRow` → `scrollTo` → tap;
  `waitForTabBarHidden`; tap `letterTile-k-0`, `letterTile-o-0`, `letterTile-t-0`; Check; then
  `waitForLabel(element("listeningResultScore"), equals: "1 из 1")` (auto-advance after 4 s, within
  `defaultTimeout` 20 s; no Next tap to avoid racing the timer). ~5 taps.
- Wrong path and remove-one: in the guided `offPlanDue` test above. Clear (`placements = [:]`) is checked
  manually.

No new class → `bash .github/scripts/check-e2e-shards.sh .github/workflows/ci.yml RememberUITests` stays
green. Affected shards: `practice` (GuidedSession, Flashcards, Today), `study` (StudyPlan,
StudyProgress), `dictionary` (Listening). The PR touches shared code (Stores-adjacent services,
`ListeningPracticeView`, `Localizable.xcstrings`, `E2ETestCase`) → **no `e2e:*` label**, all shards run.

### Build and checks

- `xcodegen generate` (2 new app files, 1 new test file).
- Build `-scheme Remember` with zero warnings; also `-warn-long-expression-type-checking=100` on the new
  files (CI compiler).
- `scripts/check-localization.sh <DerivedData>`.
- Unit tests: `-scheme RememberUnitTests -parallel-testing-enabled NO … test` on the iOS 26 simulator;
  totals from the xcresult.
- E2E locally, one iOS 26 simulator: `-scheme RememberE2E -only-testing:RememberUITests/GuidedSessionFlowTests
  -only-testing:RememberUITests/ListeningFlowTests -only-testing:RememberUITests/TodayFlowTests
  -only-testing:RememberUITests/FlashcardsFlowTests -only-testing:RememberUITests/StudyPlanFlowTests
  -only-testing:RememberUITests/StudyProgressFlowTests`.
- No DB change → no `test-db.sh`.

### Manual checks

- Pilot gate screenshots (mobile-ios-design §1.4): build-the-word in progress, wrong, right, and Other
  practice with the two new rows — light, dark, AX5.
- Tapping a filled cell returns its letter to the tiles (tile re-enabled, Check disabled again);
  «Стереть» empties all cells, re-enables every tile and disables Check (and itself).
- VoiceOver: cells, tiles, Clear, Check, feedback; the announcement "Буква n из m: x" after each
  placement; Russian pronunciation of a/ą, o/ó, z/ż/ź tiles (if
  twins sound the same, file a follow-up for explicit tile labels).
- Reduce Motion: no placement animation. No sound at any point in the build step (Today and Other practice).
- Long words at default and AX5: «przedsiębiorstwo» (16, tiles wrap), «dzień dobry» (space cell),
  a > 16-letter phrase falls back to typing.
- German workspace word with ä/ö/ü/ß: prompt «Собери слово по-немецки», decoys only German letters;
  the Spelling row in an English workspace shows «Напиши слово по-английски».
- "Sharp ear" progress (Achievements) does not grow from build-the-word or spelling answers.
- Spelling row asks the typed task in every tier; the Listening row behaves as before.
- Today on the `buildWord` fixture shows Other practice with Build the word and Spelling enabled
  (one word; the E2E tests rely on it).
- Ring after a guided session: +0.5 per build and per dictation answer.

## Risks

- **Overlap with the unmerged study-reminders branch** (`feature/study-reminders`, commit 3cc958f; also
  uncommitted `Remember/InfoPlist.xcstrings` and the user's edited `mockups.html`). It touches
  `TodayView.swift`, `E2ETestCase.swift`, `Localizable.xcstrings`, `UITestSupportTests.swift`,
  `docs/architecture.md`. Implement on `feature/letter-tiles-practice` from `main` in a separate
  worktree; whichever PR merges second rebases (catalog JSON conflicts: re-add keys, do not hand-merge
  blindly). Never stage `InfoPlist.xcstrings`; local Xcode rewrites catalogs — avoid `commit -a`.
- **Guided E2E gets longer** (+4 and +7 taps in two tests, ~15–30 s on CI). Accepted: the step must be answered.
- **`ListeningPracticeView` grows** to four modes; mitigated by `LetterTilesAnswer` and the pure
  `LetterTilesPuzzle`/`knowledgeAnswer`.
- **Sorted tiles** show the word's letter set alphabetically; on 2–3-letter words the task is easy.
  Accepted (mockup A had shuffled tiles; a seeded shuffle is more code and harder to test).
- **"Sharp ear" slows for existing users**: spelling answers stopped counting toward it (D7). Stored
  `listeningCorrect` is untouched; only future typed answers (Spelling, guided spelling, the Listening
  row's tier-2 typed questions) no longer add to it.
- **Register of row subtitles**: new rows use the user's imperative («Собери слово по-польски», «Напиши…»)
  while Карточки/Викторина/На слух keep infinitives («Вспомнить перевод»). Left as is (out of scope);
  flag at the screenshot gate.
- **Dictation becomes cheaper** (+0.5): reaching tier 3 in one guided session now needs the build step
  (Good 2 + quiz/build ±0.5 each). Intended by the user.

## Approval

2026-12-15 — approved by user.
