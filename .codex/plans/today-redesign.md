# Today redesign

Status: points 1, 3, 5 done in `feature/today-hero-polish`; point 2 (minimise text) still pending — needs concrete strings from the user.
Source: design experiment `.codex/plans/design-experiment-today/` (v1–v3). The rubric scores there were
self-assessed and were rejected by the user (v2 judged clearly worse); only the feedback below counts.

## User feedback (2026-12-15)

1. **Hero CTA "Continue" is white**, not ink (`appInverseSurface`). Text stays ink.
   - Done: `PrimaryButtonStyle.inverse` = `appOnInverse` fill (#F4F1E8 in both appearances) +
     `appOnAccent` text, 15.3:1. No new token; DESIGN.md updated. Also applies to the empty-day
     "Scan text" button and Games "Play again" (both inside a yellow hero).
2. **Minimise text** across the screen (shorter subtitles, fewer captions). Exception: the
   **streak line stays exactly as it is now**.
3. **Remove the black progress bar in the "Plan for today" hero** (`MarkerProgressBar`,
   `TodayView.swift` `todayHero`). StudyProgressCard stays unchanged.
   - Done. Its accessibility element `todayProgress` ("N of M. Remaining: K") is read by 7 E2E classes
     (StudyPlanFlow, Games, StudyProgress, Quiz, Flashcards, GuidedSession). Move that
     label/value/identifier onto the hero line so the tests keep working.
4. **Keep the folder picker at the top.** Tapping "All folders" keeps today's behaviour: a sheet to
   choose a folder, plus create and reorder (already in `Views/Components/FolderPicker.swift`). No
   new picker; check that create/reorder are discoverable from Today.
5. **Simplified Sets tiles** (title + "N of M") from the mockup, **but keep the icon** of `SetTile`.
   Done: the knowledge bar is removed from the carousel tile; the AX list row (`CatalogSetRow`) keeps it.

## Not accepted

Everything not listed in the feedback above is rejected, including: removing the camera card,
folding Games/Achievements into one list, "≈ N min left", renamed review/new capsules, the v3
white Add FAB, the extra section gap and the word total on the progress card.

## Next

HTML mockup of points 1–5 (light/dark, AX size) → approval → `/ios-feature-flow`.
