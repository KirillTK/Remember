# TODO: guided learning (tester feedback 2026-11-28)

Tracker for the work from [feedback-roadmap.md](feedback-roadmap.md) (feedback, decisions, phase
details). Tasks are done in separate chats; this file is the shared context. Update it in the same chat
that changes a task's state (tick boxes, add branch/PR/plan links, note new decisions).

**Starting a new chat:** "Read .codex/plans/feedback-todo.md and feedback-roadmap.md, take task <N>."

## Process

- **Small tasks** (Phase 0, Phase 1, content scripts): implement directly, no `/ios-feature-flow`.
  Write unit tests where logic changes, build with zero warnings, run unit tests locally, run
  `/code-review`, open a PR. **Do not run E2E locally**: CI runs the full suite on the PR; watch it.
- **Large tasks** (Phases 2, 3, 4): first design with `/mobile-ios-design` (HTML mockups, then the user
  approves), then `/ios-feature-flow <link to this task + approved design>`. Its plan goes into
  `.codex/plans/<slug>.md` and is linked below.
- Branches `feature/<slug>` / `fix/<slug>` from `main` (after `feature/fsrs-review-log` is merged).
- Every new string: en + ru. Never lose stored words.

Status: `[ ]` todo · `[~]` in progress · `[x]` done.

## MVP / release (next, user 2026-12-02) · in this order

Goal: a small closed beta (TestFlight), then App Store. Items are separate tasks/chats; size in brackets.

1. [x] **App Store blockers** (small–medium; marked done 2026-12-12, PRs #35–#37 and #62 merged):
       - [x] in-app account deletion (guideline 5.1.1(v)): PR #35, plan [account-deletion.md](account-deletion.md);
         Edge Function `delete-account` deployed (verify_jwt) and migration `20261203120000_drop_workspace_backups`
         applied 2026-12-03 (history version aligned; advisors: nothing new; no-token smoke test → 401)
       - [x] `PrivacyInfo.xcprivacy` (PR #36); privacy policy + support pages on GitHub Pages (PR #37;
         Pages enabled 2026-12-04 from `main` /docs: https://kirilltk.github.io/Remember/, `privacy.html`, `support.html`);
         - [x] **support email** (rememberflashcardapp@gmail.com, PR #62): replaced the `CONTACT_EMAIL` placeholder in `docs/support.html`,
           `docs/privacy.html`, `docs/ru/support.html`, `docs/ru/privacy.html` (before the URLs go to App Store Connect);
         [x] app icon: variant B "yellow background" approved 2026-12-05 ([app-icon/stack-variants.html](app-icon/stack-variants.html)),
           light/dark/tinted in `AppIcon.appiconset`, branch `feature/app-icon`;
         [x] unofficial Google Translate endpoint (guideline 5.2.2 risk): Google translation removed, minimum iOS 18
           ([beta-disable-google-ios18.md](beta-disable-google-ios18.md)); next step translation-providers.md
       - [x] Sign in with Apple token revocation on deletion (implemented, plan [apple-token-revoke-on-delete.md](apple-token-revoke-on-delete.md); `.p8` secrets set and deployed, confirmed by the user 2026-12-12), `PrivacyInfo.xcprivacy`
       + App Privacy labels (entered/scanned text goes to external translation services; signed-in users send
       content-free diagnostics), privacy policy and support URLs. Needed for App Store, not for TestFlight
2. [x] **Feedback form** (small) · branch `feature/feedback-form` · plan [feedback-form.md](feedback-form.md) · merged PR #42: Account › «Обратная связь» — text + category, sent to a Supabase table with
       RLS (like `app_logs`) or mailto; no user text in logs. Migration `20261204120000_feedback` applied
       2026-12-04 (history version aligned; advisors: nothing new). `delete-account` v2 (feedback-file cleanup)
       deployed 2026-12-04 (verify_jwt; no-token smoke test → 401)
3. [x] **Monthly streak calendar** (medium, design first): Account shows a month calendar of days when the
       daily plan was done. Today only streak counters exist (`AchievementLedger`: current/longest/last day)
       and today's `DailyActivity`; there is no per-day history → add a per-day record (plan done, counts),
       synced so a reinstall keeps it; past study days can be partly rebuilt from review logs
       - Design approved 2026-12-05: direction A (two stat cards current/best + month card with ‹ ›; plan done =
         yellow circle, studied-only = dot under the number; compact one-line legend (dot vs circle);
         AX = list of marked days):
         [streak-calendar/mockups.html](streak-calendar/mockups.html); plan: [streak-calendar.md](streak-calendar.md);
         branch `feature/streak-calendar`, merged PR #45. Migration `20261205120000_study_days` on Supabase (checked 2026-12-05: RLS + 3 policies, both triggers, no anon grant); advisors: nothing new
4. [ ] **Closed beta via TestFlight** (setup): paid Apple Developer Program, App Store Connect record, release
       build points at the production Supabase project, Apple/Google sign-in configured for the bundle id,
       `ITSAppUsesNonExemptEncryption = NO`; external group with a public link; collect feedback (TestFlight
       screenshots + item 2). Before it: native-speaker pass on A1/A2 glosses (Content track) and the manual
       device checks of the games (Phase 6)
5. [ ] **Paywall** (medium): StoreKit 2 (subscription or one-time), switched on after the beta. Ads: open
       decision — assistant recommends none for MVP (retention, ATT/consent/SDK privacy work); if ads come,
       the subscription removes them
6. [ ] **Store launch** (content): App Store screenshots (6.9" required; can be automated like the game
       screenshots), 15–30 s preview video, en/ru texts and keywords, then submit for review

## Phase 0 — Camera access (small) · branch `feature/camera-access` · [x] merged

- [x] Scan button: `camera.viewfinder` icon + visible "Scan" / «Сканировать» label (44 pt, VoiceOver)
- [x] Home Screen quick action "Scan text" → opens the scanner (unit test for routing; E2E via
      `UITEST_QUICK_ACTION`). Dynamic item: appears after the first launch; skipped while a sheet is open
- [x] Count taps from scan to saved word: scan button → tap a line → tap word chip (saves) → Done =
      4 taps for one word, +1 per extra word. Already minimal; no change
- [x] /code-review (done, fixes applied) → PR → CI green → merged
- Manual: camera/OCR on a device; long-press icon → "Scan text" on a device. PR: #17

## Phase 1 — Narrow languages (small) · branch `feature/narrow-languages` · [x] merged

- [x] Selectable studied languages: pl, en, de. Translation: ru, uk, en. No same-language pairs
      (`Language.studyOrder` / `translationOrder`; en ← en stays disabled in the wizard)
- [x] Sync validation still accepts every existing code; legacy workspaces load and keep their words
      (`Language.all` / `LanguageCodes.supported` unchanged, so no provider mapping is removed)
- [x] Legacy pairs cannot be created anew: the wizard is the only create path (the workspace manager
      opens it too). A soft-deleted legacy pair keeps its languages listed so its words can come back
      (`WorkspaceWizardChoices.studyLanguages` / `translationLanguages(for:)`)
- [x] Unit tests + E2E picker check (CI) → /code-review (done, fixes applied) → PR → CI green → merged
- PR: #18 (base: feature/camera-access)

## Phase 2 — Onboarding wizard and study plan (large) · branch `feature/onboarding-plan` · [x] merged

- [x] Design (`/mobile-ios-design`): wizard sign-in (skippable) → studied → translation → daily load;
      Account "Study plan" (one row "Per day"). Approved 2026-11-28 (direction A):
      [onboarding-plan/mockups.html](onboarding-plan/mockups.html)
- [x] `/ios-feature-flow` plan: [onboarding-plan.md](onboarding-plan.md) (approved 2026-11-28)
- [x] Implementation: `dailyMinutes` on Workspace + migration/RLS/DB test; gate with sign-in step; daily
      new-word goal (not a cap, D9) + backlog rule; Account section. Existing pairs without a stored plan use the 10-minute default (no plan card; user 2026-11-28). Migration applied to Supabase 2026-11-28 (advisors: no new issues)
- [x] PR → CI green → merged. PR: #19

## Phase 3 — Today home screen (large) · branch `feature/today-screen` · [x] merged

- [x] Design: tabs Today · Dictionary (Practice merges into Today), one Start button, progress,
      achievements; Dictionary empty state. Approved 2026-11-29: direction A as drawn (day card, camera
      card under it, modes as a compact list, empty and done states; ✓/✕ badges leave the hero) plus
      floating + and icon-only scan (`text.viewfinder`) on both tabs, always visible. [today-screen/mockups.html](today-screen/mockups.html)
- [x] `/ios-feature-flow` plan: [today-screen.md](today-screen.md) (approved 2026-11-29); final design
      [today-screen/final.html](today-screen/final.html)
- [x] Implementation + E2E (TodayFlowTests on existing fixtures; "no plan" fixture obsolete since Phase 2).
      Build clean, 839 unit tests green, affected E2E classes green locally, reviews done
- [x] PR → CI green → merged. PR: #21

## Phase 4 — Word-set catalog (large) · branch `feature/word-catalog` · [x]

- [x] Design: approved 2026-11-29 ([word-catalog/mockups.html](word-catalog/mockups.html)): new-word
      card A (open intro card inside the Today session: word, translation, example, topic; accent
      "Learn" + text "I already know this" with a 4 s undo banner; "Learn" brings the word back as a recall
      card later in the same session); "I know it" saves the word as learned with a long interval;
      topic folders as a separate "Sets · A1" section in the folder sheet (topic icon, not renamable,
      deletable without deleting words); topic picker in Account › Study plan › "Topics" and as wizard
      step 4 of 5 (between translation and daily load, only for pairs with a catalog, empty = all topics)
- [x] `/ios-feature-flow` plan: [word-catalog.md](word-catalog.md) (approved 2026-11-29)
- [x] Implementation: concept-based bundled catalog (27-concept sample, all pl/de/en × ru/uk/en pairs),
      planner + intro cards + deferred-undo "I know it", `catalogEntryID` / set folders / workspace topics
      (+ migration and DB test), system topic folders (auto-filled, not deletable), topics in Account and
      wizard, `scripts/check-catalog.sh` in CI. Build clean, 918 unit tests green, 40 affected E2E green
      locally, reviews done. Level step + Account row still wait for A2 content
- [x] PR → CI green → merged 2026-11-29. PR: #23
- [x] Migration `20261129120000_word_catalog` applied to Supabase (history version aligned with the
      file); security/performance advisors: nothing new
- [ ] User reviews the sample ru/uk glosses and examples (Resources/Catalog) — moved to the follow-up

## Phase 4b — Catalog sets follow-up (large) · branch `feature/catalog-sets` · [x] merged

- [x] Design: chosen 2026-11-29 ([catalog-sets/mockups.html](catalog-sets/mockups.html)): every topic
      set is always visible ("Sets · A1" in the folder sheet, "3 of 6 in dictionary", empty ones too);
      a set opens its own screen (A: header with progress + "Learn set", all words with text status
      new / learning / known); "Learn set" runs intro cards of that topic, then its due words; a
      Today carousel of set tiles under the plan card (T1: selected topics first, "All ›")
- [x] Plan split: new-word slots of the daily plan are shared 50/50 between catalog entries and the
      user's own never-reviewed words; a side that runs short gives its slots to the other
- [x] `/ios-feature-flow` plan: [catalog-sets.md](catalog-sets.md) (approved 2026-11-29)
- [x] Implementation + E2E: virtual set rows, Set screen + preview, «Наборы» list, Today carousel (list at AX
      sizes), "Learn set" sessions, 50/50 split via `DailyStudyStore.todayPlan`/`sessionPlan`, full-bar fix in
      folder progress. Build clean, 986 unit tests green, 27 affected E2E green locally, reviews done
- [x] PR → CI green → merged. PR: #24

## Content track · branch `feature/catalog-a1-content` (merged, PR #25) · [~]

- [x] Catalog JSON format agreed (concept-based, see decision log 2026-11-29)
- [x] A1 for every pair at once (user 2026-11-30): 391 concepts, pl/de/en terms × ru/uk/en glosses,
      parallel examples; the 27 sample ids kept. Four new topics: basics, time, shopping, leisure
      (WordCategory + icons + en/ru titles, `check-catalog.sh`, migration
      `20261130120000_catalog_topics_more` + DB test). Ranks spread every topic evenly over the order.
      Build clean, unit tests green, catalog/localization/DB checks pass
- [~] A1 translation review (`/catalog-translation-review`, branch `fix/catalog-a1-review`, 2026-12-01):
      all 391 concepts × 6 files read; 0 high, 4 medium + 1 low applied (ru `есть, съесть`,
      `уставший, усталый`; uk `добрий, хороший` + its example, `Ці ліки дуже хороші`). Native-speaker
      pass by the user is still the final gate
- [x] Migration `20261130120000_catalog_topics_more` on Supabase (checked 2026-12-01); advisors: nothing new
- [x] PR → CI green → merged (PR #25)
- [x] A1 review merged (PR #30)
- [x] Polish/English/German A2 (branch `feature/catalog-a2-content`, merged PR #31): 381 concepts, all pairs (pl/de/en × ru/uk/en),
      small-task path. One set per topic: A2 words join the topic's `a1.<topic>` set after the A1 words
      (user 2026-12-01); the level stays in the JSON for a later split. No same-term concepts inside a pair
      (term match would mark the other one met); old A1 ones left: de `sie`, `gut`, `groß`, `morgen`.
      Level step (D7) stays a separate design task
- [~] A2 translation review (`/catalog-translation-review`, branch `fix/catalog-a2-review`, 2026-12-01):
      381 concepts × 5 files read (en is the pivot); 0 high, 6 medium + 1 low applied (ru aspect pairs
      `случаться, случиться`, `пользоваться, воспользоваться`, `изменять, изменить`; uk `користуватися,
      скористатися`, `хочеться пити` + example, `одружений, заміжня`). Open: uk `відбуватися, статися`
      (pair unverified), ru/uk gloss clashes `с`/`з` (since/with), `что`/`що` (that/what). Native-speaker
      pass by the user is still the final gate
- [x] Automated checks without paid linguists (2026-12-12): `lt_check.py` (LanguageTool, grammar of
      examples) and `wikt_check.py` (Wiktionary translation tables, meaning) in the review skill. English
      switched to American (color, apartment, movie, store, fall, Mom…; ids unchanged). Fixed: uk
      `з грилю` → `з гриля`; soon: pl `zaraz` → `niedługo`, de `gleich` → `bald`. Kept on purpose: uk
      `парковка` (colloquial but in dictionaries), de `das Glatteis`/`der Stadtplan`, pl `zdenerwowany`
      (avoid clashes with ice cream / card / bad). Native-speaker pass via beta testers is still open
- Sources: see roadmap › Content sources.

## Phase 6 — Word games, Elevate-style (large) · branch `feature/word-games` · [x] merged (PR #33)

- [x] Design chosen 2026-12-02: entry C (dark «Разминка» card under the camera card), result R2 (yellow
      card + last-7 chart): [word-games/mockups.html](word-games/mockups.html)
- [x] `/ios-feature-flow` plan: [word-games.md](word-games.md) (approved 2026-12-02, Revision 6). User 2026-12-02: games
      move the knowledge ring ±0.25 per answer (FSRS untouched); words that turn green in games count toward
      today's plan until it is done, beyond that as over-fulfilment; a finished game counts for the streak;
      «Разминка» achievement in this batch; rounds are host-agnostic for a later Today-plan integration
- [x] Migration `20261202120000_words_game_tier` applied to Supabase 2026-12-02 (history version aligned
      with the file; columns and CHECK constraints verified); security/performance advisors: nothing new
- [x] Implementation: Services/Games (3 engines, pool/deck, clock, records), GameStore + GameRoundSession,
      knowledge ±0.25 (synced counter), plan credit (sticky till midnight), misses lead the next batch,
      «Разминка» achievement, Today card + picker + games + R2 result, GamesFlowTests (5). Build clean,
      1229 unit tests green, 32 affected E2E green locally, reviews done; screenshots approved 2026-12-02
      after copy fixes («Изучили N слов», «На повтор: N», no picker hint, chart from the 2nd result)
- [x] Device feedback 2026-12-02: True/false without a per-prompt window, explicit result card (✓ 0.6 s /
      ✕ with the right pair 1.5 s, tap skips), boards fill the height up to a cap and are centred
- [x] PR → CI green → merged. PR: #33
- Manual (device): haptics, swipe feel, VoiceOver walk-through, Reduce Motion, AX5 Timed pairs live,
  background pause mid-round

Short 60–90 s rounds that each train one skill, with score, personal best and rising difficulty
(reference: Elevate). Brainstorm 2026-12-01.

**First batch (chosen 2026-12-01, language-agnostic: any pl/en/de × ru/uk/en pair, current data is enough):**

- [x] "True / false": a "word — translation" pair, swipe right/left; tempo rises, streak multiplier;
      wrong pairs come from other words' translations
- [x] "Timed pairs": two columns of 5, a matched pair is replaced by a new one; score for speed,
      penalty for a mistake
- [x] "Memory": flip cards, find word ↔ translation pairs; calm, no timer

**Games and FSRS (decided 2026-12-01: hybrid, option 3).** (1) a game result grades the card (risk: speed answers and 50 %
guessing make noisy grades); (2) reinforcement only, schedule untouched (score, achievements, "over
plan"); (3) hybrid, recommended: no "Good" from games, but a missed word becomes pending and comes
back in the next Today batch.

## Post-MVP — tasks and ideas

Not needed for the MVP; pick up after the release.

**Tasks**


- [ ] App Intent "Scan text" + Control Center / Lock Screen control (iOS 18, `#available`), Action button
- [ ] Placement mini-test for "I don't know my level"
- [ ] More levels/pairs; topic picker after onboarding
- [ ] Level step in the wizard + Account row (D7; A2 content exists, needs design)
- [ ] Games in the Today plan: a game stage in the guided session / daily workout (extension points in
      word-games.md › Future: Today plan integration)
- [x] **"Learned" vs knowledge ring mismatch (open problem, no decision yet; user 2026-12-02).**
      Two independent measures of "knowing a word" disagree:
      - Progress card «выучено / учу / новые» (`StudyProgress.stage`, `StudyProgress.swift:32`): learned =
        FSRS `intervalDays >= 21` (`learnedThresholdDays`); learning = reviewed, shorter interval; new = never
        reviewed. Also drives folder/set progress bars and hard words (`isHardWord`).
      - Knowledge ring (`KnowledgeProgressService`, tier 0–3, `word.knowledgeTier`, synced): recent answer
        quality. A flashcard grade sets it directly (Не помню → 0 … Легко → 3); quiz/listening move it ±1;
        from Phase 6 games move it ±0.25 (local quarter-step counter).
      - Achievement «Знаток» counts mastered words by ring tier 3 (`Achievements.swift:70`), the Progress
        card by interval, so the app shows two different "learned" counts.
      Symptoms: one «Легко» on day 1 makes the ring green while the word is still «учу»; a learned word
      (interval ≥ 21) with a fresh miss shows a red ring.
      Options discussed (not chosen): (a) learned = ring at max (simple, one measure; easy to inflate in
      one evening, counts jump and drop); (b) keep both but rename/explain them; (c) learned = ring at max
      where the top tier needs correct answers on different days (ring capped at 2 within one day), used
      everywhere (ring, Progress card, achievements, game plan credit). Assistant leaned to (c).
      Coupling: Phase 6 games credit today's plan with words that reach ring tier 3 in games
      (word-games.md, D4/OD-13); whatever is decided here should go through one shared "is learned"
      function so the game credit follows it.
      Resolved 2026-12-06: learned = ring tier 3; a flashcard Good/Easy lifts to 2, or to 3 from tier 2 (no day cap). See .codex/plans/unify-learned-measure.md

**Ideas: more word games** (brainstorm 2026-12-01)

- Spelling: "Diacritics" (`zolw` → `żółw`, `ż/ź/rz`; Polish-specific); "Build the word" from
  shuffled letters with diacritic decoys
- Listening: "Hear fast" (a game wrapper over Listening, shrinking answer time); "Minimal pairs"
  `sz/ś`, `cz/ć`, `rz/ż`, `ę/en` (curated lists)
- Grammar (needs data the catalog lacks): gender sort ten/ta/to; aspect pairs `robić ↔ zrobić`;
  cloze in a sentence (needs examples)
- For Russian speakers: "False friends" (`uroda` = красота, `dywan` = ковёр…; curated list)
- Meta layer: a daily workout of 3 games picked for weak skills; skill profile (recognition,
  spelling, listening, speed) with weekly growth; personal bests and adaptive difficulty per game;
  hook into Achievements

## Decision log

- 2026-12-02: MVP scope: App Store blockers, feedback form, monthly streak calendar, TestFlight beta,
  paywall (after the beta), store launch. Everything else is post-MVP (tasks and ideas). Ads: open.

- 2026-12-01: A2 sets: one set per topic with A1 and A2 mixed (A1 first); levels split in the UI later.
- 2026-12-01: Content track next: A1 review first, then A2 (~400 concepts, all pairs, small-task path).
  Games vs FSRS: hybrid (no "Good" from games; a missed word becomes pending for the next Today batch).
- 2026-12-01: Word games: first batch is True/False, Timed pairs, Memory (all work for every
  language pair); Diacritics is out of the first batch as Polish-only. Games-vs-FSRS still open.

- 2026-11-30: A1 content ships for all pairs in one go; topics grow from 8 to 12 (basics, time,
  shopping, leisure). New ids only, never renamed; Other stays for user words.

- 2026-11-29: Catalog words match across languages: one shared concept list (stable concept id, level,
  topic, order) with per-language terms/examples and per-translation-language glosses; a pair joins
  them by concept id, so pl/de/en learners get the same words in the same order and `catalogEntryID`
  is the concept id. Grammar such as German articles or Polish aspect lives inside the term
  ("der Apfel"), not as extra entries.
- 2026-11-29: Phase 4b: sets show the whole catalog topic, a catalog word becomes a dictionary Word only
  when met ("Learn" / "I already know this"); nothing is copied up front. Supersedes Phase 4's
  "set folder appears with its first word" and "catalog fills only free plan slots" (now 50/50).
- 2026-11-29: Phase 4 design approved (see Phase 4). Reverses D8: the wizard gets a topics step (only
  for pairs with a catalog). Topics still only reorder new words (selected first, then the rest).

- 2026-11-28: soft sign-in; studied pl/en/de; translation ru/uk/en; plan settings per pair; daily load
  5/10/20/30 min → 5/10/20/30 new words; no new words when due > 3× limit; Practice merges into Today;
  large tasks need design approval first; small tasks skip local E2E.
- 2026-11-29: Phase 3 design A approved with floating buttons: Today keeps the camera card under the
  day card, and + / scan float on both tabs. The scan FAB drops its text label (reverses Phase 0's
  visible label; VoiceOver label stays) and uses `text.viewfinder`.
  Ready-made word sets per pair stay Phase 4 + content track.
- 2026-11-28: Phase 2 design A approved; wizard has no level and no topics step (level comes in Phase 4
  with A2 content; catalog topics reuse `WordCategory`). Plan on Workspace = `dailyMinutes` only for now.
- 2026-11-28: D9 daily load is a goal, not a cap: unlimited learning, the plan drives the day's progress
  and future notifications; "Keep going" after the goal.
