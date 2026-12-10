# Fill the gaps (letter tiles) practice

> **Status (2026-12-10): parked by the user — not approved, do not implement yet.**
> Resume with `/ios-feature-flow .codex/plans/letter-tiles-practice.md` after PR1
> (`.codex/plans/knowledge-scoring-service.md`) is merged.
> Done so far: mockups (user chose direction B), plan, one critic pass (findings applied).
> Still to do: re-align with PR1's real API (exercise enum + coefficient row `+0.5 / −0.5`),
> plan-reviewer pass, approval gate. Context from the user:
> - Step order in Today: cards → quiz → listening → **fill the gaps** → spelling; also an Other practice row.
> - Ring coefficient for this step: +0.5 correct, −0.5 wrong (user's choice; easier than typing).
> - Global ring rules (all coefficients, "every answer changes knowledge", no daily cap) are PR1, not here.

**Depends on PR1 "knowledge scoring service"** (one service plus one constants table of per-practice
ring coefficients in quarters; every answer, including Today reinforcement, changes knowledge). This
is PR2 and is built on top of PR1's branch. Recording details follow PR1; this plan names PR1's API by
intent only.

Base: HEAD de32ae6 + PR1. Mode: full. Mockups: `.codex/plans/letter-tiles-practice/mockups.html` (direction B).
Not part of this task (uncommitted, leave untouched): `.codex/plans/feedback-todo.md`, `Remember/Info.plist`,
`Remember/InfoPlist.xcstrings`, `project.yml`, `supabase/tests/feedback.sql`,
`supabase/migrations/20261210120000_feedback_done.sql`, `supabase/migrations/20261210120100_feedback_done_trigger.sql`.

## Goal

1. A new practice, «Заполни пропуски» / "Fill the gaps". The Polish word is shown with some letters
   in place and the rest as empty gaps. The user fills the gaps by tapping letter tiles (the hidden
   letters plus look-alike decoys), then taps Check. The answer is right when every gap holds the right letter.
2. It is step 4 of the guided Today session: cards → quiz (if available) → listening → **fill the gaps** →
   spelling → done. It is also a row in "Other practice", between Quiz and Listening.

## Constraints (user instructions, verbatim)

> "я хочу сделать доп тренировку - где бы человек выбирал часть букв из предоложенных чтоб ввести слово- нужен макет и план тестов и тд - также я хочу чтобы этот шаг был после аудио шага и до ввода полностью с клавиатуры и также был в Other Practice"

From the launching agent: prefer the smallest solution that reuses existing code; AGENTS.md invariants
and verification rules win; all strings in en + ru; tiles ≥ 44 pt, VoiceOver labels, Reduce Motion,
AX sizes wrap. Scope (binding): knowledge scoring lives in PR1; this PR only adds the step and its
coefficient.

## Decisions

- **D1: direction B, «Заполни пропуски» (user).** Some letters are already in place and the rest are
  gaps. The tiles are the hidden letters plus decoys. Tapping a tile fills the first empty gap. Tapping a
  filled gap returns its letter. Check is enabled once every gap is filled. Feedback works as in
  listening: per-gap ✓/✕ (not colour-only), "Correct answer: term — translation", auto-advance after
  4 s on a correct answer, and "Next question". The answer is correct when every gap is correct
  (`LetterPuzzle.isSolved`). No `.typed` / similarity grading is used for this step (critic M2).
  - The prompt is the translation plus the existing **Replay** button, as in the mockup. Pronunciation
    plays only on tap, never automatically: auto-play would turn the step into dictation.
  - The gap and decoy rules are in "Gap rule" below. They are deterministic, with no randomness, so they
    can be unit-tested exactly.
- **D2: guided order (user).** cards → quiz? → listening → letters → typing → done. The header counts
  the step («Шаг 4 из 5 · Заполни пропуски»), and the done screen adds a score capsule.
- **D3: Other practice row (user).** The row sits between Quiz and Listening, is disabled when there
  are no words, and opens `ListeningPracticeView(format: .letters)`. It reuses the listening result
  screen ("N of M", "Try again").
- **D4: graded through PR1's knowledge scoring service (user, binding).** The letters step gets its own
  entry in PR1's coefficients table: **+0.5 tier on correct, −0.5 tier on wrong** (±2 quarters). It is
  recorded through PR1's single answer-recording path, in both the Today session and Other practice,
  exactly like the other steps after PR1. If PR1 still distinguishes Today reinforcement for plan
  counters, the letters step follows the same rule as listening and spelling. This PR adds no grading
  or recording logic of its own; it only passes "letters practice, correct/incorrect" and adds the
  table row.
- **D5: no new `PracticeMode`.** Fill-the-gaps answers use `.listening`, the same as the spelling
  stage today. `PracticeMode` is persisted in `ReviewLogEntry.mode`, validated in
  `Backend/RemoteRecords.swift`, and limited by the server check constraint
  `review_logs_mode_known (mode in ('flashcards','quiz','listening'))`. A new case would need a DB
  migration and validator change, and nothing persisted needs to tell these answers apart.
  Consequence: correct fill-the-gaps answers count toward "Sharp ear" (50 listening answers), as
  spelling already does.
- **D6: host view.** The mode is a new `ListeningAnswerMode.letters` inside `ListeningPracticeView`.
  It reuses the progress bar, prompt card, tier badge, feedback, Next, auto-advance, result screen,
  recording and achievements. The only new view is a subview for gaps and tiles (`LetterTilesAnswer`).
  `PracticeRun.Format` is deleted and `PracticeRun.format` becomes `ListeningFormat`, which gets a
  `.letters` case. This removes a duplicate enum and its mapping.

### Gap rule (`LetterPuzzle`, pure, unit-tested)

Input: `word.term`, trimmed and `precomposedStringWithCanonicalMapping`. Cells are the term's
`Character`s.

1. **Hideable** = `c.isLetter`, regardless of case. Non-letters (space, hyphen, apostrophe,
   punctuation, digits) are always shown. Tiles are shown lowercased. The gap check compares lowercased
   characters. `assembled` writes a tile in the cell's case, so "Your answer" for "Łódź" reads "Łódź",
   not "łódź".
2. A term with no letters (for example "123", "", "?!") → `LetterPuzzle(term:)` returns nil. The
   question then falls back to `.translation` (typed), the same fallback that choices use.
3. Gap count `g = min(6, max(1, H / 2))`, where H is the number of hideable letters. So 1–3 letters give
   1 gap, 4–5 give 2, 6–7 give 3, and 12 or more give 6 (cap).
4. Gap selection, in order of H:
   - first the non-ASCII letters (ą ć ę ł ń ó ś ź ż and uppercase forms, ä ö ü ß for German), in term order;
   - then hideable letters at odd H-indices (1, 3, 5, …);
   - then even H-indices;
   - stop at g.

   Example: "jabłko" → `j _ b _ k _` (a, ł, o). This matches mockup B1. "kot" → `k _ t` (o).
   "dzień dobry" → gaps in selection order ń, z, e, d, b; the space is a fixed cell. "Łódź" (H = 4,
   g = 2) → gaps Ł, ó; tiles show ł, ó.
5. **Decoys**, between 2 and 3:
   - Order: go through the gap letters (lowercased) in **gap-selection priority order** (rule 4) and take
     each letter's twins **in table order**. Skip a twin that equals any gap letter or is already taken.
     Stop at 3.
   - If fewer than 2, pad from the filler "aeiouy", with the same skips.
   - Twins table (`// l10n:data` region): a↔ą, c↔ć, e↔ę, l↔ł, n↔ń, o↔ó, ó→u, u→ó, s↔ś, z→ż ź,
     ż→z ź, ź→z ż, ä→a, ö→o, ü→u, ß→s, i↔y, b↔p, d↔t, g↔k, w↔f.
   - Examples: "jabłko" (selection ł, a, o) → l, ą, ó. "dzień dobry" (ń, z, e, d, b) → n, ż, ź.
     "kot" → ó, a. "w" → f, a. "mama" (gaps a, a) → ą, e.
6. **Tiles** = one tile per gap (duplicates kept) plus the decoys, sorted by the Polish alphabet
   `aąbcćdeęfghijklłmnńoóprsśtuvwxyzźż`, then `äöüß`, then any other character by its string.
   `q` is not in that alphabet (it is not Polish), so it sorts with the "other" characters. The code
   says so in a one-line comment. The order is deterministic and reveals no positions. "jabłko" →
   a ą l ł o ó (mockup). "kot" → a o ó. "dzień dobry" → b d e n ń z ź ż.
7. **Placement state** is `[Int: Int]` (gap index → tile index).
   - `placing(tile:in:)` puts an unused tile into the lowest empty gap. It does nothing if the tile is
     already used or every gap is filled.
   - Removing a letter is `placements[gap] = nil` in the view.
   - `isComplete` means `placements.count == gapCount`.
8. `assembled(_:)` returns the cells with each gap replaced by its tile character in the cell's case
   (display only: "Your answer").
   `isGapCorrect(_:_: )` is true when the lowercased tile character equals the lowercased cell
   character, so any tile with the same letter is accepted (duplicates). `isSolved` is true when the
   puzzle is complete and every gap is correct.

## Acceptance criteria

- **AC-1:** Today → Other practice shows "Fill the gaps" / «Заполни пропуски» with the subtitle "Fill in
  the missing letters" / «Вставь пропущенные буквы», between Quiz and Listening. It is disabled when the
  scope has no words.
- **AC-2:** The row opens a 10-question session (or fewer if there are fewer words), titled «Заполни
  пропуски». Each question shows the translation, the Replay button (no auto-play), the word with gaps
  per the Gap rule, and the tiles.
- **AC-3:** Tapping a tile fills the lowest empty gap and dims and disables that tile. Tapping a filled
  gap empties it and re-enables its tile. Check is enabled only when every gap is filled.
- **AC-4:** On Check, each gap shows ✓/✕ state: a coloured surface, strikethrough on a wrong letter,
  and a VoiceOver value. The tiles and Check disappear.
  - A wrong answer shows «Правильный ответ: term — translation» and «Ваш ответ: assembled»; Next moves on.
  - A correct answer shows «Верно!» plus "term — translation" and advances after 4 s, or on Next.
- **AC-5:** After the last question, the standalone mode shows the listening result screen ("N of M",
  Correct/Incorrect badges, Try again).
- **AC-6:** A term with no letters is asked as the typed translation task in the same session.
- **AC-7:** The guided session runs cards → quiz (pool ≥ 4) → listening → fill the gaps → spelling →
  done. The header shows «Шаг 4 из 5 · Заполни пропуски» (or «Шаг 3 из 4 …» without the quiz). The
  done screen shows a «Пропуски: X из Y» capsule between listening and spelling.
- **AC-8:** Tiles and filled gaps are at least 44×44 pt. The gap and tile rows wrap at every Dynamic
  Type size up to AX5 without clipping. VoiceOver reads "Gap n of m, empty" or "Gap n of m: x", and
  tiles by their letter. Reduce Motion removes the placement animation.
- **AC-9:** Every new string has en and ru. The old hero hint key is removed.
- **AC-10:** Each fill-the-gaps answer, in Today and in Other practice, changes the word's knowledge
  through PR1's service by +0.5 tier when correct and −0.5 tier when wrong.

## Changes by file

### Services

**`Remember/Services/Practice/LetterPuzzle.swift` (new, ~110 lines)**

```swift
/// The "Fill the gaps" task for one term. Pure and deterministic; rules in the plan's Gap rule.
struct LetterPuzzle: Equatable {
    struct Cell: Equatable { let character: Character; let isGap: Bool }
    static let maxGaps = 6
    static let maxDecoys = 3
    static let minDecoys = 2
    let cells: [Cell]
    let tiles: [Character]
    init?(term: String)
    var gapCount: Int                                      // cells.filter(\.isGap).count
    var gapCells: [Int]                                    // indices into cells, gap order
    func placing(tile: Int, in placements: [Int: Int]) -> [Int: Int]
    func isComplete(_ placements: [Int: Int]) -> Bool
    func assembled(_ placements: [Int: Int]) -> String     // empty gaps are dropped; display only
    func isGapCorrect(_ gap: Int, _ placements: [Int: Int]) -> Bool
    func isSolved(_ placements: [Int: Int]) -> Bool
}
```

- Keep the twins table, filler, alphabet and constants in one `// l10n:data` region.
- `xcodegen generate` is required (new file).

**`Remember/Services/Practice/ListeningQuestion.swift`**
- `ListeningAnswerMode`: add `case letters`.
- `ListeningFormat`: add `case letters`. Update the doc comment: the guided session forces
  `.typing`, `.audio` or `.letters`.
- `ListeningQuestion`: add `var letters: LetterPuzzle? = nil`. It is non-nil only for `.letters`.
  As a `var` with a default, the memberwise init stays source-compatible.
- `question(for:among:format:)`:
  - For `.letters`, build `LetterPuzzle(term: word.term)`. If it is nil, set `mode = .translation`.
  - The prompt is `word.translation` for `.translation` and `.letters`.
  - Pass `letters`.
- `mode(for:format:)`: `.letters` → `.letters` (no tier dependency).
- `generate(from:count:)`: add `format: ListeningFormat = .adaptive` and pass it through (critic L4).
  This is smaller than deleting the function and rewriting the call site.

**PR1's coefficients table** (file as named by PR1): add the letters row, +0.5 / −0.5 tier (±2 quarters).
Add a PR1-style unit assertion for it.

**`Remember/Services/Practice/GuidedSession.swift`**
- `Stage`: add `letters`.
- `stagesAfterCards` → `(quiz ? [.quiz] : []) + [.listening, .letters, .typing, .done]`.
- `steps` → `[.cards] + (quiz ? [.quiz] : []) + [.listening, .letters, .typing]`.
- Update the doc comments.
- `PracticeRun`: delete `enum Format`; `let format: ListeningFormat`. QuizView ignores it, as before.

### Views

**`Remember/Views/Practice/LetterTilesAnswer.swift` (new)**
- `struct LetterTilesAnswer: View` with:
  - `let puzzle: LetterPuzzle`
  - `@Binding var placements: [Int: Int]`
  - `let isChecked: Bool`
  - `let onCheck: () -> Void`
- It renders the gap row, then (while not checked) the tile row and the Check button. Details are in
  the Design spec.
- It contains a private `WrapLayout: Layout` (~35 lines): centered rows with spacing; iOS 17 has no
  wrapping stack. Comment:
  `// shortcut: wraps between any cells, not only at spaces; upgrade if long phrases read badly.`
- It is used by one screen only, so it stays in `Views/Practice` (not Components).

**`Remember/Views/Practice/ListeningPracticeView.swift`**
- Add `var format: ListeningFormat = .adaptive` (standalone).
- Add `private var listeningFormat: ListeningFormat { run?.format ?? format }`.
- `startRun`: `format: run.format` (remove the ternary).
- `startSession`: `ListeningQuestion.generate(from: words, count: 10, format: format)`.
- `@State private var placements: [Int: Int] = [:]`; set it to `[:]` in `advanceToNextQuestion` next to
  `answer = ""`.
- `navigationTitle`: switch on `listeningFormat`: `.typing` "Spelling", `.letters` "Fill the gaps",
  otherwise "Listening".
- `promptTitle`: `.letters` → "Fill in the missing letters".
- Prompt card: show the translation `Text` when `mode == .translation || mode == .letters`. The replay
  button already shows for any mode other than `.translation`.
- Answer area: `.choices` → `choiceAnswers`. `.letters` → `LetterTilesAnswer(puzzle: question.letters!, …)`;
  use `if let puzzle = question.letters` with no force unwrap. Otherwise `spellingAnswer`.
  `onCheck: { submit(puzzle.assembled(placements), for: question) }`.
- Focus: `.task` and `onChange(of: currentIndex)` focus the field only for `.translation`/`.dictation`
  (`[.translation, .dictation].contains(mode)`), not `.letters`.
- `speakCurrentQuestion(auto: Bool = true)`: guard `mode != .translation` and `!(auto && mode == .letters)`.
  The replay button calls `speakCurrentQuestion(auto: false)`.
- Letters submit: `onCheck` passes `submittedAnswer = puzzle.assembled(placements)` (display) and
  `isCorrect = puzzle.isSolved(placements)`. The answer is recorded through PR1's recording call as the
  letters practice (D4). The `.typed` branch is not used. Score, achievements (`.listening`) and
  auto-advance stay shared with the other modes.
- Result screen: add `.accessibilityIdentifier("listeningResultScore")` to the "N of M" text (for E2E).

**`Remember/Views/Practice/TodaySessionView.swift`**
- Add `@State private var lettersScore`.
- `case .letters:` → `ListeningPracticeView(folderID:, run: PracticeRun(wordIDs: reinforcement, format: .letters) { lettersScore = ($0, $1); advance() })`.
- Change `.audio`/`.typing` run formats to `ListeningFormat` (same names).
- `stageName(.letters)` = "Fill the gaps".
- `scoreCapsules`: quiz, listening, then `Text("Fill the gaps: \(c) of \(t)")` with icon `textformat`,
  then spelling.

**`Remember/Views/Today/TodayView.swift`**
- In `modeList`, after the Quiz link: `modeDivider(isAX:)` + `NavigationLink { ListeningPracticeView(folderID: selectedFolderID, format: .letters) } label: { ModeRow(title: "Fill the gaps", subtitle: "Fill in the missing letters", icon: "textformat") }`
  with `.disabled(words.isEmpty)` and `.accessibilityIdentifier("lettersModeRow")`.
- `hint(.start/.continue)`: "Flashcards, then a quiz, listening, gap filling and spelling with the same words".

**`Remember/Services/UITestSupport/UITestFixtures.swift`**
- New case `lettersPractice`, appended after `streakHistory`. Doc: "pl ← ru with one learned word (kot,
  not due): a one-question Fill the gaps / listening session."
- Seed `words = [word("кот", "kot", .translation)] // l10n:data`, as basicVocabulary seeds kot.

**`RememberUITests/E2ETestCase.swift`**
- Add `lettersPractice` to `enum Fixture` (critic M1).

### Localization: `Remember/Localizable.xcstrings` (en + ru, no plurals needed: numbers are "X of Y")

| Key (en) | ru | Comment |
|---|---|---|
| Fill the gaps | Заполни пропуски | mode row title, stage name, nav title |
| Fill in the missing letters | Вставь пропущенные буквы | row subtitle, prompt title |
| Fill the gaps: %lld of %lld | Пропуски: %1$lld из %2$lld | guided summary score |
| Gap %lld of %lld, empty | Пропуск %1$lld из %2$lld, пусто | VoiceOver, empty gap |
| Gap %lld of %lld: %@ | Пропуск %1$lld из %2$lld: %3$@ | VoiceOver, filled gap (%@ = letter) |
| Returns the letter to the tiles | Возвращает букву к плиткам | VoiceOver hint, filled gap |
| Fills the next gap | Ставит букву в следующий пропуск | VoiceOver hint, tile |
| Flashcards, then a quiz, listening, gap filling and spelling with the same words | Карточки, потом викторина, «На слух», пропуски и написание с теми же словами | hero hint (replaces the old key; delete the old key) |

Reused keys: "Check", "Correct answer"/"Wrong answer" (gap VoiceOver value after check), "Replay
pronunciation", "Correct!", "Correct answer: %@", "Your answer: %@", "Next question", "To results".

### Docs: `docs/architecture.md`

- Practice row (line ~40): the mode list now includes fill the gaps. `LetterPuzzle` is the gap/decoy
  rule.
- Guided session paragraph (~139–151): add the letters stage («Заполни пропуски», forced
  `ListeningFormat.letters`) between На слух and Написание. It is graded through PR1's service with
  the letters coefficient (±0.5 tier).

## Reuse

- Grading and recording: PR1's knowledge scoring service and its coefficients table (one new row).
- `ListeningPracticeView`: feedback, auto-advance, `resultView` and `SessionProgress`.
- Achievements: `achievements.record(.answer(mode: .listening, …))`, already in `submit`.
- UI: `PrimaryButtonStyle`, `cardStyle`, the existing `replayButton`, `KnowledgeTierBadge`,
  `ModeRow`/`modeDivider`/`TileButtonStyle`, `StepCapsules` through `GuidedSession.steps`, and
  `scoreCapsule`.
- Theme tokens only: `AppSpacing`, `AppRadius`, the colours below.

## Design spec

Direction B of the mockup. No new token, global rule or shared component, so DESIGN.md does not change.

**Prompt card.** Unchanged `cardStyle(cornerRadius: AppRadius.hero)`, top to bottom:
- tier badge;
- `.subheadline.weight(.medium)` `subtleText` "Fill in the missing letters";
- translation `.largeTitle.weight(.bold)` `appInk` (id `listeningPrompt`);
- the existing `replayButton` (64 pt soft circle + "Replay"; label "Replay pronunciation").

**Gap row** (`WrapLayout`, spacing `AppSpacing.xs` 8, rows centered). `@ScaledMetric(relativeTo: .title2)`
gives a gap of `44 × 52`. Letters use `.title2.weight(.bold)`. Shape:
`RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)`.

| Cell | Look |
|---|---|
| Fixed letter | `appInk`, no chrome, hugs width, height = gap height |
| Space | empty cell, width `AppSpacing.s` |
| Empty gap | clear fill, 1.5 pt dashed `subtleText` stroke (`StrokeStyle(lineWidth: 1.5, dash: [4, 3])`) |
| Next empty gap (lowest, not checked) | 2 pt solid `appAccentStrong` stroke |
| Filled gap | `cardBackground` + 1 pt `appCardEdge`, `appInk` letter |
| Checked correct | `appMasterySurface` + 1.5 pt `appMastery`, `appMastery` letter (5.15:1) |
| Checked wrong | `appErrorSurface` + 1.5 pt `appError`, `appError` letter + `.strikethrough()` |

- Fixed and space cells are not buttons, and space cells are hidden from VoiceOver.
- A filled gap is a `Button` (`.plain`) that empties it; it is disabled after check.
- Fixed letters use `appInk`; this spec wins over the mockup's subtle colour. The checked colours are
  existing answer-feedback pairs, so there is no new contrast pair.

**Tile row** (`WrapLayout`, spacing `AppSpacing.xs`, centered), shown only before check:
- `@ScaledMetric(relativeTo: .title2)` tile min `48 × 52`, padding horizontal `AppSpacing.s`.
- `.title2.weight(.semibold)` `appInk`, `cardBackground` + 1 pt `appCardEdge`, radius `AppRadius.control`,
  `.buttonStyle(.plain)`.
- A used tile is `.disabled(true)` + `.opacity(0.3)` and keeps its place (stable layout).

**Check.** `PrimaryButtonStyle()` (the one accent button), id `listeningCheckButton`, disabled until
complete, hidden after check. Feedback and Next are the existing listening ones.

**Spacing.** `AppSpacing.xl` between card, gaps and tiles, as in the parent `VStack`.

**Motion.** `.animation(reduceMotion ? nil : .snappy(duration: 0.2), value: placements)`. Feedback uses
the existing transition with its Reduce Motion branch.

**Haptics.** `.sensoryFeedback(.selection, trigger: placements)`. Success and error come from the parent.

**Accessibility.**
- Empty gap label: "Gap n of m, empty". Filled gap label: "Gap n of m: x", hint "Returns the letter to
  the tiles", `.isButton`. After check, value "Correct answer" / "Wrong answer".
- Tiles: label = the lowercased letter (`Text(verbatim:)`), hint "Fills the next gap"; disabled tiles read as dimmed.
- Fixed letters are read as their letter.
- Identifiers: gaps `letterGap-<gapIndex>`; tiles `letterTile-<letter>-<occurrence>` (for example
  `letterTile-o-0`, `letterTile-ó-0`).
- AX sizes: both rows wrap inside the existing ScrollView. Tiles stay ≥ 44 pt.

**Other practice row.** The `ModeRow` tile glyph is `textformat` (the mockup's "Aa"), on the `appAccentSoft`
32 pt tile.

**Done capsule.** `scoreCapsule(Text("Fill the gaps: …"), icon: "textformat")`.

## Data compatibility

- No SwiftData model change. Word fields written by grading are PR1's; this PR adds only a
  coefficients-table row.
- `ReviewLogEntry.mode` stays `listening` (D5), so the server constraint and `RemoteRecords` validation
  are untouched and there is no migration.
- Fixture `lettersPractice` is appended to `UITestFixture` (DEBUG only).

## Verification

### Unit tests (RememberTests)

**`LetterPuzzleTests.swift` (new)**
- `testJablkoHidesDiacriticThenOddLettersAndMatchesMockup`: cells `j _ b _ k _`, gaps a ł o, tiles
  `[a, ą, l, ł, o, ó]`.
- `testDiacriticsAreHiddenFirst`: "źdźbło" gaps = ź, ź, ł.
- `testGapCountIsHalfWithMinimumOneAndCapSix`: H = 1, 2, 3, 4, 7, 20 → 1, 1, 1, 2, 3, 6.
- `testNonLettersAreNeverGaps`: "dzień dobry", "e-mail", "co?" (space, hyphen and "?" stay fixed).
- `testUppercaseLettersCanBeGapsAndCompareLowercased`: "Łódź" → gaps Ł, ó; tiles show `ł`, `ó`; placing
  `ł` in the Ł gap is correct, and `assembled` gives "Łódź". "USA" yields a puzzle (one gap).
- `testTermWithoutLettersGivesNil`: "123", "", " ", "?!".
- `testDecoysFollowGapPriorityThenTableOrder`: "jabłko" decoys `[l, ą, ó]`; "dzień dobry" decoys
  `[n, ż, ź]` and tiles `[b, d, e, n, ń, z, ź, ż]`; "kot" → `[a, o, ó]`; "w" → `[a, f, w]`. A gap
  letter is never a decoy.
- `testDuplicateLettersAcceptEitherTile`: "mama" tiles `[a, a, ą, e]`; either `a` tile in either gap is
  correct.
- `testPlacingFillsLowestEmptyGapAndIgnoresUsedTilesAndFullPuzzle`: also covers remove-then-place into
  the freed gap.
- `testSolvedOnlyWhenEveryGapIsRight`: a multi-word term. All correct → `isSolved` and
  `assembled == term`. One wrong tile → not solved. Incomplete → not solved.
- `testSameTermGivesSamePuzzle` (determinism).

**`ListeningQuestionTests.swift`**
- `testLettersFormatAsksTheTranslationWithAPuzzle`: mode `.letters`, prompt = translation, `letters`
  non-nil, at tiers 0 and 3.
- `testLettersFormatFallsBackToTranslationWithoutLetters` ("123").
- `testOtherFormatsHaveNoPuzzle`.

**`GuidedSessionTests.swift`**
- `testStagesAfterCards` → `[.quiz, .listening, .letters, .typing, .done]` and
  `[.listening, .letters, .typing, .done]`.
- `testHeaderStepsAreFiveOrFour`: letters is step 4 of 5, or 3 of 4.

**PR1's coefficient tests**: one assertion that the letters entry is +0.5 / −0.5 tier (±2 quarters),
plus one store-level test that a letters answer moves the word by that amount, written in PR1's style.

**`UITestSupportTests.swift`**
- Add `"lettersPractice"` to `testFixtureNamesArePinned`.
- New `testLettersPracticeHasOnlyKot`: one active word, kot, not due; puzzle gaps `[o]`, tiles `[a, o, ó]`.

### E2E (RememberUITests, Russian UI)

**`GuidedSessionFlowTests`** (shard `practice`)
- `testCardsThenQuizListeningAndSpellingKeepTodayDone`, renamed `…ListeningGapsAndSpelling…`, on
  fixture `guidedSession`:
  - Headers become «Шаг n из 5».
  - Quiz: after PR1 the tier changes mid-session, so a wrong quiz answer could turn listening into
    choices. Tap the correct option, unless PR1 already did this:
    `app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'quizOption-' AND label == %@", expected)).firstMatch`,
    where `expected` is the side not shown in `quizPrompt`.
  - Listening: dictation "x", as now.
  - Then: wait for «Шаг 4 из 5 · Заполни пропуски», tap `letterTile-o-0`, tap `listeningCheckButton`,
    wait for «Шаг 5 из 5 · Написание`. This proves the correct-answer auto-advance and avoids racing the
    timer.
  - Spelling and the done/day assertions stay unchanged.
  - About 2 more taps.
- `testLearnedCatalogWordIsPractisedInTheQuiz` (fixture `guidedCatalog`): «Шаг 2 из 5 · Викторина».
- Step headers in other classes (critic H1): `StudyPlanFlowTests.swift:72`,
  `StudyProgressFlowTests.swift:105` and `FlashcardsFlowTests.swift:41` assert «Шаг 2 из 4 · Викторина».
  Change them to «Шаг 2 из 5 · Викторина».
- `testSessionAfterThePlanReportsWordsBeyondThePlan` (fixture `offPlanDue`):
  - «Шаг 1/2 из 4».
  - After listening, wait for «Шаг 3 из 4 · Заполни пропуски», tap `letterTile-o-0` and Check.
  - Wait for «Шаг 4 из 4 · Написание», then spelling as now.

**`ListeningFlowTests`** (shard `dictionary`), new
`testFillTheGapsRowWrongAnswerShowsFeedbackAndResult` on the new fixture `lettersPractice`
(critic L3):
1. `lettersModeRow` → `scrollTo` → tap; tab bar hidden.
2. Tap `letterTile-ó-0` → `listeningCheckButton` → `listeningFeedback` label begins with
   «Правильный ответ: kot — кот».
3. `listeningNextButton` → `listeningResultScore` == «0 из 1». Stop here.

About 4 taps. The correct path and auto-advance are covered by the guided test; gap removal is covered
by unit tests (`placing`).

### Build and checks

- `xcodegen generate` (2 new app files + 1 new test file).
- Build with zero warnings. Also run `-warn-long-expression-type-checking=100` on the new files (CI
  compiler).
- `scripts/check-localization.sh <DerivedData>`.
- Unit tests: `RememberUITests` must not run here. Use
  `xcodebuild -scheme RememberUnitTests -parallel-testing-enabled NO … test`, with totals read from the
  xcresult.
- E2E locally, on one iOS 26 simulator only:
  `-scheme RememberE2E -only-testing:RememberUITests/GuidedSessionFlowTests -only-testing:RememberUITests/ListeningFlowTests -only-testing:RememberUITests/StudyPlanFlowTests -only-testing:RememberUITests/StudyProgressFlowTests -only-testing:RememberUITests/FlashcardsFlowTests`.
- `bash .github/scripts/check-e2e-shards.sh .github/workflows/ci.yml RememberUITests` (no new class).
- No DB change, so no `test-db.sh`.

### PR shard labels

The change touches shared code with consumers across screens: `Localizable.xcstrings`, `ListeningPracticeView`/`ListeningQuestion`
(guided and standalone), and `UITestFixtures`. Per AGENTS.md Boundaries, the PR gets **no `e2e:*`
label**, so all shards run. The affected classes span `practice` (GuidedSession, Flashcards), `study`
(StudyPlan, StudyProgress) and `dictionary` (Listening).

### Manual checks

- Screenshots for the pilot gate (mobile-ios-design §1.4): the fill-the-gaps question (in progress,
  wrong, correct) and the Other practice row, each in light, dark and AX5.
- VoiceOver: read gaps and tiles, remove a letter, Check, feedback.
- Reduce Motion: no placement animation.
- Long phrase (for example «przedsiębiorstwo», «dzień dobry») at the default size and AX5: rows wrap and
  nothing clips.
- A German workspace word with ä/ö/ü/ß.
- After a guided session, the practised words' tier badge reflects ±0.5 per letters answer (with PR1).
- VoiceOver in Russian: how a/ą, o/ó and z/ż/ź tiles are pronounced. If twins sound identical, file a
  follow-up for explicit tile labels; this PR does not add them.

## Risks

- **PR1 dependency.** This PR is rebased on PR1, and PR1's API names are only known at implementation.
  Wire to PR1's single recording call and table; do not add a parallel grading path.
- **ListeningPracticeView grows** (three modes plus letters). Mitigated by moving gaps/tiles into
  `LetterTilesAnswer` and all rules into `LetterPuzzle`.
- **"Sharp ear" achievement** counts fill-the-gaps correct answers (D5). This is minor and matches
  spelling.
- **Local Xcode rewrites String Catalogs** (known). Commit only the intended `Localizable.xcstrings`
  changes, avoid `commit -a`, and never stage `InfoPlist.xcstrings`/`Info.plist`/`project.yml` (they
  have pre-existing unrelated changes).
- **Single-letter or very short words** (for example "w", "i") produce a one-gap, three-tile task that is
  nearly trivial. This is accepted.

## Open decisions

None. All design choices are fixed above (Gap rule, D1–D6). Plan-counter questions belong to PR1.
