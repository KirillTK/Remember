# Unify "learned" (ring tier 3)

Base: HEAD d4a8fa2 (branch feature/dictionary-list-redesign). Pre-existing uncommitted changes not part
of this task: `.codex/plans/feedback-todo.md` and `Remember/InfoPlist.xcstrings`. Keep both. In
feedback-todo.md, edit only the "Learned vs knowledge ring" item. Never stage InfoPlist.xcstrings.

Revision 5: the user replaced the same-day cap with a two-step flashcard rule (D-A, D-B). There is no
date logic, no new field, and no sync, DB or copy change.

## Goal

"Learned" has one meaning: the knowledge ring is at tier 3. A flashcard «Хорошо»/«Легко» can no longer
jump a word straight from a low tier to tier 3. The Progress card, folder and set progress, hard words,
«Знаток» and the game plan credit all use one shared function. FSRS does not change.

## Constraints (user instructions, verbatim)

- "A word is learned when its ring is at tier 3" (option c).
- "Add one shared "is learned" function (Services/ or Stores/, not Views) and route everything through it: ring, Progress card stage, folder/set progress bars, «Знаток» achievement, game plan credit."
- "FSRS scheduling stays untouched (SRSEngine/FSRSScheduler); games still never touch FSRS."
- "Prefer the smallest solution that works; AGENTS.md invariants and verification rules win."
- User decisions D-A, D-B, D-C (below).

## Decisions

- **D-A (user): no same-day cap.** There is no date check anywhere, and tier 3 is reachable on the same
  day.
- **D-B (user): flashcard ring rule.** For «Хорошо» and «Легко», a current tier below 2 becomes 2, and
  a current tier of 2 or 3 becomes 3. «Не помню» gives 0 and «Трудно» gives 1, as today. FSRS grades
  are unchanged. Quiz and listening (±1) and game quarter steps are unchanged, so a tier-2 word becomes
  learned after one correct quiz answer or 4 game quarters.
- **D-C (user): existing tier-3 words stay learned.** No data changes. A nil `knowledgeTier` still
  falls back through `tier(for:)`: an `easy` last grade or `easeFactor > 2.5` gives 3, so learned.
- **D1. Shared function.** `KnowledgeProgressService.isLearned(_ word: Word) -> Bool`, defined as
  `tier(for: word) == maximumTier`.
- **D2. Stage.**
  - `.learned` means `isLearned`.
  - `.new` means the word was never practiced: `repetitions == 0 && lastReviewGradeRawValue == nil && knowledgeTier == nil`.
  - `.learning` covers everything else. That includes a word whose tier was set only by a game step or
    by a quiz answer while it was not due, so such a word moves from «новые» to «учу».
  - `DailyPlan.isNew` keeps today's FSRS rule inline:
    `intervalDays < StudyProgress.learnedThresholdDays && repetitions == 0 && lastReviewGradeRawValue == nil`.
    This keeps the plan slots unchanged.
- **D3. Hard words.** A word is hard when `lapseCount >= hardWordLapseThreshold && !isLearned(word)`.
- **D4. Catalog «Знаю»** still sets tier 3 directly. The current `setTier(from: .easy)` call on a new
  word would now give 2, so the known path calls a new `KnowledgeProgressService.markKnown(_:)`
  instead. It sets tier 3, sets soft misses to 0 and resets the game counter.
- **D5. «Знаток»** (`.masteredWords`) counts `isLearned`. Its strings stay the same. `.learnedWords`
  (`repetitions >= 3`) is unchanged.

## Acceptance criteria

- AC-1: Flashcards: «Хорошо» or «Легко» on tier 0/1 gives 2, and on tier 2/3 gives 3. «Трудно» gives 1
  and «Не помню» gives 0. FSRS output is identical.
- AC-2: Quiz, listening and game ring steps behave exactly as before.
- AC-3: For one word set, the «выучено» count, the folder count, the catalog `.known` count and the
  «Знаток» count are equal.
- AC-4: A word with a 30-day interval at tier 2 shows as «учу». A word whose tier was set only by a
  game or a non-due quiz answer shows as «учу». A never-practiced word shows as «новые». The daily
  plan is unchanged.
- AC-5: The hard-words row counts words with `lapseCount >= 6` that are not learned.
- AC-6: `gameMasteredIDs` gets a word only when `isLearned` flips to true.
- AC-7: Catalog «Знаю» gives tier 3, so the word counts as learned.
- AC-8: No data changes and no word is lost. No new field. `SRSEngine` and `FSRSScheduler` are not
  modified.

## Changes by file

### Services
1. `Remember/Services/Practice/KnowledgeProgressService.swift`:
   - Add `isLearned(_:)` and `markKnown(_:)`.
   - In `setTier(from:on:)`, compute the target with a new private
     `ringTarget(for grade: ReviewGrade, current: Int) -> Int`: `.again` gives 0, `.hard` gives 1, and
     `.good`/`.easy` give `current >= 2 ? 3 : 2`.
   - Leave the private `tier(for grade:)` unchanged. It is the legacy fallback used by `tier(for: word)`.
2. `Remember/Services/Practice/StudyProgress.swift`: change `stage` (D2) and `isHardWord` (D3), and
   update the doc comments.
3. `Remember/Services/Practice/DailyPlan.swift`: `isNew` uses the inline rule from D2.
4. `Remember/Services/Catalog/CatalogSetProgress.swift:130`: use `isLearned`, and update the header
   comment.
5. `Remember/Services/Catalog/CatalogWordStore.swift`: the known path calls `markKnown(word)`.
6. `Remember/Services/Achievements/Achievements.swift`: count `mastered` with `isLearned`.

### Stores
7. `Remember/Stores/DailyStudyStore.swift`: `newlyGreen` (around line 733) becomes
   `!wasLearned && isLearned(word)`. Nothing else changes.

### Views
None. Grep Views for `maximumTier` / `knowledgeTier == 3`; none are expected.

### Fixtures (UITestFixtures.swift)
8. Add the parameter `learned: Bool = false` to `word()` (around line 132); it sets `knowledgeTier = 3`.
   The default is unchanged, because `UITestSupportTests.swift:716` and `ListeningQuestion.swift:63-68`
   depend on tier 2. Use `learned: true` for:
   - all 7 non-due `.multiWorkspace` words, including the German pair (WorkspaceFlowTests:84/88)
   - `.studyProgress` kot, dom and woda (remove the per-word loop, and update the doc comment in
     StudyProgressFlowTests)
   - `.catalogSets` water (CatalogFlowTests:72)

   `.wordGames` is unchanged.

### Docs
9. `docs/architecture.md`: replace the learned definition at about lines 154–158, 204, 234 (green
   now means «выучено»), 282 and 638–640 with D-B, D1–D3.
10. `.codex/plans/feedback-todo.md`: mark the 2026-12-02 item `[x]` with "Resolved: option (c), see
    .codex/plans/unify-learned-measure.md".

## Reuse
This reuses `KnowledgeProgressService`, `StudyProgress.breakdown` (callers unchanged) and the existing
fixtures. No new field, UI, copy or migration.

## Data compatibility
There is no schema change and no record change. Tier-3 words stay learned (D-C). Words with a long
interval below tier 3 move from «выучено» to «учу», which is intended.

## Verification

Existing unit tests that go red and need updating. I checked all `setTier`, `review(.good/.easy)` and
tier assertions in RememberTests:
- `KnowledgeProgressServiceTests.testSetTierFromAGradeResetsTheQuartersOnlyWhenTheTierChanges` (around
  lines 186–188). «Хорошо» on tier 2 now gives 3, so the tier changes and the quarters reset. To keep
  the intent ("same tier keeps quarters"), use `gameWord(tier: 3, quarters: 2, base: 3)` with `.good`.
- `StudyProgressTests` lines 30–31: expect `.learning`, or set tier 3. Line 64: set `knowledgeTier = 3`
  so it stays not hard.
- `CatalogSetProgressTests`: the helper at line 18 sets `knowledgeTier = 3` for known words. Re-check
  cases 49, 58, 86 and 96.
- `UITestSupportTests.swift:188`: update the learned expectation after the fixture change.
- These were checked and stay green:
  - `DailyStudyStoreTests:35/46`: a new word with «Хорошо» gives 2.
  - `SaveFailureRestoreTests:191`: the restore after a failed save.
  - `CatalogWordStoreTests`: tier 3 through `markKnown`.
  - The game and quiz tests (their rules are unchanged).
  - `testFlashcardGradeSetsTierDirectlyAndResetsSoftMisses` (uses «Трудно»).

New unit tests:
- `KnowledgeProgressServiceTests`:
  - `ringTarget` through `setTier`: «Легко» and «Хорошо» from 0 and 1 give 2; from 2 they give 3; on 3
    they stay 3. «Трудно» gives 1 and «Не помню» gives 0. Two «Легко» in a row from 0 give 2, then 3.
  - `isLearned` at tiers 0–3, plus nil tier with an `easy` grade gives true.
  - `markKnown` gives 3.
- `StudyProgressTests`: the D2 and D3 cases, including a never-graded word whose tier was set by a
  game step: it is `.learning`.
- `AchievementEvaluatorTests`: an agreement test. The breakdown `.learned` equals `.masteredWords`,
  which equals the `CatalogSetProgress` `.known` count.
- `DailyPlan`: an `isNew` regression test.

E2E: run locally for the affected classes only, following the xcuitest-e2e skill. The checks are
functional. Run `StudyProgressFlowTests`, `WorkspaceFlowTests`, `CatalogFlowTests` (fixture changes)
and `FlashcardsFlowTests` (the grade rule). No E2E asserts ring values (I grepped RememberUITests).
`GamesFlowTests` is unaffected because the `.wordGames` fixture and the game rules are unchanged. There
is no new scenario.

Build: a Remember build with zero warnings, `scripts/check-localization.sh <DerivedData>`, and
RememberUnitTests with `-parallel-testing-enabled NO` on the iOS 26 simulator. Read the totals from the
xcresult.

Manual checks:
1. A new word answered «Легко» once shows a ring at 2 and «учу». A second «Легко» gives a full ring
   and «выучено».
2. «Знаток» progress equals the «выучено» count.
3. Catalog «Знаю» shows the word as «знаю» and counts it as learned.
4. A tier-2 word turns green after one correct quiz answer.

PR: shared code changed, so no `e2e:` label.

## Risks / what this breaks
- Learned counts drop for words with a long interval but a low ring. This is intended.
- A word can still become learned in one evening: two «Легко», or one «Хорошо» plus a correct quiz
  answer. The user accepted this when dropping the cap.
- After D-B, «Хорошо» on a tier-2 word promotes it to 3, so listening questions (selected by tier) get
  harder sooner.

## Open questions
None.

## Approval

2026-12-06: approved by user.
