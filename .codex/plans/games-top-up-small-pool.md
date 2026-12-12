# Games: top up a small folder pool with other words (lite)

Request (verbatim): "Когда мало слов изначально в играх в папке к примеру - подмешивать слова с карточек"

## Goal

Games today always use the whole workspace (word-games plan OD-3) and ignore Today's folder filter.
After this change a game started while a folder filter is on plays that folder's words as **targets**,
and the rest of the workspace's words are mixed in as **filler** (`GamePool.filler`, already
implemented: distractors, board fill and refills, never scored, drawn only after targets). So a folder
with 2 words still opens games as long as the workspace has enough words. No filter = unchanged.

Rule (one GameStore helper, used by all three call sites):
`func pool(for words: [Word], folderID: UUID?, memberships: MembershipIndex) -> GamePool`
- `words` = the workspace words; `scope = FolderStore.words(words, in: folderID, memberships:)`.
- `folderID == nil`, or `scope` has no active game word (empty folder, stale/deleted id) →
  `GamePool.workspace(words)` (today's behaviour).
- Otherwise → `GamePool.make(targets: scope.compactMap(GameWord.init), filler: rest (ids not in scope))`.
- Playability stays `pool.isPlayable(for:)` on the combined pool (min 6 words, board rules) — no new
  error, no new copy.
- The existing `pool(for words:)` stays unchanged as the no-folder case (one line), so its callers
  `RememberTests/GameStoreTests.swift:255`, `RememberTests/UITestSupportTests.swift:725` and `:735`
  need no change (smaller than migrating them). The new helper calls it for the fallback.

## Acceptance criteria

- AC-1 Today with folder "Lesson 1" (2 words) selected, workspace with 8 words: the games card shows
  the last result / intro line, not «Нужно минимум 6 слов»; the picker shows the three game cards.
- AC-2 In that scope True/false prompts only folder words (prompts are `targetsOnly`); the other words
  appear only as distractors / board fill; the result's missed and green words are folder words only.
- AC-3 Big folder (≥ playable alone): folder words are drawn first; other words only fill boards or
  refill after the folder words are used (existing `GameDeck` order).
- AC-4 No folder filter: behaviour identical to today (pool = all workspace words as targets).
- AC-5 Whole workspace below 6 words: same empty state and copy as today (`testFewWordsShowEmptyState`
  stays green). No new user-facing strings.
- AC-6 Games still never touch FSRS; knowledge steps go only through `DailyStudyStore.recordGameRound`
  for target words (unchanged path).

## Changes by file

1. `Remember/Stores/GameStore.swift` — add `pool(for:folderID:memberships:)` as above; keep
   `pool(for:)`. Update doc comments.
2. `Remember/Views/Today/TodayView.swift` line ~73 — `games.pool(for: allWords, folderID: selectedFolderID, memberships: memberships)`.
3. `Remember/Views/Games/GamePickerView.swift` and `Remember/Views/Games/GameScreen.swift` — add the
   same folder environment TodayView uses for `folders` and `@Query private var storedMemberships:
   [FolderMembership]`; call `games.pool(for: words, folderID: folders.selectedFolderID,
   memberships: MembershipIndex(storedMemberships))`. Use `selectedFolderID` directly, no
   `userOptions` guard (a stale id yields an empty scope → workspace fallback). GameScreen keeps
   `snapshot = words` (whole workspace) so `finish(poolWords:)` resolves every id.
4. `Remember/Services/UITestSupport/UITestFixtures.swift` — `.wordGames` adds folder "Lesson 1" with
   kot and dom (same membership helper as `basicVocabulary`). Default filter stays "All", existing
   GamesFlowTests unaffected. Update the fixture doc comment.
5. `docs/architecture.md` (games section) — one line: games follow Today's folder filter; folder words
   are targets, the rest of the workspace is filler.

No SwiftData model change, no migration, no new strings.

## Verification

Unit tests in `RememberTests/GameStoreTests.swift` (in-memory context, as neighbouring tests):
- folder of 2 + workspace of 8 → targets = the 2, filler = the other 6, `isPlayable(.trueFalse)` success.
- `folderID == nil` → equals `pool(for: words)`.
- empty folder and unknown folder id → equals `pool(for: words)`.
- workspace total 5 with a 2-word folder → `.notEnoughWords(have: 5, need: 6)`.
- a filler word repeating a folder word's term is dropped (dedupe holds).
- Fixture: extend the existing `testWordGamesFixtureHasEightWordsAndOneDueReviewOneStepFromGreen`
  (`RememberTests/UITestSupportTests.swift:708-715`) to assert folder "Lesson 1" holds exactly
  kot and dom.

E2E (`RememberUITests/GamesFlowTests.swift`, `.wordGames`, `games: .quick`):
- `testSmallFolderGamesMixInOtherWords`: launch, `selectFolder("Lesson 1")`, open picker →
  `gameCard-true_false` hittable; start True/false → assert the first prompt is `dom` (oldest folder
  word, stable order); answer through the quick round; on the result assert the missed/green words
  listed are only folder words (kot/dom). No per-answer checks, no visual asserts.
- Existing `GamesFlowTests` stay green (run the class locally; PR label = the GamesFlowTests shard).

Build: zero-warning build; `scripts/check-localization.sh`; unit tests; GamesFlowTests on the iOS 26 sim.
`xcodegen generate` only if a new file is added (none planned).

Manual: Today with a 2-word folder → play Timed pairs and Memory, boards fill from other words and the
result lists only folder words.

## Risks

- Filler words are shown but never scored: a user may answer a mixed-in word without knowledge credit.
  Intended (keeps "folder practice" honest) but see Open decisions.
- True/false with very few targets repeats the same prompt words often (deck avoids immediate repeats
  only). Acceptable for a 1-minute warm-up.
- Personal bests stay per workspace (not per folder) — a small folder round competes with the
  whole-workspace record.

## Open decisions

- OD-1 "слова с карточек": plan reads this as "other words of the same workspace dictionary". If it
  meant catalog set cards (not yet added words), that needs catalog words as `GameWord`s without a
  `Word` row — larger change, not planned.
- OD-2 Mix always vs only when short: plan always passes the rest of the workspace as filler (simplest;
  big folders are unaffected in practice because targets are drawn first). Alternative: filler only
  when the folder alone is not playable.
- OD-3 Should mixed-in (filler) words also get knowledge steps ("every exercise changes knowledge")?
  Plan: no (filler is never scored, existing design). Yes = promote them to targets after the folder
  words, which changes miss/green lists.
- OD-4 This reverses word-games OD-3 (games always whole workspace). Confirm games should follow
  Today's folder filter at all.

## Decisions

- OD-1: "cards" = the user's other dictionary words (existing GamePool.filler), not catalog sets.
- OD-2: always mix other words in, after the folder's words.
- OD-3: mixed-in words stay unscored; games never touch FSRS.
- OD-4: games follow Today's folder filter (reverses word-games OD-3) — user chose option 1, 2026-12-12.

## Approval

2026-12-12 — approved by user.
