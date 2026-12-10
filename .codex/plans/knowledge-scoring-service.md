# Knowledge scoring: one coefficient table for every answer (PR1)

Base: `de32ae6`. Mode: full. Follow-up: PR2 `.codex/plans/letter-tiles-practice.md` adds the
letters step as one enum case plus one coefficient row (see "PR2 hook").

## Goal

Every answer in every exercise moves the word's knowledge ring (tier 0–3), and how much it moves
is decided in one place: `KnowledgeProgressService`, from one constants table per practice kind,
in quarter-tier units on the existing `gameTierQuarters` / `gameTierBase` accumulator. Quiz,
listening, typing and the Today guided-session reinforcement all go through the same code path;
games keep ±0.25 per step through the same accumulator; flashcards keep their grade rule.

## Constraints (user instructions, verbatim)

> "One service so there is no divergence like now, and so any new practice with its own
> coefficients is easy to integrate later. Put the coefficients into constants and reuse them
> everywhere." Any answer in any exercise must change the word's knowledge ("это же основа").

From the launching agent: prefer the smallest solution (no abstraction nobody asked for; reuse
existing storage); AGENTS.md invariants win; scheduling only via SRSEngine/FSRSScheduler; games
never touch FSRS; never lose words (SwiftData fields optional/defaulted, no remove without
migration). Pre-existing uncommitted files (feedback-todo.md, Info.plist, InfoPlist.xcstrings,
project.yml, supabase/tests/feedback.sql, the two `20261210…` migrations, letter-tiles plan files)
are not part of this PR and must not be staged.

## Decisions (binding)

- **D1 One place.** `KnowledgeProgressService` alone computes how an answer moves the ring.
  Coefficients are constants in one table per practice kind, in **quarters** (`Int`, 4 = one
  tier), so "multiple of 0.25" holds by type. Movement reuses `Word.gameTierQuarters` /
  `gameTierBase`; **no new persisted field**, no migration.
- **D2 Coefficients** ("similarity" = `KnowledgeProgressService.similarity`; correct for typed =
  similarity 1 as today; near miss = wrong with similarity **strictly > 0.5**):

  | Practice (`PracticeExercise`) | Correct | Wrong, > 50 % | Wrong, ≤ 50 % |
  |---|---|---|---|
  | Quiz (`.quiz`) | +0.5 (+2 q) | −0.5 (−2 q) | −0.5 (−2 q) |
  | Listening choices (`.listeningChoice`) | +0.5 (+2) | −0.5 (−2) | −0.5 (−2) |
  | Listening dictation (`.dictation`) | +1 (+4) | −0.5 (−2) | −1 (−4) |
  | Typing, spelling/translation task (`.typing`) | +1 (+4) | −0.25 (−1) | −0.5 (−2) |
  | Games | ±0.25 per net step (`gameStepQuarters = 1`), unchanged | | |
  | Flashcards | unchanged: Again→0, Hard→1, Good/Easy→2, or 3 if already ≥2 | | |

  The soft-miss rule (`consecutiveSoftMisses`, 0.7 threshold, two misses) is removed from the
  ring. `Word.consecutiveSoftMisses` stays stored and synced but is no longer read or written by
  the service (documented as legacy). `softMatchThreshold` (0.7) stays: it is only the FSRS
  typo tolerance in `SRSEngine.practiceGrade` / `wouldBeGrade` (D4).
- **D3 Every answer changes knowledge everywhere.** The Today guided-session reinforcement steps
  (quiz, listening, typing) move the ring exactly like standalone practice (same function, same
  table). Supersedes D4 of `.codex/plans/today-guided-session.md`. No daily/session cap: a word
  may reach tier 3 in one day.
- **D4 FSRS out of scope.** Practice answers affect FSRS exactly as today: standalone answers via
  `SRSEngine.practiceGrade` only when due; reinforcement never schedules.
- **D5 (confirmed by the user) Plan counters for reinforcement: reinforcement moves knowledge
  only; today's plan sets, hero counts and FSRS stay untouched.** See "Plan-counter investigation". Reinforcement
  keeps `affectsPlan: false`: it changes the word's tier/quarters/base and `updatedAt`, appends to
  `answers` (totals), writes a non-scheduling review-log entry and records achievements; it never
  changes `completedIDs`, `pendingIDs`, `quizCompletedIDs`, `introducedIDs`,
  `dueTodayAnsweredIDs` or FSRS state (the green credit of D6 is the one exception, and it never
  double-counts a slot).
- **D6 (user: "почему нет? можно включить") Green credit from any practice.** Any quiz,
  listening choice, dictation, typing or game answer that takes a word from below tier 3 to tier 3
  today earns the green credit (`DailyActivity.gameMasteredIDs`), in standalone practice and in
  Today reinforcement alike: one rule, one write path. Storage and the `gameCredits` count are
  reused unchanged (no field rename, no migration); the existing rule that a credit never counts a
  word already counted by a slot stays. Flashcard grades do not credit (they are slot answers).
- **D7 Accumulator semantics (carry).** A practice answer no longer resets the accumulator on a
  full tier change; the remainder carries across practice kinds and games (`move` below).
  Flashcard grades, `markKnown` and sync pulls still set the tier directly; the stale-base rule
  keeps neutralizing their leftover quarters, as today.

### Plan-counter investigation (D5)

What `recordPracticeAnswer(affectsPlan: true)` → `nextActivity` would do to a word just graded in
the cards stage (source: `DailyStudyStore.swift` `nextActivity`, `slotCounts`):

- It removes the word from `completedIDs`, `pendingIDs` and `quizCompletedIDs`, then a **wrong**
  answer appends it to `pendingIDs`, a **correct** one to `completedIDs` (+ `quizCompletedIDs`,
  since quiz and listening are "quiz" modes).
- `introducedIDs`: `wasNew = DailyPlan.isNew(word)` is already false after the card grade, so no
  change (the card already introduced it). `dueTodayAnsweredIDs`: `answeredBefore` is true, so no
  change. `gameMissedIDs`: the word is removed.
- `slotCounts` counts a word as done only if completed **and not pending**. So a wrong quiz after
  a Good card makes the word pending → hero "X of N" drops by one, and the next batch serves it
  again as pending. A correct reinforcement answer after an Again card un-pends it → the hero
  counts a word the user failed on the card.
- In addition `practiceGrade` would run whenever the word is due, and after a card grade a new or
  lapsed word is due again within FSRS's 10-minute learning step, so a long session would start
  scheduling from reinforcement, which breaks D4.
- The existing E2E `testCardsThenQuizListeningAndSpellingKeepTodayDone` (wrong dictation, then
  asserts "1 из 1") would fail.

Smallest sane rule: keep the plan sets exactly as today (`answerOnlyActivity`), add only the
knowledge move. The hero is then defined only by the cards (as documented: "reinforcement never
counts") and stays "X of N" stable through the reinforcement stages. Practice that reaches tier
3 does earn the green credit (D6); `gameCredits` already excludes words a slot counts, so the
hero cannot count one word twice.

## Acceptance criteria

- **AC-1** `KnowledgeProgressService` holds the only coefficient table: `PracticeExercise.steps`
  (one switch row per exercise) and `gameStepQuarters`; no other file contains a ring delta
  literal. The four rows equal D2 exactly (unit test pins the table).
- **AC-2** A standalone quiz answer moves the ring +0.5/−0.5 tier; listening choices ±0.5;
  dictation +1 / −0.5 (similarity > 0.5) / −1; typing (translation task) +1 / −0.25 / −0.5.
  Similarity exactly 0.5 counts as ≤ 50 %.
- **AC-3** Movement is in quarters on `gameTierQuarters`/`gameTierBase`: four net quarters change
  the tier by one, the remainder carries across practice kinds and games, the tier stays within
  0…3 and quarters past a bound are dropped (at tier 3 the counter is ≤ 0, at tier 0 ≥ 0). After
  every move `gameTierQuarters ∈ -3...3` and a non-zero counter always has a base (sync and DB
  CHECK stay valid).
- **AC-4** Word games still move ±0.25 per net step with the same results as today for the
  existing game tests.
- **AC-5** Flashcard grades set the ring exactly as today.
- **AC-6** In the Today guided session every reinforcement answer (Викторина, На слух, Написание)
  moves the ring by the same amounts as the standalone mode; e.g. Good card on a new word (tier 2)
  + correct quiz + correct dictation = tier 3 (learned) the same day. The Progress card's
  «выучено» count reflects it after the session.
- **AC-7** Reinforcement answers leave today's plan sets, the hero and done-card counts and the
  FSRS state unchanged (a wrong reinforcement answer after Good does not reopen the slot).
- **AC-8** `consecutiveSoftMisses` is no longer read or written by any answer path; existing
  stored values stay and still sync unchanged.
- **AC-9** A failed save in any practice answer (plan or reinforcement) restores tier, quarters,
  base, schedule and `updatedAt`, and leaves no log entry and the activity unchanged.
- **AC-10** No schema, migration, string-catalog or logging-event change.
- **AC-11** A quiz/listening/typing answer (standalone or reinforcement) or a game round that
  takes a word to tier 3 adds it to `gameMasteredIDs` and removes it from `gameMissedIDs`; the
  hero counts it only if no slot already counts it (sticky until midnight, as for games). A
  failed save leaves `gameMasteredIDs` unchanged.

## Changes by file

### Services

**`Remember/Services/Practice/KnowledgeProgressService.swift`**

1. Add, above `enum KnowledgeProgressService`:

   ```swift
   /// Ring movement of one answer, in quarter tiers (4 = one tier).
   struct KnowledgeSteps: Equatable {
       let correct: Int
       /// Wrong typed answer with similarity > `KnowledgeProgressService.nearMissSimilarity`.
       let nearMiss: Int
       let miss: Int
   }

   /// A practice that grades single answers. Adding one = a case plus its row in `steps`.
   enum PracticeExercise: Equatable {
       case quiz, listeningChoice, dictation, typing

       /// The one coefficient table (D2 of knowledge-scoring-service.md), in quarters.
       var steps: KnowledgeSteps {
           switch self {
           case .quiz:            KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2) // +0.5 / -0.5 / -0.5
           case .listeningChoice: KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2) // +0.5 / -0.5 / -0.5
           case .dictation:       KnowledgeSteps(correct: 4, nearMiss: -2, miss: -4) // +1 / -0.5 / -1
           case .typing:          KnowledgeSteps(correct: 4, nearMiss: -1, miss: -2) // +1 / -0.25 / -0.5
           }
       }

       /// Persisted in the review log and logged; only the quiz is `.quiz`.
       var mode: PracticeMode { self == .quiz ? .quiz : .listening }
   }
   ```

2. In `KnowledgeProgressService`:
   - Remove `softMissesBeforeDrop`. Keep `softMatchThreshold = 0.7` with the doc comment
     "FSRS typo tolerance only (`SRSEngine.practiceGrade`/`wouldBeGrade`); the ring uses
     `nearMissSimilarity`."
   - Add `static let nearMissSimilarity = 0.5` (doc: "a wrong typed answer above this, strictly,
     is a near miss"), `static let quartersPerTier = 4` (replaces `gameStepsPerTier`; rename its
     uses), `static let gameStepQuarters = 1` (doc: "one net word-game step, ±0.25 tier").
   - Add the single mover (private is fine; tests go through `apply`/`applyGameStep`):

     ```swift
     /// Moves the ring by `quarters` (4 = one tier) on the shared accumulator. A base that no
     /// longer matches the tier is stale and restarts from 0. Whole tiers move the ring, the
     /// signed remainder carries; quarters past 0 or 3 are dropped. Never touches the schedule.
     @discardableResult
     private static func move(_ quarters: Int, on word: Word) -> (tier: Int, tierChanged: Bool) {
         let current = tier(for: word)
         if word.gameTierBase != current {
             word.gameTierQuarters = 0
             word.gameTierBase = current
         }
         let total = word.gameTierQuarters + quarters
         var newTier = current + total / quartersPerTier   // truncates toward zero
         var rest = total % quartersPerTier                // sign of `total`
         newTier = min(max(newTier, minimumTier), maximumTier)
         if newTier == maximumTier { rest = min(rest, 0) }
         if newTier == minimumTier { rest = max(rest, 0) }
         word.knowledgeTier = newTier
         word.gameTierQuarters = rest
         word.gameTierBase = newTier
         return (newTier, newTier != current)
     }
     ```

     (`knowledgeTier` is always materialized, like `applyGameStep` today. Worked examples are the
     unit-test table below.)
   - `applyGameStep(_:to:)`: body becomes
     `move(min(max(quarters, -1), 1) * gameStepQuarters, on: word)` (keep signature, clamping and
     doc; update the doc to "through the shared mover").
   - Replace `apply(_ answer:, to:)` with
     `apply(_ answer: KnowledgeAnswer, exercise: PracticeExercise, to word: Word) -> Assessment`:
     `similarity` = score for `.typed`, nil for `.choice`; `isCorrect` = choice flag or score == 1;
     `quarters` = `steps.correct` if correct, else `steps.nearMiss` if `(similarity ?? 0) >
     nearMissSimilarity`, else `steps.miss`; `let moved = move(quarters, on: word)`; return
     `Assessment(isCorrect:, similarity:, tier: moved.tier, tierChanged: moved.tierChanged)`.
     No `consecutiveSoftMisses` access, no `defer`.
   - `markKnown` and `setTier(from:on:)`: delete the `word.consecutiveSoftMisses = 0` lines;
     everything else unchanged (flashcards keep `ringTarget`; add a one-line comment above
     `ringTarget`: "Flashcards are not in the coefficient table: the grade sets the ring.").
   - `isCorrect`, `similarity`, `tier(for:)`, `isLearned` unchanged.

**`Remember/Services/Practice/ListeningQuestion.swift`**
- Add to `ListeningAnswerMode`:
  `var exercise: PracticeExercise { switch self { case .choices: .listeningChoice; case .translation: .typing; case .dictation: .dictation } }`
  (exhaustive switch, so PR2's new mode must map itself).

**`Remember/Models/Word.swift`** (comments only, no schema change)
- `consecutiveSoftMisses`: doc "Legacy soft-miss streak; no longer read or written (see
  KnowledgeProgressService). Kept for stored data and sync."
- `gameTierQuarters`: doc "Net quarter steps (-3...3) since the last full knowledge-tier change,
  from practice answers and word games; synced."

### Stores

**`Remember/Stores/DailyStudyStore.swift`**
- `recordPracticeAnswer` signature becomes
  `recordPracticeAnswer(word:answer:exercise:context:affectsPlan: Bool = true, now:)`; the
  `mode: PracticeMode` parameter is removed and derived as `let mode = exercise.mode`.
- Add one private helper used by both games and practice (D6):
  ```swift
  /// Green credit: a word that reached tier 3 today leads no batch as a miss and counts once.
  private func creditGreen(_ id: PersistentIdentifier, in next: inout DailyActivity) {
      var mastered = next.gameMasteredIDs ?? []
      if !mastered.contains(id) { mastered.append(id) }
      next.gameMasteredIDs = mastered
      next.gameMissedIDs?.removeAll { $0 == id }
      if next.gameMissedIDs?.isEmpty == true { next.gameMissedIDs = nil }
  }
  ```
  `recordGameRound` replaces its inline `masteredIDs`/`missedIDs.removeAll` loop for `newlyGreen`
  with `creditGreen` (misses are still appended first, so a word missed and turned green in one
  round ends credited, as today). Update the `gameCredits` doc: "words that reached tier 3 through
  a practice answer or a game today". Field and function names stay.
- Merge `recordAnswerOnly` into it (delete `recordAnswerOnly`; keep `answerOnlyActivity`). The
  knowledge move now runs **before** the activity is built, because the credit depends on it:
  ```
  let isCorrect = KnowledgeProgressService.isCorrect(answer)
  snapshot: knowledgeTier, gameTierQuarters, gameTierBase, SRSState, updatedAt
  let isDue = word.dueDate <= now
  let wasLearned = KnowledgeProgressService.isLearned(word)
  let wasNew = DailyPlan.isNew(word); let wasDueToday = isPlanDue(word, now: now)   // read before any write
  let assessment = KnowledgeProgressService.apply(answer, exercise: exercise, to: word)
  var next = affectsPlan
      ? nextActivity(... wasNew:, wasDueToday: as read above ...)
      : answerOnlyActivity(wordID:, isCorrect:, now:)
  if !wasLearned, KnowledgeProgressService.isLearned(word) { creditGreen(word.persistentModelID, in: &next) }
  let commit: () -> Void
  do { commit = try repository.prepareSave(next) } catch { restore the word; rethrow }
  let grade = affectsPlan ? SRSEngine.practiceGrade(for: answer, isDue: isDue) : nil
  if let grade → transition + log entry (affectsSchedule: true) as today
  else → observation entry, rating wouldBeGrade, affectsSchedule: false (as today)
  word.updatedAt = now
  save; on failure restore tier/quarters/base/SRS/updatedAt, discard entry, rethrow
  activity = next; commit(); logAnswer(mode, isCorrect:); changeSignal?.notify(); return assessment
  ```
  Update the doc comment: "Every answer moves the ring through `KnowledgeProgressService.apply`.
  `affectsPlan == false` (guided reinforcement): FSRS and today's plan sets stay as they are; only
  knowledge, answer totals and a non-scheduling log entry change (D5)."
- Plan path: `isQuiz` is always true now (`exercise.mode` is quiz or listening): pass
  `isQuiz: true` to `nextActivity` and delete the `let isQuiz = mode != .flashcards` line and its
  comment.
- Drop `consecutiveSoftMisses` from the snapshots/restores in `recordPracticeAnswer`, `review`
  and `recordGameRound` (`Snapshot.softMisses`), since nothing writes it any more.
- `recordGameRound` doc: replace "(-1 or +1) through `applyGameStep`" wording only if it names
  removed symbols; logic unchanged.

### Views

**`Remember/Views/Practice/QuizView.swift`** (`select`): `mode: .quiz` → `exercise: .quiz`.

**`Remember/Views/Practice/ListeningPracticeView.swift`** (`submit`): `mode: .listening` →
`exercise: question.mode.exercise`. `affectsPlan: run == nil` stays in both views.

**`Remember/Views/Practice/TodaySessionView.swift`** (doc comment, L4–6 only): "Reinforcement
answers never change a word or today's plan (`PracticeRun`)" → "Reinforcement answers
(`PracticeRun`) change only the word's knowledge, never today's plan".

Games views, `GameStore`: no change.

### Docs and plans

**`docs/architecture.md`**
- Practice paragraph (~L117–125): replace "Exact typed answers raise one tier … set the tier
  directly." with: "Every quiz/listening/typing answer moves the ring through
  `KnowledgeProgressService.apply(_:exercise:to:)` by the coefficient table `PracticeExercise.steps`
  (quarters of a tier on `gameTierQuarters`/`gameTierBase`, remainder carries across kinds and
  games, bounded 0…3): quiz and listening choices ±0.5; dictation +1, −0.5 for a wrong answer with
  similarity > 50 %, else −1; typing (the translation task) +1, −0.25 / −0.5. A new practice adds
  one `PracticeExercise` case and its row. Flashcard self-ratings set the tier directly."
- Same paragraph, FSRS sentence: keep, adding "(typo tolerance `softMatchThreshold` 0.7, FSRS
  only)" after "a typed soft miss changes nothing".
- Guided session paragraph (~L148–151): replace "Reinforcement answers use … and no `Word`
  write." with: "Reinforcement answers use `recordPracticeAnswer(affectsPlan: false)`: they move
  the knowledge ring exactly like standalone practice (same table, `updatedAt` bumps), and add to
  the review log (`affectsSchedule = false`), the daily answer totals and achievements `.answer`.
  No FSRS change and no completed, pending, quiz-completed, introduced, due-today or game-list
  change, so the hero counts come from the cards only. A word can reach tier 3 within one session."
- Games, "Knowledge steps" bullet (~L229–233): "each net step is ±0.25 tier
  (`gameStepQuarters`) through the same mover as practice answers; the accumulator is shared with
  quiz/listening/typing and carries their remainders; flashcard grades, `markKnown` and sync pulls
  set the tier directly and a base that no longer matches the tier reads as stale (0) …" (rest
  unchanged).
- "Green" bullet (~L234): replace "quiz, listening and game steps are unchanged" with "quiz,
  listening, typing and game moves follow the coefficient table".
- Sync sentence (L390–391, "sync the word-game / accumulator with the word") → "sync the
  knowledge quarter accumulator (practice answers and games) with the word".
- "Daily progress and word games" (~L199–208): `gameMasteredIDs` bullet → "the live green credit:
  words that reached knowledge tier 3 today through any practice answer (quiz, listening,
  dictation, typing; standalone or guided reinforcement) or a game (`creditGreen`, shared by
  `recordPracticeAnswer` and `recordGameRound`)"; the rest (capping, sticky, never both slot and
  credit) unchanged. In the `gameMissedIDs` bullet add "; reaching tier 3 (credit) also takes the
  word off the list".

**`.codex/plans/today-guided-session.md`**: append one line "Superseded 2026-12-10 by
knowledge-scoring-service.md D3/D5/D6: reinforcement moves knowledge (and can earn the green
credit); plan sets and FSRS stay untouched." to the D4 bullet (L63), to "The tier is never changed
by reinforcement (D4) …" (L118, adding "the На слух format may change after a quiz answer"), and
to the `affectsPlan == false` bullet (~L344).

Not changed: AGENTS.md, DESIGN.md, string catalogs, Supabase (the `game_tier_quarters` column
comment still says "word-game"; no migration just for a comment).

### PR2 hook (letters)

PR2 adds `case letters` to `PracticeExercise`, the row
`case .letters: KnowledgeSteps(correct: 2, nearMiss: -2, miss: -2) // +0.5 / -0.5 / -0.5`, the
`ListeningAnswerMode.letters → .letters` mapping, and one assertion line in
`testCoefficientTableMatchesTheSpec`. `mode` already returns `.listening` for it (PR2 D5). Its
`.choice(isCorrect:)` answer needs nothing else.

## Reuse

- `KnowledgeProgressService.similarity`, `isCorrect`, `tier(for:)`, `Assessment`.
- `Word.gameTierQuarters` / `gameTierBase` and the stale-base rule; `RemoteRecordValidator.validGameTier`
  and the DB CHECK (-3…3) already cover every state `move` produces.
- `DailyStudyStore.answerOnlyActivity`, `nextActivity`, `makeLogEntry`, `discard`, `logAnswer`.
- `SRSEngine.practiceGrade` / `observation` / `wouldBeGrade` unchanged.
- No new Theme/Components; no UI change besides the badge value it already reads.

## Data compatibility

- No SwiftData or Supabase schema change. Existing words keep their tier; their quarters/base
  stay valid (same range and meaning; a mismatched base is stale and reads as 0).
- `consecutiveSoftMisses` keeps its stored value, is pushed and pulled unchanged, and is simply
  ignored. Not in production, so older clients are not a concern; they would still write a valid
  row.
- `DailyActivity` JSON unchanged. Review-log entries unchanged in shape (`mode` still quiz/listening).
- Reinforcement now bumps `updatedAt`, so those words sync after a guided session (expected).

## Verification

### Unit tests (RememberUnitTests)

**`RememberTests/KnowledgeProgressServiceTests.swift`** (rewrite the old ±1 / soft-miss tests)
- Delete: `testSeventyPercentNearMissDropsTierOnlyAfterTwoConsecutiveMisses`,
  `testBelowSeventyPercentDropsTierImmediately`, `testCorrectTypedAnswerClearsSoftMissStreak`,
  `testAnUnchangedTierSoftMissKeepsTheQuarters`, `testAQuizStepWithPendingQuartersIsExactlyOneTierAndResetsThem`.
- Rewrite `testTypedExactAnswerRaisesTierAndClearsSoftMisses` → typing exact (with case/space
  normalization) from tier 2 gives tier 3; `consecutiveSoftMisses` stays at its seeded 1.
  Rewrite `testChoiceAnswersMoveOneTierAndStayWithinBounds` → covered by the table test.
  `testFlashcardGradeSetsTierDirectlyAndResetsSoftMisses`: drop the soft-miss assertion (assert it
  stays 1). `markKnown` test: same.
- Add `testCoefficientTableMatchesTheSpec`: the four `steps` equal D2 (quarters).
- Add `testEveryTableRow` (start: tier 1, quarters 0, base 1; strings `expected = "abcdefghij"`,
  near = `"abcdefXXXX"` (0.6), boundary = `"abcdeXXXXX"` (0.5), far = `"aXXXXXXXXX"` (0.1)):

  | Exercise / answer | → (tier, quarters) | tierChanged |
  |---|---|---|
  | quiz `.choice(true)` | (1, 2) | false |
  | quiz `.choice(false)` | (1, −2) | false |
  | listeningChoice true / false | (1, 2) / (1, −2) | false |
  | dictation exact | (2, 0) | true |
  | dictation near 0.6 | (1, −2) | false |
  | dictation 0.5 | (0, 0) | true |
  | dictation far | (0, 0) | true |
  | typing exact | (2, 0) | true |
  | typing near 0.6 | (1, −1) | false |
  | typing 0.5 / far | (1, −2) | false |
  Also assert `Assessment.isCorrect` and `similarity` (0.6 / 0.5 with accuracy) per row.
- Add `testSimilarityExactlyHalfIsAMissNotANearMiss` (dictation and typing from tier 2 q0:
  0.5 → miss row; 0.6 → near row).
- Add `testBoundsAtZeroAndThree`: tier 3 q0 + dictation exact → (3, 0, false); tier 3 q−1 +
  quiz correct → (3, 0); tier 2 q3 + typing exact → (3, 0, true); tier 0 q0 + dictation far →
  (0, 0, false); tier 0 q1 + dictation far → (0, 0); tier 1 q−3 + dictation far → (0, 0, true).
- Add `testQuartersCarryAcrossPracticeKindsAndGames`: tier 1 q3 base 1 + quiz correct → (2, 1,
  base 2); then `applyGameStep(1)` ×3 → (3, 0); then typing near → (3, −1); then
  `applyGameStep(-1)` ×3 → (2, 0); tier 2 q−3 + typing far → (1, −1).
- Add `testOneDayToTierThreeWithoutCap`: tier 0 nil-word: listeningChoice correct ×2 → (1, 0);
  typing exact → (2, 0); dictation exact → (3, 0) — no cap.
- Add `testPracticeAnswersNeverTouchSoftMisses` (seed 1; apply every exercise; still 1).
- `testFourPositiveStepsRaiseTheTierAndResetTheAccumulator` (L103–115) seeds
  `consecutiveSoftMisses = 1` and asserts 0: change to assert it stays 1.
- Keep the other game tests (`testFourPositiveSteps…`, `testOppositeStepsCancel…`, `testStepsPastABound…`,
  `testAStaleBaseRestartsFromZero`, `testANilTierIsMaterialized…`, `testStepsOutsidePlusMinusOne…`,
  `testSetTierFromAGrade…`, `testFlashcardGoodAndEasyClimbOneStep`); they must pass unchanged
  except for assertions on `gameTierBase == nil` after a full change (now `== newTier`) and the
  `gameStepsPerTier` rename.

**`RememberTests/ListeningQuestionTests.swift`**: add `testAnswerModeMapsToItsExercise`
(choices→listeningChoice, translation→typing, dictation→dictation).

**`RememberTests/DailyStudyStoreTests.swift`**
- All `recordPracticeAnswer(… mode: X …)` calls → `exercise:`: `.quiz` → `.quiz`;
  `.listening` with `.choice` → `.listeningChoice`; `.listening` with `.typed` → `.typing`;
  `.flashcards` (3 sites) → `.typing` (they use typed answers).
- `testPracticeAnswerPersistsConfidenceAndSoftMissesWithoutChangingSRS` → rename
  `testTypingNearMissPersistsQuartersWithoutChangingSRS`: tier 3 q0, "słowx" (0.8) once → (3, −1),
  reloaded in a fresh context it reads (3, −1, base 3); a second near miss on the reloaded word →
  (3, −2); SRS unchanged (0.8 ≥ 0.7, FSRS ignores it).
- `testQuizCompletionFollowsPracticeMode`: two words (`.quiz`, `.listeningChoice`), both in
  `quizCompletedIDs` (the flashcards case is no longer expressible: flashcards use `review`).
- `testAnswerOnlyLeavesTierSoftMissesAndUpdatedAtAlone` → replace with
  `testReinforcementMovesKnowledgeLikeAPlanAnswer`: for each exercise and correct/near/miss answer,
  a twin word pair (not due) gets the same answer once with `affectsPlan: true` and once with
  `false`; tier, quarters, base and the returned `Assessment` are equal; `updatedAt == now`;
  `consecutiveSoftMisses` unchanged.
- Add `testGuidedReinforcementCanReachTierThreeTheSameDayWithoutMovingThePlan`: new word,
  `review(.good)` (tier 2), record `progress`/`dayStatus`, then reinforcement quiz correct and
  dictation exact → `isLearned`; completed/pending/introduced/dueToday sets and the status equal
  the values after the card.
- Add `testAWrongReinforcementAnswerAfterGoodLowersTheTierButKeepsTheWordDone`: Good (tier 2),
  reinforcement dictation far → tier 1; word still in `completedIDs`, not pending; FSRS state
  equals the state after the card even when `now` is past the card's learning step (due).
- Add the credit tests (D6), on the `DailyStudyGameTests` helpers (`pin`, `status`, `addDue`,
  `addLearned`, `addNew`; put them in `DailyStudyGameTests`):
  `testAPracticeAnswerReachingTierThreeEarnsTheGreenCredit` (a not-due tier-2 learned word, typing
  exact, standalone → in `gameMasteredIDs`, hero +1, removed from a seeded `gameMissedIDs`);
  `testAReinforcementAnswerReachingTierThreeEarnsTheGreenCredit` (same with `affectsPlan: false`;
  plan sets unchanged, hero +1);
  `testAWordAlreadyCountedBySlotGainsNoExtraCreditFromPractice` (new word `review(.good)` → slot
  done; reinforcement quiz correct + dictation exact → tier 3, in `gameMasteredIDs`, hero
  unchanged);
  `testAnAnswerAlreadyAtTierThreeAddsNoCredit` (tier 3 correct → `gameMasteredIDs` nil);
  `testAFailedPracticeSaveRollsTheCreditBack` (read-only store as in
  `testAnswerOnlyFailedSaveLeavesNoEntryAndTheActivityUnchanged`: no credit, word restored).
  The existing game credit tests must pass unchanged (they cover the `creditGreen` refactor).
- Parametrized loops and helpers (reviewer): `testDueQuizAndListeningAnswersLogOneEntryThatAffectsTheSchedule`
  (~L407–417) and `testChoiceAndTypedAnswersOnADueWordScheduleInBothPracticeModes` (~L684–700)
  iterate `for (choice, typed) in [(PracticeExercise.quiz, PracticeExercise.typing), (.listeningChoice, .dictation)]`,
  pass `choice` for `.choice` answers and `typed` for `.typed` answers, and assert each entry's
  `modeRawValue` against the `exercise.mode.rawValue` it was recorded with. The `answerOnly`
  helper (~L469–475) takes `exercise: PracticeExercise = .quiz` instead of `mode:`.
  `testQuizCompletionFollowsPracticeMode` zips the words with `[PracticeExercise.quiz, .listeningChoice]`.
- During implementation grep the remaining tier assertions in `DailyStudyStoreTests`
  (~L725–750 and any `knowledgeTier` assert after a quiz/listening answer) for the old ±1 values
  and update them to the table.
- Keep the other `testAnswerOnly…` tests (completed stays, schedule alone, log entry, no intro,
  failed save) with the new signature; extend `testAnswerOnlyFailedSaveLeavesNoEntryAndTheActivityUnchanged`
  to assert tier/quarters/base/`updatedAt` restored.

**`RememberTests/SaveFailureRestoreTests.swift`**: update signatures; remove
`consecutiveSoftMisses` expectations; `testPracticeAnswerRestoresTheGameCounterWhenSaveFails`
seeds a counter and a typing answer that carries (e.g. tier 1 q3 + quiz correct) and asserts the
old tier/quarters/base come back.

**`RememberTests/DailyStudyGameTests.swift`**
`testStickyCreditSurvivesLosingTierPendingAndFreePractice` (L237–240) is not signature-only: one
wrong quiz now leaves tier 3 (quarters −2), so `XCTAssertLessThan(words[0].knowledgeTier ?? 3, 3)`
would fail. Change that answer to `.typed(expected: "kot", submitted: "x")` with
`exercise: .dictation` (−4 → tier 2); keep every assertion as is (loses tier 3 and turns pending).

**Signature-only updates**: the rest of `DailyStudyGameTests` (incl.
`testPlanAffectingAnswersClearTheMissButReinforcementDoesNot`), `StoreLoggingTests` (logged mode
still `quiz`/`listening`), `DailyPlanSlotsTests` (`testReinforcementDoesNotCount` must stay green
as is: it is the D5 regression test), `ReAddAfterDeleteTests`, `SoftDeleteExclusionTests`,
`UITestSupportTests`, `GameStoreTests`. Any assertion there that encoded ±1 per choice answer
(e.g. expecting tier 1 after one correct quiz) is updated to the table value; grep
`knowledgeTier, ` in these files after the change.

`SRSEngineTests` unchanged (FSRS thresholds unchanged).

### E2E (RememberUITests, `GuidedSessionFlowTests`, fixture `guidedSession`, no new fixture)

The guided session now changes knowledge, which is user-visible on the Progress card. Change
`testCardsThenQuizListeningAndSpellingKeepTodayDone` → rename
`testGuidedAnswersMakeTheWordLearnedAndKeepTodayDone`:
- Cards: Good on `kot` (tier 2), as now.
- Quiz: tap the correct option instead of `quizOption-0`: expected = `"кот"` if
  `quizPrompt.label == "kot"`, else `"kot"`;
  `app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'quizOption-' AND label BEGINSWITH %@", expected)).firstMatch`,
  `waitForHittable`, tap (→ tier 2, +2 quarters).
- На слух: type `kot`, check (dictation correct → tier 3). The correct answer auto-advances after
  4 s, so no Next tap; `waitForStep("Шаг 4 из 4 · Написание")`. (The wrong-answer feedback
  assertion moves out; `ListeningFlowTests.testWrongAnswerShowsTranslation…` already covers it.)
- Написание: `kot`, as now. Done card asserts unchanged ("1 из 1 слова", «Дневная цель выполнена»).
- After Back to Today, as now, plus: `scrollTo(element("studyProgressSummary"))`,
  `waitForValue(element("studyProgressSummary"), equals: "выучено 1, учу 3, новые 0 из 4")`
  (before this PR it would be «выучено 0, учу 4, …»; the other three fixture words are derived tier
  2, not due). Update the doc comment (no Next tap now, Progress check added).
- Hero numbers with D6 (checked): in this test kot reaches tier 3 in reinforcement but is already
  slot-counted (introduced, completed), so `gameCredits` excludes it: "1 из 1" holds.
- `testSessionAfterThePlanReportsWordsBeyondThePlan`: off-plan kot goes 3 (card) → 2 (dictation
  "x") → 3 (spelling) and now earns a credit; the plan is already 1/1, so `creditedProgress` caps
  the hero at "1 из 1" (`gameBeyondPlan` 1) and the done card's «+1 сверх плана» comes from
  `gradedCorrectly` as before: no change. `testLearnedCatalogWordIsPractisedInTheQuiz`: no change.
- `StudyPlanFlowTests`, `TodayFlowTests`: no practice answers in them, so their hero values hold.
  `QuizFlowTests` asserts "0 из 0" (no plan): credits are capped at 0. `GamesFlowTests` unchanged
  (same credit rule, shared helper).

Run locally on one simulator: `-only-testing:RememberUITests/GuidedSessionFlowTests` and
`-only-testing:RememberUITests/StudyProgressFlowTests` (its quiz test now moves a new word by
+0.5; expected value unchanged because FSRS makes it "learning").

**PR labels:** none. The change is in shared code (`Services/Practice/KnowledgeProgressService`,
`Stores/DailyStudyStore`) used by Today, quiz, listening, games and the Progress card, so all
shards run (AGENTS.md Boundaries).

### Build and checks

```sh
xcodebuild -project Remember.xcodeproj -scheme Remember \
  -destination 'platform=iOS Simulator,id=<iOS 26 sim>' build      # zero warnings
xcodebuild … -scheme RememberUnitTests -parallel-testing-enabled NO … test
xcodebuild … -scheme RememberE2E -only-testing:RememberUITests/GuidedSessionFlowTests \
  -only-testing:RememberUITests/StudyProgressFlowTests test
```
No new files (no `xcodegen`), no catalog keys (localization check still run with the build), no
DB change (no `test-db.sh`). Read unit totals from the xcresult.

### Manual checks

- Standalone Quiz: a correct answer on a tier-1 word leaves the badge at 1; a second correct one
  raises it to 2.
- Adaptive Listening at tier 2 (translation): one typo (e.g. "kotx" for "kot") leaves the badge;
  four such misses drop it one tier.
- Guided session: after the cards, the На слух prompt badge reflects the quiz answer; hero
  "X of N" does not change during the reinforcement stages, even after wrong answers.
- Games: a round still moves a near-green word to green as before (`wordGames` fixture).
- Sync (signed in): after a guided session the words' tiers reach a second device.

## Risks

- Quiz and listening choices now climb half as fast (±0.5 vs ±1), and a typing near miss costs
  0.25 immediately instead of after two misses. This is the requested behaviour; users will notice.
- Two typo thresholds coexist: ring near miss > 0.5, FSRS soft miss ≥ 0.7 (D4 keeps FSRS). A
  typed answer at 0.6 lowers the ring by a near-miss step and, when due, schedules Again.
- The guided На слух format is picked from the tier at stage start; earlier reinforcement answers
  can now change it (e.g. a tier-2 word with stored −3 quarters that misses the quiz drops to
  tier 1 and gets four choices instead of dictation). Acceptable; E2E fixtures avoid it.
- Carry semantics change what a full practice step does to pending game quarters (no reset).
  Covered by the carry unit tests; the sync CHECK range is preserved by construction.
- Reinforcement now writes the `Word` (save + `updatedAt`), so a failed save there now shows the
  existing error path in the guided screens; restore is covered by tests.
- Signature change touches ~48 test call sites; mechanical, but the `.listening` sites need the
  right exercise by answer type.

- D6 makes the hero move from standalone practice on words outside the slots (a word reaching
  tier 3 in a quiz counts, capped at the plan); this is the user's choice.

## Open decisions

None. D5 confirmed and the green-credit question decided (D6) by the user.

## Approval

2026-12-10 — approved by user. Implementation in worktree ../my-dictionary-knowledge, branch feature/knowledge-scoring-service from main.
