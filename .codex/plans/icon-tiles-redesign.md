# Icon tiles: neutral background (direction B)

Mode: lite. Base: 072f33a, clean tree. Mockups: `icon-tiles-redesign/mockups.html`.

## Goal
Feature icon tiles in rows/headers switch from the soft yellow fill (`appAccentSoft`) to the
neutral fill (`appSecondarySurface`) with the same ink glyph, so yellow stays for CTAs,
progress and selection.

## Acceptance criteria
- AC-1: Every row/header icon tile listed below uses `Color.appSecondarySurface`; glyph, size,
  radius unchanged.
- AC-2: Non-tile uses of `appAccentSoft` are unchanged: soft pills/capsules (CatalogIntroCard,
  DailyLoadPicker, GameChrome), state fills (CatalogSetView status, ScannerView saved row,
  TimedPairs selected, AddWordView), Listening replay button, and the large completion/result
  glyphs (TodaySessionView done, Listening/Quiz/Flashcards result) which stay celebratory yellow.
- AC-3: DESIGN.md Iconography and the token table say tiles use `appSecondarySurface`.

## Changes (one token swap per site)
- Views/Today/TodayView.swift:480, 527, 580, 625
- Views/Catalog/CatalogSetView.swift:81
- Views/Components/CatalogTopicList.swift:67, CatalogSetRow.swift:50
- Views/Workspaces/WorkspaceWizardView.swift:126
- Views/Dictionary/WordListView.swift:203 (empty-state tile)
- Views/Account/AccountView.swift:76, 328; FeedbackView.swift:73
- Views/Practice/StudyProgressCard.swift:102
- Views/Games/GamePickerView.swift:79, GamesEmptyStateView.swift:24
- DESIGN.md: line 28 (drop "icon tiles" from appAccentSoft), line 142 (tiles on appSecondarySurface).
  Global rule change, so DESIGN.md edit is allowed.

No shared component extracted: smallest diff is the swap; extraction is a separate refactor.

## Verification
- Build (zero warnings). No logic change → no unit/E2E changes (E2E is functional, not visual).
- Simulator screenshots light/dark/AX of Today and Games picker for visual approval.

## Risks
- Dark: `appSecondarySurface` #2A2823 on card #1F1E19 is a low-contrast tile edge; the glyph
  (#F4F1E8) is high-contrast, so the icon reads. Check in screenshots.
- Ink on #F0ECE1 (light) ≈ 15:1, on #2A2823 (dark) ≈ 12:1 — passes.

## Decisions
- 2026-12-12: user picked direction B (neutral tile).

## Revision (user, at approval)
- Extract a shared `Views/Components/IconTile.swift` and use it at every icon tile, including the
  large completion/result glyphs (TodaySessionView done, Listening/Quiz/Flashcards result) —
  they become neutral too. AC-2 now excludes only pills/capsules, state fills and the Listening
  replay button.
- API (smallest): `IconTile(_ systemName: String, size: CGFloat, font: Font = .title2,
  radius: CGFloat = AppRadius.control, background: Color = .appSecondarySurface,
  glyph: Color = .appInk)`; applies `.fontWeight(.medium)`, frame, continuous rounded background,
  `.accessibilityHidden(true)`. Callers keep their own `@ScaledMetric` size and modifiers
  (e.g. `.opacity`). Padding-based result glyphs pass their size/font so they look as before.
- The private `iconTile` helpers in FeedbackView and StudyProgressCard are replaced by it
  (semantic mastery/warning tiles pass background/glyph).
- DESIGN.md §Components gets one line for IconTile.

## Approval
2026-12-12 — approved by user (with the revision above).
