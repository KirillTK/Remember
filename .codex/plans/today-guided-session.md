# Today guided session: cards sized by load, then reinforcement on the same words

Mode: full. Base: `a3b3622` on `feature/catalog-a1-content` (clean).

Revision 3 includes the user's decisions (see `## Decisions`), the plan-reviewer findings and the
user's "one seamless workout" change (no intermission screen). The revision log is at the end.

## Goal

Rework what the Today hero button ("Start" / "Continue · N" / "Learn more" / "Free practice") opens.
Today it opens a single flashcard session. It will open one **guided session**:

1. **Cards.** A goal-sized batch of flashcards. With "All" selected, today's new words are split
   50/50 between catalog intros (selected topics first) and the user's own words. With a folder
   selected, only that folder's words are used.
2. **Reinforcement** on the same words:
   - Викторина (quiz, choose the translation);
   - Написание (see the translation, type the word);
   - На слух (listen and choose or write).

   These answers are practice only. They never reschedule FSRS, never touch the word and never
   reopen today's plan.
3. **Done.** A summary screen, then back to Today. Tapping the hero again gives the next batch,
   as often as the user wants.

Separately, the flashcard grade buttons lose their next-interval captions ("10 min", "15 min",
"2 d", "8 d").

### Root cause: why "Continue" feels like "everything from the folder at once"

Verified in source. Several causes add up, and (1) and (2) are the most likely ones the user hit:

1. **A selected folder changes the plan's shape.** `TodayView.words` uses `selectedFolderID`. With
   a folder (or a set folder) selected, `includesCatalog` is false, so there are no intros, no
   50/50 split and no topics. When nothing is due, `.review` falls back to free practice: 10
   random words of the folder. This part is intended: with a folder selected, the user wants that
   folder's words (D1).
2. **Reviews are not sized by the load.** `DailyStudyStore.reviewWords(…plannedNewWords:quota:)`
   limits only never-reviewed words. Every due and pending review is always included. Under the
   backlog rule, new words drop to 0 but all reviews stay. A backlog, or a folder full of due
   words, therefore becomes one session of everything due.
3. **Nothing follows the cards.** The session ends on "Practice complete". Quiz and listening are
   separate modes with 10 random words, unrelated to the cards just seen.
4. **Topics.** They are honored only for catalog intros, as an ordering key after level
   (`CatalogPlanner.ordered`). With the A1 catalog complete, selected topics come first within
   A1. This stays as it is (D9).

## Decisions

The user's answers, given 2026-11-30:

- **D1: folder scope.** "50 на 50 в today пусть работает только когда все выбрано — было бы странно выбрать конкретную папку и получать слова не из нее".
  - A selected folder keeps narrowing the hero plan and the session: folder words only, no
    catalog, no 50/50.
  - "All" gives the whole-workspace plan with the catalog 50/50 and topics.
  - The `FolderPicker` stays where it is (top).
  - The batch cap also applies in folder scope.
- **D2: load.** It is applied as a per-session batch. "нажимаешь plan for today — тебе дают например 10 слов — если закончил, можешь нажать ещё раз и дадут новую порцию, и так сколько хочешь".
  - The batch is goal-sized, and repeated taps give the next batch indefinitely. See "Batch
    continuity" below for how the existing paths provide this.
- **D3: VoiceOver next-review text.** Dropped together with the visible captions (recommendation
  accepted).
- **D4: reinforcement answers change nothing on the word.** No FSRS change, and no
  `knowledgeTier`, `consecutiveSoftMisses` or `updatedAt` change. They only add to the daily
  answer totals, achievements (`.answer`) and the review log (`affectsSchedule = false`).
  Recommendation accepted. Superseded 2026-12-10 by knowledge-scoring-service.md D3/D5/D6: reinforcement moves knowledge (and can earn the green credit); plan sets and FSRS stay untouched.
- **D5: practices.** "вариант 1 + ввод вручную слова", i.e. quiz, listening, plus manual typing of
  the word.
  - The order is Викторина → Написание → На слух. The reasoning is in "Reinforcement stages".
- **D6: one seamless workout (revised by the user).** "после окончания карточек ты продолжаешь тренировать эти же слова но на практике — это все как одна тренировка бесшовная".
  - There is no intermission screen and no skip button between stages. After the last card the
    session goes straight into Викторина (or Написание when there is no quiz), with the normal
    stage transition. The step header shows the continuity.
  - Leaving is only via Back. Graded cards and every answer already given stay saved, as today.
  - When no word was graded (every intro was "I already know this"), the session goes straight
    to the done screen.
- **D7: guided starts.** Every Today hero start is guided, including free practice and "Learn
  more" (accepted).
- **D8: design gate.** HTML mockups are waived by the user. Simulator screenshots (light, dark,
  AX) at the pilot gate remain required.
- **D9: topics.** The ordering stays as it is (accepted).

### Batch continuity (D2): verified in source, small change only

The hero already picks the session from the current state. The guided session keeps that and
only adds the review cap.

| State on the hero | Button | Session | Next tap |
|---|---|---|---|
| Plan has remaining words | "Start" / "Start review · N" / "Continue · N" | `.today`: ≤ goal reviews (pending, then most overdue) + the plan's new words (+ intros with "All") | still remaining → the next `.today` batch |
| Plan done, more new words exist (`offersKeepGoing`) | "Learn more" | `.keepGoing`: a goal-sized batch of further new words (own + catalog 50/50 with "All"; folder's own words in folder scope) | `keepGoingBatch` is recomputed each time, so it is repeatable (docs: "repeatable") |
| Nothing left at all | "Free practice" | `.today` with `isFreePractice`: 10 random scope words | always available |

No new hero logic is needed: each state always leads to another batch. The button label keeps
showing the remaining day count ("Continue · 25" can open a batch of 10 reviews + new words),
which matches the user's "дают например 10 слов".

### Reinforcement stages (D5)

The order is **Викторина → Написание → На слух**. The difficulty grows step by step:
- recognition with options (quiz);
- recall plus spelling from a visual prompt (typing);
- recall from sound only (listening).

Typing before listening means the user has written the word once, with its translation in view,
before writing it from audio. Listening also stays last, as the "hardest/fun" closer and the only
stage that needs sound.

**Reuse check.** `ListeningPracticeView`'s `.translation` format already is "see the translation,
type the word": `ListeningQuestion.mode == .translation`, prompt = `word.translation`, answer =
`word.term`, typed, typo-tolerant `KnowledgeAnswer.typed`. So Написание is that same view with
the format forced to typing, and there is no new view.

In guided Listening the format is forced to audio, so it never repeats the typing task:
- tier 0–1: four-choice listening; if fewer than 4 distinct options, dictation;
- tier ≥ 2: dictation.

The tier is never changed by reinforcement (D4), so the format depends only on the flashcard
grade. Superseded 2026-12-10 by knowledge-scoring-service.md D3/D5/D6: reinforcement moves knowledge (and can earn the green credit); plan sets and FSRS stay untouched. The На слух format may change after a quiz answer.

## Constraints (user instructions, verbatim)

> "я хочу переработать во вкладке today функциональность plan for today - continue - оно сейчас переходит в flash cards  пирчем сразу все из папки - когда я бы хотел чтобы во первых шли флеш карты причем относительно твой выбранной загрузки и учитывал бы твои топики 50 на 50  и далее шли бы другие практики чтоб выучить эти самые слова с карточки чтоб закрепить и я думаю что стоит убрать из флешкарточек подпись 10 min, 15 min, 2 days , 8 days - это наоборот сбивает и не нужно"

Plus the decision quotes above. From the launching agent:
- Reuse `QuizView` and `ListeningPracticeView` through a word-set input; no new practice
  screens.
- Not in production: breaking changes are OK, but stored words are never lost.
- Unit tests for new logic, fixture-based E2E, and en + ru for every string; remove dead keys.
- AGENTS.md invariants apply. Logic goes in Services/Stores. FSRS goes only through SRSEngine.
  Due filtering happens in memory. Keep the change minimal.

## Acceptance criteria

- **AC-1** The Today hero button opens one continuous guided session (D6). After the last card
  it moves straight into the first reinforcement stage (Викторина, or Написание without the quiz),
  with the stage transition and no screen or button in between. If no word was graded, it goes to
  the done screen. Back at any point returns to Today; graded cards and given answers stay saved.
- **AC-2** Only the guided Today session (`FlashcardSession.today`) caps reviews: at most `goal`
  reviews (`DailyPlan.newWordGoal(minutes: goalMinutes)`, default 10), pending first, then most
  overdue. The cap applies in folder scope and with "All".
  - The plan's new words, and with "All" the catalog intros (50/50, selected topics first), come
    on top.
  - `.review` (Other practice › Flashcards), `.hardWords`, `.set` and `.keepGoing` are not
    capped.
- **AC-3** Scope as before (D1):
  - With "All": the whole-workspace plan with catalog intros and 50/50.
  - With a folder: only that folder's words, no catalog.
  - The `FolderPicker` stays at the top, and the hero counts use the same scope as the session.
- **AC-4** Repeated hero taps keep giving batches as in "Batch continuity". No dead end, except
  for an empty dictionary with no catalog (the button is disabled as before).
- **AC-5** The reinforcement words are the distinct words graded in the cards stage, at most 10.
  Words marked "I already know this" are excluded. They are ranked as follows:
  1. words new in this session first;
  2. then by the worst grade in the session (Again < Hard < Good < Easy);
  3. then in first-graded order.
- **AC-6** Stages after the cards: Викторина (when the pool is ≥ 4), Написание and На слух, one
  question per reinforcement word each.
  - The quiz decision is made when the cards end, from the scope words plus the resolved graded
    IDs.
  - A step header «Шаг 2 из 4 · Викторина» shows on the cards and on each reinforcement stage.
    Its total is 4, or 3 without the quiz. While the cards run it is an estimate, recomputed at
    the transition.
- **AC-7** Written answers in Написание and На слух are typo-tolerant, as in listening. No
  reinforcement answer changes the word in any way: no schedule, `lapseCount`, tier, soft misses
  or `updatedAt`.
  - Today's completed/pending/introduced/dueTodayAnswered sets and the hero counts are untouched.
  - Answers count only in answer totals, achievements (`.answer`) and the review log
    (`affectsSchedule = false`).
- **AC-8** The done screen (`guidedDone`) shows:
  - "Words reviewed: N";
  - "Quiz: X of Y" (if the quiz ran);
  - "Spelling: X of Y";
  - "Listening: X of Y";
  - "Back to Today" (`backToPracticeButton`).
- **AC-9** Grade buttons show only the grade title. There is no caption and no VoiceOver value.
  - `ScheduleDelay` and `SRSEngine.preview` are deleted.
  - The keys `%lld d`, `Next review in %lld minutes` and `Next review in %lld days` are removed.
  - `%lld min` stays (AccountView uses it).
- **AC-10** "Other practice" (Flashcards, Quiz, Listening), hard words and set sessions behave as
  before.
- **AC-11** If the last card was answered "I already know this", its Undo banner stays usable:
  the session moves to the next stage only after the banner has gone (timed out, swiped away or
  replaced). Tapping Undo brings the card back and the cards stage continues.
- **AC-12** No SwiftData schema change. Reinforcement never writes a `Word`.

## Design spec

The gate is waived (D8): there is no mockup round. This single direction uses only existing
components and tokens. Simulator screenshots (light, dark, AX) at the pilot are still required
before rollout, and `DESIGN.md` is updated in the same change.

**Flow:** Today hero CTA → *Cards* → *Викторина* → *Написание* → *На слух* → *Done* → Today. It
is one workout: each stage is the existing screen in guided mode under one persistent step header,
and stages follow each other directly with no screen in between (D6). Back leaves the whole
session at any point; answers already given stay saved.

- **Step header** (cards and the three reinforcement stages; hidden on the done screen). It is
  the continuity cue: the capsules fill and the kicker changes as each stage begins. It is a `.safeAreaInset(edge: .top)` on `appBackground`, with horizontal padding
  `AppSpacing.l` and vertical padding `AppSpacing.xs`, `VStack(alignment: .leading, spacing: xs)`.
  - `StepCapsules(step:total:)`: 4 pt capsules, `appAccentStrong` up to the current step and
    `appSecondarySurface` after it, hidden from accessibility. It is extracted from
    `WorkspaceWizardView.header`.
  - A kicker built from `let text = "\(String(localized: "Step \(n) of \(total)")) · \(stageName)"`,
    shown with `Text(verbatim: text)`, `.footnote.bold`, `.textCase(.uppercase)`, tracking 0.6,
    `subtleText`.
  - Stage names: "Flashcards" «Карточки», "Quiz" «Викторина», "Spelling" «Написание» (new),
    "Listening" «На слух».
  - One accessibility element with an explicit `.accessibilityLabel(text)` (not uppercased) and
    id `guidedStepHeader`.
- **Stage change.** The header is outside the transition, so it stays in place while the stage
  content changes:
  - the capsules animate to the new step with `.snappy(duration: 0.3)`;
  - the content uses the same transition as the next flashcard:
    `.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity)`,
    `.snappy(duration: 0.3)`, and `.opacity` with no movement under Reduce Motion;
  - VoiceOver hears the new stage through
    `AccessibilityNotification.Announcement(headerText).post()` on the stage change;
  - the navigation title follows the stage ("Flashcards" / "Quiz" / "Spelling" / "Listening").
- **Guided Викторина / Написание / На слух.** These are the existing screens without per-mode
  result screens or "Try again". The quiz's last auto-advance, and "To results" in the other two,
  go to the next stage.
  - Написание uses the listening screen's typing layout (prompt card with the translation, text
    field, "Check", feedback, "Next question"), with the navigation title "Spelling" and no
    replay button.
  - New identifiers: `listeningCheckButton`, `listeningNextButton` and `listeningOption-<n>`.
- **Waiting for the undo banner.** When the cards end with the banner up, a centred
  `ProgressView()` shows above the banner. The session moves on when the banner goes away, and
  Undo brings the card back.
- **Done** (`guidedDone`). Same layout as the flashcards completed view:
  - `flag.checkered` tile.
  - "Practice complete" (`.isHeader`).
  - "Words reviewed: N".
  - Capsules "Quiz: X of Y" (`checklist`, only if the quiz ran), "Spelling: X of Y" (`pencil`)
    and "Listening: X of Y" (`ear`), in a `ViewThatFits` HStack/VStack, stacked at AX.
  - Primary "Back to Today" (`backToPracticeButton`).
- **Grade buttons.** One line, `.body.semibold`, min height 50. Colours, grid and AX column are
  unchanged.
- **Today.** No layout change. Only the hero hint changes when words remain.
- **Motion.** See "Stage change"; every animation has its Reduce Motion branch. No new haptics.
- **Accessibility.**
  - The header is one element.
  - The titles are `.isHeader`.
  - Every control is ≥ 44 pt.
  - Rows stack at AX.
  - Capsules are paired with text, so state is never shown by colour alone.

### Copy (en → ru)

| en (key) | ru |
|---|---|
| Spelling | Написание |
| Quiz: %lld of %lld | Викторина: %1$lld из %2$lld |
| Spelling: %lld of %lld | Написание: %1$lld из %2$lld |
| Listening: %lld of %lld | На слух: %1$lld из %2$lld |
| Flashcards, then a quiz, spelling and listening with the same words | Карточки, потом викторина, написание и «На слух» с теми же словами |

Reused keys:
- "Step %lld of %lld" (Шаг %1$lld из %2$lld), "Flashcards", "Quiz", "Listening";
- "Words reviewed: %lld", "Practice complete", "Back to Today", "Plan for today";
- "To results", "Next question", "Check";
- "Enter the translation into Polish" (the typing prompt, see Risks).

Removed keys: `%lld d`, `Next review in %lld minutes`, `Next review in %lld days`,
`Open flashcards for review`.

## Changes by file

### Services

**`MojSlownik/Services/Practice/FlashcardSession.swift`**: add `case today`, documented as
"Today's plan in the guided session: like `.review`, reviews capped by the daily load".
`replacementSet` stays nil for it.

**`MojSlownik/Services/Practice/GuidedSession.swift`** (new, pure; `Foundation` + `SwiftData`):
```swift
enum GuidedSession {
    static let reinforcementLimit = 10
    enum Stage: Equatable { case cards, quiz, typing, listening, done }
    struct CardResult: Equatable { let wordID: PersistentIdentifier; let grade: ReviewGrade; let wasNew: Bool }
    /// Distinct graded words. wasNew = any result new; rank grade = the WORST grade in the session.
    /// Order: new first, then worst grade ascending (ReviewGrade.allCases index), then first-graded order.
    static func reinforcementWords(_ results: [CardResult], limit: Int = reinforcementLimit) -> [PersistentIdentifier]
    /// Distinct scope-word ids plus graded ids (Array dedupe; catalog words created during the cards
    /// may be missing from the @Query snapshot).
    static func quizPoolCount(scopeWordIDs: [PersistentIdentifier], gradedIDs: [PersistentIdentifier]) -> Int
    static func isQuizAvailable(poolCount: Int) -> Bool                       // >= 4
    static func estimatedQuizAvailable(scopeWordCount: Int, plannedIntros: Int) -> Bool
    /// The cards stage may hand over: started, no card left, no undo banner, not handed over yet.
    static func canFinishCards(sessionStarted: Bool, hasCurrentCard: Bool,
                               isUndoBannerVisible: Bool, didFinish: Bool) -> Bool
    /// No words -> [.done]; else [.quiz (if available), .typing, .listening, .done]. No intermission (D6).
    static func stagesAfterCards(wordCount: Int, quizAvailable: Bool) -> [Stage]
    /// Header steps: [.cards, .quiz?, .typing, .listening]; step = index + 1.
    static func steps(quizAvailable: Bool) -> [Stage]
}
/// A guided run handed to QuizView / ListeningPracticeView.
struct PracticeRun {
    enum Format: Equatable { case typing, audio }   // ignored by QuizView
    let wordIDs: [PersistentIdentifier]
    let format: Format
    let finish: (_ correct: Int, _ total: Int) -> Void
}
```
Use `Array.contains` / `firstIndex` for IDs, never `Set` (see the architecture.md note on
PersistentIdentifier hashing).

**`MojSlownik/Services/Practice/QuizQuestion.swift`** (new, moved from `Views/Practice/QuizView.swift`
unchanged; reviewer finding 4):
- Add `static func generate(questions: [Word], pool: [Word], count: Int) -> [QuizQuestion]`. It
  needs `pool.count >= 4` and builds one question per word of `questions.prefix(count)` in order,
  with distractors from `pool` excluding the word.
- `generate(from:count:)` becomes `generate(questions: words.shuffled(), pool: words, count:)`.

**`MojSlownik/Services/Practice/ListeningQuestion.swift`**:
- Add `enum ListeningFormat { case adaptive, typing, audio }`.
- `question(for:among:format: = .adaptive)`:
  - `.adaptive` keeps today's tier rule.
  - `.typing` is always `.translation`.
  - `.audio`: tier 0–1 → `.choices` (falls back to `.dictation`, not `.translation`, when there
    are fewer than 4 options); tier ≥ 2 → `.dictation`.
- `generate(questions:pool:count:format:)` maps in order. `generate(from:count:)` delegates with
  `words.shuffled()` and `.adaptive`.

**`MojSlownik/Services/Practice/DailyPlan.swift`**:
- `sessionReviewLimit(goalMinutes:)` = `newWordGoal(minutes:) ?? defaultMinutes`.
- `reviewBatch(_ reviews: [Word], pendingIDs: [PersistentIdentifier], limit: Int) -> [Word]`:
  pending first (input order), then `dueDate` ascending, tie-break `oldestFirst`, then
  `prefix(max(0, limit))`.

**`MojSlownik/Services/Practice/SRSEngine.swift`** (reviewer finding 2): delete `ScheduleDelay`, its
extension and `SRSEngine.preview`. The grade buttons were their only production users.

### Stores

**`MojSlownik/Stores/DailyStudyStore.swift`**:
- `reviewWords(for:plannedNewWords:quota:reviewLimit: Int? = nil, now:)`. In the plan path,
  `rest` → `DailyPlan.reviewBatch(rest, pendingIDs:, limit:)` when `reviewLimit != nil`. Every
  existing caller passes nil, so `progress`, `planSplit`, `offersKeepGoing`, `setAction` and the
  hero counts are unchanged.
- `sessionPlan`: `.review, .today, .keepGoing` share a branch. The non-keep-going path passes
  `reviewLimit: session == .today ? DailyPlan.sessionReviewLimit(goalMinutes:) : nil`. This also
  applies in folder scope (`includesCatalog == false`). Free practice is detected as before.
- `recordPracticeAnswer(word:answer:context:mode:affectsPlan: Bool = true, now:)`. When
  `affectsPlan == false` (D4): Superseded 2026-12-10 by knowledge-scoring-service.md D3/D5/D6: reinforcement moves knowledge (and can earn the green credit); plan sets and FSRS stay untouched.
  - no `KnowledgeProgressService.apply`, no `practiceGrade`, no word field or `updatedAt` change;
  - insert only the log entry (`SRSEngine.observation`, `wouldBeGrade`, `affectsSchedule: false`);
  - build the activity with a private `answerOnlyActivity(wordID:isCorrect:now:)`, which copies
    today's activity (or starts a new day) and appends only a `DailyActivityAnswer`;
  - save; on failure discard the entry and rethrow, leaving the activity unchanged;
  - `logAnswer` and `changeSignal?.notify()` as for other answers;
  - return an `Assessment` from `KnowledgeProgressService.isCorrect`/similarity with the
    unchanged tier (`tierChanged: false`).

### Views

**`MojSlownik/Views/Components/StepCapsules.swift`** (new): extracted from
`WorkspaceWizardView.header`, which then uses it.

**`MojSlownik/Views/Practice/TodaySessionView.swift`** (new):
`struct TodaySessionView: View { let folderID: UUID?; let session: FlashcardSession }`.
- `scopeWords = FolderStore.words(WorkspaceScope.words(storedAllWords, …), in: folderID, memberships:)`.
- State:
  - `stage`
  - `results`
  - `reinforcement`
  - `remaining: [Stage]`
  - `quizAvailable`
  - `quizScore`, `typingScore`, `listeningScore` (each `(Int, Int)?`)
- `.cards`:
  `FlashcardsView(folderID: folderID, session: session, onStart: { quizAvailable = estimatedQuizAvailable(scopeWordCount: scopeWords.count, plannedIntros: $0) }, onFinish: { … })`.
  `onFinish`:
  1. `reinforcement = reinforcementWords(results)`
  2. `quizAvailable = isQuizAvailable(poolCount: quizPoolCount(scopeWordIDs: scopeWords.map(\.persistentModelID), gradedIDs: results.map(\.wordID)))`
  3. `remaining = stagesAfterCards(...)`
  4. advance directly to `remaining.first` (no intermission) inside `withAnimation` (none under
     Reduce Motion), and post the header announcement.
- `.quiz`: `QuizView(run: PracticeRun(wordIDs: reinforcement, format: .audio /* ignored */, finish: { quizScore = ($0, $1); advance() }))`.
- `.typing`: `ListeningPracticeView(run: PracticeRun(wordIDs: reinforcement, format: .typing, finish: { typingScore = …; advance() }))`.
- `.listening`: `ListeningPracticeView(run: …format: .audio…)`.
- `.id(stage)` on the stage content, so the two `ListeningPracticeView` instances never share
  `@State`.
- The step header sits in `.safeAreaInset(edge: .top)` outside the `.id(stage)` content, so it
  persists across stages.
- The done subview follows the spec; "Back to Today" calls `dismiss()`. A capsule with total 0
  is hidden. "Words reviewed: N" (done screen only) = distinct graded word IDs in `results`.

**`MojSlownik/Views/Practice/FlashcardsView.swift`**:
- Add:
  - `var onStart: ((_ plannedIntros: Int) -> Void)? = nil`, called once at the end of
    `startSession` with `plan.intros.count`.
  - `var onFinish: (([GuidedSession.CardResult]) -> Void)? = nil`.
  - `@State private var results`.
  - `@State private var didFinish = false`.
- `navigationTitle`: `.review, .today, .keepGoing` → "Flashcards".
- `apply`: capture `wasNew = DailyPlan.isNew(word)` before `dailyStudy.review`, and append a
  `CardResult` after success.
- In `body`, the `else if sessionStarted` branch with `onFinish != nil`: show `ProgressView()`
  and call `finishIfReady()` from `.onAppear` and from
  `.onChange(of: undoController?.bannerEntry?.id)`. `finishIfReady()`:
  - evaluates `GuidedSession.canFinishCards(sessionStarted:hasCurrentCard: queue.resolveCurrent(using: resolveWord) != nil, isUndoBannerVisible: undoController?.bannerEntry != nil, didFinish:)`;
  - when true, sets `didFinish = true` and calls `onFinish(results)`.
  - Without `onFinish`, `completedView` is used as before.
- `gradeButtons`: drop `preview`, the caption `Text` and `.accessibilityValue`. The label is
  `Text(grade.title).font(.body.weight(.semibold))`; everything else is unchanged.

**`MojSlownik/Views/Practice/QuizView.swift`**:
- `QuizQuestion` moves out of this file.
- Add `var run: PracticeRun? = nil` and a `resolveWord(_:)` like `FlashcardsView`'s. Use
  `resolveWord` in `select` and for the badge.
- `startQuiz` with a run:
  - `asked = run.wordIDs.compactMap(resolveWord)`;
  - `pool = scope words (folder-filtered allWords) + asked`, Array dedupe;
  - `questions = generate(questions: asked, pool:, count: asked.count)`;
  - empty → `run.finish(0, 0)`.
  - The scope comes from the existing `folderID` (TodaySessionView passes `folderID`).
- `select` with a run: `affectsPlan: false`, and only
  `achievements.record(.answer(mode: .quiz, isCorrect:))`.
- `.onChange(of: currentIndex)`: with a run, once `currentIndex >= questions.count`, call
  `run.finish(score, questions.count)`. Show `ProgressView()` instead of `resultView`.

**`MojSlownik/Views/Practice/ListeningPracticeView.swift`**: the same pattern.
- `run`, `resolveWord`, the pool merge, and
  `ListeningQuestion.generate(questions:pool:count:format:)` with `.typing` or `.audio` from
  `run.format`.
- `affectsPlan: false`. Achievements `.answer(mode: .listening, …)`, also for typing, which is
  recorded with `mode: .listening` because `PracticeMode` is unchanged.
- `navigationTitle`: "Spelling" for `run?.format == .typing`, else "Listening".
- `advanceToNextQuestion` past the last question with a run calls `run.finish(score, count)`.
- Identifiers:
  - `listeningCheckButton`;
  - `listeningNextButton`;
  - `listeningOption-\(offset)` (`ForEach(Array(question.options.enumerated()), id: \.element)`).

**`MojSlownik/Views/Today/TodayView.swift`** (D1: no scope or layout change):
- `practiceButton` destination:
  `TodaySessionView(folderID: selectedFolderID, session: keepGoing ? .keepGoing : .today)`.
- The hint for `remaining > 0` becomes "Flashcards, then a quiz, spelling and listening with the
  same words".

### Resources, docs, CI

- **`MojSlownik/Localizable.xcstrings`**: add and remove keys per the Copy section.
- **`DESIGN.md`**:
  - Rating buttons: one line, no caption, no VoiceOver value.
  - Today hero: the CTA opens the guided session.
  - New rows: guided step header (persistent across stages, the stage-change transition),
    guided done.
  - `StepCapsules`.
- **`docs/architecture.md`**:
  - Practice: guided session, `affectsPlan: false`, Написание = the forced typing format,
    guided listening = the audio format.
  - Study plan goal: the `.today` review cap and batch continuity.
  - Word catalog › Session: `.today`.
  - Source layout: `QuizQuestion` now lives in Services/Practice.
- **`.github/workflows/ci.yml`** (reviewer finding 3):
  - add `-only-testing:MojSlownikUITests/GuidedSessionFlowTests` to the `practice` shard;
  - add `-skip-testing:MojSlownikUITests/GuidedSessionFlowTests` to `dictionary`;
  - run `bash .github/scripts/check-e2e-shards.sh .github/workflows/ci.yml MojSlownikUITests`.

### Test support

- **`MojSlownik/Services/UITestSupport/UITestFixtures.swift`**, two new cases in `// l10n:data`
  regions:
  - `guidedSession`: pl ← ru, `dailyMinutes = 5`. Contents:
    - `fresh(word("кот", "kot", .translation))`;
    - learned `дом/dom`, `вода/woda`, `хлеб/chleb` (helper defaults: interval 30, due +30 d).

    The plan is 1 own new word and the quiz pool is 4.
  - `guidedCatalog` (for `UITEST_CATALOG=sample`): pl ← ru, `dailyMinutes = 5`. Contents:
    - active learned own words `dom`, `chleb`, `kot`, which block house/bread/cat by term;
    - soft-deleted words (`deletedAt = now − 1 d`) carrying `catalogEntryID` `mother.noun`,
      `train.noun` and `apple.noun`.

    Only `water.noun` (woda) is available, so the plan is exactly 1 intro and "Known" has no
    replacement. The pool is 3 before the cards and 4 after "Learn".
- Add both cases to the `Fixture` enum in `MojSlownikUITests/E2ETestCase.swift`.

## Reuse

- `sessionPlan` / `todayPlan` / `splitNewWords` / `keepGoingBatch` / `offersKeepGoing` /
  `CatalogStore.nextEntries` (50/50, topics and batch continuity unchanged).
- `FlashcardsView`, `FlashcardQueue`, `CatalogIntroCard`, `CatalogUndoController.bannerEntry`.
- `QuizView`, `ListeningPracticeView` (its existing `.translation` typing format is the
  Написание stage), `QuizQuestion`, `ListeningQuestion`.
- The `recordPracticeAnswer` save/discard path, `SRSEngine.observation` / `wouldBeGrade`.
- `SessionProgress`, `PrimaryButtonStyle`, `cardStyle`, tokens, the wizard capsules, and the
  existing keys.

## Data compatibility

- No SwiftData model change and no migration.
- `DailyActivity` is unchanged. Reinforcement only appends to the optional `answers`.
- `ReviewLogEntry` rows with `affectsSchedule = false` already exist and sync as before.
- Reinforcement never writes a `Word`. Words change only through the existing flashcard grade
  and the catalog Learn/Known paths. Nothing is deleted.
- `dailyMinutes` and `catalogTopicIDs` are read as before; nil minutes uses the 10-minute
  default.

## Verification

### Unit tests (MojSlownikTests)

- **`GuidedSessionTests.swift`** (new):
  - new words first;
  - worst grade wins (Again→Good ranks before a single Hard);
  - wasNew is OR-ed;
  - limit 10;
  - empty results give `[]`;
  - `quizPoolCount`: missing graded ID added, duplicates not counted, 3 + 1 → 4;
  - `isQuizAvailable` at 3 and 4; `estimatedQuizAvailable`;
  - `canFinishCards` (reviewer finding 5): true only with started, no current card, no banner and
    not yet finished; each of the four inputs flipped gives false;
  - `stagesAfterCards`: 0 words → `[.done]`; with the quiz `[.quiz, .typing, .listening, .done]`;
    without the quiz `[.typing, .listening, .done]`; never contains an intermission;
  - `steps`: 4 or 3, with numbering.
- **`DailyPlanTests`**:
  - `reviewBatch`: pending first, most overdue, `createdAt` tie-break, limit 0, limit above the
    count;
  - `sessionReviewLimit` for nil, 5 and an unknown value.
- **`SessionPlanTests`**:
  - `.today` caps reviews at the goal and keeps planned new words and intros; pending reviews
    survive;
  - `.today` in folder scope is capped too and has no intros;
  - `.review` on the same data stays uncapped;
  - `.keepGoing`, `.hardWords` and `.set` are uncapped;
  - free practice for `.today` matches `.review`;
  - `progress` counts every due review;
  - `FlashcardSession.today.replacementSet == nil`.
- **`DailyStudyStoreTests`**, `affectsPlan: false`:
  - a wrong answer on a word completed today keeps it completed and not pending;
  - a due word's schedule and `lapseCount` are unchanged;
  - `knowledgeTier`, `consecutiveSoftMisses` and `updatedAt` are unchanged for correct, wrong
    and typed soft-miss answers;
  - `answerTotals` grows;
  - the entry has `affectsSchedule == false`;
  - `introducedIDs` and `dueTodayAnsweredIDs` are unchanged;
  - a failed save leaves no entry and an unchanged activity.
- **`FolderTrainingTests`** (quiz):
  - `generate(questions:pool:count:)` makes one question per word in order, with distractors from
    the pool and never the word itself;
  - a pool below 4 gives no quiz.
- **`ListeningQuestionTests`**:
  - `.typing` is always `.translation` at every tier;
  - `.audio`: tier 0–1 → `.choices`, falling back to `.dictation` with fewer than 4 options;
    tier ≥ 2 → `.dictation`, never `.translation`;
  - `.adaptive` is unchanged;
  - `generate(questions:pool:count:format:)` keeps the order.
- **`SRSEngineTests`** (reviewer finding 2):
  - Delete the `ScheduleDelay` caption test (~214–218) and the `preview` assertions.
  - Re-pin the learning steps through `SRSEngine.transition(grade, from: SRSState(word:), now:)`:
    - for a learning review: Again `.after.intervalDays == 0` with
      `dueDate == now + 600 s`; Hard / Good / Easy `intervalDays` 2 / 3 / 4;
    - for a new word: Again 10 min, Hard 15 min (`intervalDays == 0`,
      `dueDate == now + 900 s`), Good 2 d, Easy 8 d.
  - `testPreviewEqualsApplyAndDoesNotMutate` becomes `testTransitionEqualsApplyAndDoesNotMutate`
    (`transition(...).after` equals the state after `apply`; the input word is unchanged).
- **`UITestSupportTests`**: pin `guidedSession` and `guidedCatalog`.
  - `guidedSession` seed: goal 5, 4 active words, 1 never-reviewed, nothing due;
    `sessionPlan(.today)` gives exactly kot.
  - `guidedCatalog` with the sample catalog: 3 active words and 3 tombstones; `todayPlan` intros
    == [water.noun]; `catalogHasMoreBeyondPlan == false`.

### E2E (MojSlownikE2E, `xcuitest-e2e`, fixtures only)

**`GuidedSessionFlowTests`** (practice shard):

`testCardsThenQuizSpellingAndListeningKeepTodayDone` (`.guidedSession`):
1. Start, flip, tap Good.
2. With no tap in between, `waitForLabel(guidedStepHeader, equals: "Шаг 2 из 4 · Викторина")` and
   assert `quizPrompt` ∈ {kot, кот}.
3. Tap `quizOption-0`.
4. Assert «Шаг 3 из 4 · Написание». Type "kot" in `listeningAnswer`, tap
   `listeningCheckButton`, then `listeningNextButton`.
5. Assert «Шаг 4 из 4 · На слух»: the tier stays 2, so this is dictation and `listeningAnswer`
   exists. Type "x", tap Check, then Next.
6. Assert `guidedDone`, tap `backToPracticeButton`.
7. Assert `todayProgress` "1 из 1. Осталось: 0" and `todayStatus` "Выполнен".

That is ~11 taps. Typing is covered here rather than in a new test, to keep the step budget. The
doc comment justifies the runtime above 30 s.

`testLearnedCatalogWordIsPractisedInTheQuiz`
(`launch(.guidedCatalog, catalog: .sample)`):
1. Start, `waitForIntro("woda")`, tap Learn.
2. Flip the recall card, tap Good.
3. Assert «Шаг 2 из 4 · Викторина» (pool 3 → 4 decided at the transition) and `quizPrompt` ∈
   {woda, вода}. This covers the `@Query` lag.

The test stops there. It does not use `.catalogStart`: that fixture plans 5 intros with Known
replacements, which would cost 10+ taps.

Updated:
- **`CatalogFlowTests`**: add `testIKnowItOnTheLastCardStaysUndoable`
  (`.guidedCatalog`, `undoSeconds: catalogUndoSeconds`):
  1. Start, `waitForIntro("woda")`, tap Known.
  2. Assert the banner exists and that neither `quizPrompt` nor `guidedDone` exists (the session
     did not move on while the banner is up).
  3. Tap Undo, then `waitForIntro("woda")`.

  This is a sibling of the mid-session undo test, one behaviour per test.
- **`FlashcardsFlowTests.testGoodRatingClearsDueWords`**: after the 2 cards, assert
  `guidedStepHeader` «Шаг 2 из 4 · Викторина» (the pool of 5 words allows the quiz). Then
  `goBack()` and keep the Today asserts: the graded cards are saved. Drop the
  "Повторено слов: 2" assert, which now exists only on the done screen.
- **`StudyPlanFlowTests.testDailyPlanGoalAndKeepGoing`**: replace `flashcardsCompleted` /
  `backToPracticeButton` with waiting for `guidedStepHeader` («Шаг 2 из 4 · Викторина»), then
  `goBack()`. The "Учить ещё" →
  "0 из 1" step already covers the next batch.
- **`StudyProgressFlowTests`**: the scope is unchanged (D1), so `selectFolder("Урок 2")` stays.
  - Delete `testNewWordCaptionsFollowFSRSSteps`; `SRSEngineTests` re-pins the steps.
  - Rename `testHardWordsSessionShowsPillAndCaptions` → `…ShowsPillWithoutCaptions`. After the
    flip, assert `gradeButton-again` is hittable and its value is empty.
  - `testHardOnNewWordsKeepsTodayCompleted`: replace the caption waits with
    `waitForHittable(hard)`. The session is still 4 folder words (the cap of 10 is not reached).
    Replace `flashcardsCompleted`/`backToPracticeButton` with waiting for `guidedStepHeader`
    («Шаг 2 из 4 · Викторина»; the folder has 4 words, so the pool allows the quiz), then
    `goBack()`. Keep "4 из 4. Осталось: 0".

**D1 fallout check (reviewer finding 1 is moot):**
- The picker does not move, and the hero scope logic is unchanged.
- `TodayFlowTests`, `CatalogFlowTests` (existing tests), `QuizFlowTests` and
  `testCorrectQuizAnswerMovesNewWordToLearning` are unaffected.
- The only changes in existing tests come from the quiz stage replacing "Practice complete" (the
  test leaves with Back) and from the caption removal (listed above).

Local run, one simulator:
`-only-testing:MojSlownikUITests/GuidedSessionFlowTests -only-testing:MojSlownikUITests/CatalogFlowTests -only-testing:MojSlownikUITests/FlashcardsFlowTests -only-testing:MojSlownikUITests/StudyPlanFlowTests -only-testing:MojSlownikUITests/StudyProgressFlowTests -only-testing:MojSlownikUITests/TodayFlowTests`.

### Build and checks

- `xcodegen generate` (new and moved files).
- Zero-warning build with `-onlyUsePackageVersionsFromResolvedFile`.
- Unit tests via `MojSlownikUnitTests`.
- `scripts/check-localization.sh <DerivedData>`: no missing keys, no dead keys.
- `check-e2e-shards.sh`.
- Restore `InfoPlist.xcstrings` if Xcode rewrote it.

### Manual checks (pilot screenshots, required by D8)

- The cards → Викторина transition (with Reduce Motion on and off), the guided quiz with its
  header, Написание, and the done screen, in light, dark and AX5.
- Grade buttons at AX.
- VoiceOver on the header and the grade buttons.
- On a device: listening TTS in a guided run.

## Risks

- **`@Query` lag.** Catalog words created during the cards may be missing from `allWords`. This
  is covered by `resolveWord` plus the pool merge, and pinned by the catalog E2E.
- **Header total.** The estimate can change at the transition (for example when an intro is
  replaced via Known). It is informational, and it is recomputed.
- **Banner wait.** Up to 4 s (10 s with VoiceOver) after a last-card Known; a swipe-down
  dismisses it sooner.
- **Hard-coded "Polish" in prompts.** "Enter the translation into Polish" (and the other
  listening prompts) are hard-coded to Polish. German and English workspaces show "Polish" in
  Написание and На слух. This is pre-existing in the listening mode and out of scope here, but
  more visible now. Recommend a follow-up that uses `workspaces.pair.term.names` as Add Word
  does.
- **Folder quiz pool.** In folder scope the pool is the folder words plus the graded words, so a
  small folder skips the quiz (3 steps). This is intended.
- **E2E runtime.** The guided E2E is ~11 taps, plus two short new tests and one extra tap in 4
  existing tests. Check the balance of the practice and study shards in the CI logs.

## Open decisions

None blocking. All of D1–D9 are answered under `## Decisions`. Follow-up suggestion (not in
scope): pair-aware listening/typing prompt copy (see Risks).

## Final review notes (apply during implementation)

- ci.yml: update the shard-balance comment (lines ~218-224) to list GuidedSessionFlowTests in
  `practice`; check the class runtime (~12 taps; justify >30 s in its doc comment).
- TodayView: the accessibility hint key "Open flashcards for review" is replaced by
  "Flashcards, then a quiz, spelling and listening with the same words" (en+ru); the old key
  must not stay in use or in the catalog.
- "Words reviewed: N" (done screen only; there is no intermission since revision 3) = number of
  distinct words graded in the cards stage, uncapped (not total grades). Reinforcement uses at
  most 10 of them (AC-5).

## Revision log

- **Revision 1** (critic findings 1–8):
  - the quiz decision is made at the end of the cards from the pool;
  - `.today` session;
  - «Викторина» / «На слух» copy;
  - reinforcement leaves the tier alone;
  - catalog E2E on the `guidedCatalog` fixture;
  - worst-grade ranking;
  - finishing waits for the undo banner;
  - D8 requirements spelled out.
- **Revision 2** (user decisions + plan review):
  - D1: the folder keeps narrowing the plan. The picker move and the whole-workspace hero are
    dropped. `TodaySessionView` takes `folderID`. The batch cap applies in folder scope too. The
    StudyProgress E2E keeps `selectFolder`, and no other E2E fallout was found.
  - D2: per-session batch. The batch continuity table verifies that `.today` → `.keepGoing`
    ("Learn more", recomputed each time) → free practice always gives a next batch; no new hero
    logic.
  - D5: added the Написание stage by reusing `ListeningPracticeView`'s existing `.translation`
    typing format (`ListeningFormat.typing`). Guided listening is forced to audio
    (`.audio`: choices/dictation) so it never repeats typing. The order is quiz → typing →
    listening (justified). Steps are now 4 (3 without the quiz). Copy, unit tests and E2E are
    updated, with typing covered inside the existing guided E2E.
  - D8: mockups waived; pilot screenshots kept. D3, D4, D6, D7 and D9 are recorded as accepted.
  - Reviewer 2: `ScheduleDelay` and `SRSEngine.preview` are deleted, and the steps are re-pinned
    via `SRSEngine.transition`.
  - Reviewer 3: `GuidedSessionFlowTests` goes to the `practice` shard, with the dictionary skip
    and `check-e2e-shards.sh`.
  - Reviewer 4: `QuizQuestion` moves to `Services/Practice/QuizQuestion.swift`.
  - Reviewer 5: pure `GuidedSession.canFinishCards`, with a unit test.
  - Reviewer 1 is moot because the picker no longer moves.
- **Revision 3** (user: one seamless workout):
  - The intermission is removed (`guidedIntermission`, "Cards done", "Practice these words",
    "Finish for today", both "Now practice…" lines; their keys are no longer added).
    `Stage.intermission` is gone.
  - After the last card the session moves straight into Викторина (or Написание without the
    quiz) with the next-card transition. The persistent step header and a VoiceOver announcement
    carry the continuity.
  - D6 is revised: no skip between stages; leave via Back only. No graded word → straight to done.
  - AC-11 is reworded in plain terms. "Words reviewed: N" stays on the done screen only.
  - E2E has fewer taps: the guided tests lose the reinforce tap, and the existing tests leave via
    `goBack()` from the quiz instead of tapping "Finish for today".

## Approval

- 2026-11-30: approved by user (revision 3).
