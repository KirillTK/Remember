# DESIGN.md — «Маркер»

## 1. Purpose and how to use it

This file holds the global visual rules of Remember: warm paper,
ink type, highlighter yellow used only as a fill. Read it before any UI or visual work.
It contains tokens, global rules and shared primitives only. Screen and feature specs live in
the plan (`.codex/plans/`) and in code; do not add them here.
Plan files in `.codex/plans/` are history; this file is current. Values here equal
`Remember/Theme/Theme.swift` exactly (`ThemeTests` enforces the colour table).
Views use semantic tokens only: no hex, `Color.yellow`, `.white` or `.black` (the only exceptions are
camera-overlay colours in ScannerView and shadow colours of floating elements).

## 2. Colour

| Token | Role | Light | Dark |
|---|---|---|---|
| `appBackground` | page/paper | #FAF8F2 | #141310 |
| `cardBackground` | grouped cards, rating/option buttons | #FFFFFF | #1F1E1A |
| `appInk` | primary text/icons | #1C1B17 | #F4F1E8 |
| `subtleText` | secondary text/metadata | #6B675C | #A8A293 |
| `appBorder` | hairline dividers, card edge | #E7E2D5 | #2E2C26 |
| `appSecondarySurface` | neutral fill: unselected chips, capsules, inputs, round buttons | #F0ECE1 | #2A2823 |
| `appAccent` | accent fill only: primary button, hero cards, selected chip, unlocked tile, Add FAB | #FFD43B | #FFD43B |
| `appOnAccent` | on-accent: text/icons on appAccent | #1C1B17 | #1C1B17 |
| `appAccentText` | accent foreground: accent-coloured text/icons on paper/card | #8A6A00 | #FFD43B |
| `appAccentStrong` | control tint: TabView, progress fill, checkmarks | #1C1B17 | #FFD43B |
| `appAccentSoft` | soft yellow surface: soft pills and chips | #FFF3BF | #3A3318 |
| `appInverseSurface` | ink surface: CTA inside a yellow hero, dark hero cards, banners, pills | #1C1B17 | #1C1B17 |
| `appOnInverse` | text on appInverseSurface (appAccent also allowed) | #F4F1E8 | #F4F1E8 |
| `appCardEdge` | 1 pt card edge stroke (not a shadow) | #E7E2D5 | #2E2C26 |
| `appRingTrack` | knowledge ring track (graphic) | #CDC5B0 | #46423A |
| `appInverseEdge` | 1 pt edge of inverse surfaces (hero, banner) | #1C1B17 | #3A372F |
| `appMastery` | Легко / success | #25704C | #8BD3A8 |
| `appMasterySurface` | correct-answer surface | #E3F1E8 | #1C3125 |
| `appError` | errors, Не помню | #B3261E | #FF8A80 |
| `appErrorSurface` | wrong-answer surface | #FCE8E6 | #3B1D1A |
| `appWarning` | warning text | #7C4C17 | #F4C787 |
| `appWarningSurface` | warning surface | #FBEFDB | #43311D |
| `appCaution` | amber, graphics only (Трудно ring arc), never text | #C77700 | #FFA94D |
| `appLearning` | learning state in bars, dots and the knowledge ring; graphics only, never text | #B8860B | #FFD43B |
| `appSuccess` | alias of `appMastery` (never the brand yellow) | — | — |

Dynamic pairs are defined as `Palette` `UIColor` constants; `Color` statics wrap them.

### Verified contrast (WCAG)

| Pair | Ratio | Use |
|---|---|---|
| ink #1C1B17 on yellow #FFD43B | 12.1 | on-accent text |
| yellow #FFD43B on paper #FAF8F2 | 1.34 | forbidden as text, tint or thin stroke |
| ochre #8A6A00 on paper / white / soft #FFF3BF | 4.77 / 5.07 / 4.54 | accent foreground |
| subtle #6B675C on paper | 5.32 | secondary text |
| dark: yellow on bg / card | 13.0 / 11.7 | dark accent foreground |
| dark: subtle #A8A293 on card | 6.56 | secondary text |
| error #B3261E on white | 6.54 | error text |
| mastery #25704C on paper / masterySurface / secondarySurface | 5.65 / 5.15 / 5.08 | success text |
| amber #C77700 on paper | 3.26 | ring graphic only, never text |
| honey #B8860B on card / paper | 3.25 / 3.06 | learning graphics only, never text |
| dark: honey #FFD43B on card | 11.7 | learning graphics |

Text pairs must reach 4.5:1, graphics 3:1 (ring track and inverse edge 1.5:1), in both appearances.
Ochre on `appSecondarySurface` is below 4.5: icons and large text only.

### Colour usage rules

1. `appAccent` is fill or background only. Never `.foregroundStyle`, `.tint`, an SF Symbol colour or a thin stroke on light surfaces. Single exception: ScannerView's selection stroke over the camera photo.
2. Content on `appAccent` uses `appOnAccent`. Content on `appInverseSurface` uses `appOnInverse` or `appAccent`.
3. Accent-coloured text and icons use `appAccentText`.
4. Controls, progress fills, checkmarks and tab selection use `appAccentStrong`.
5. One accent. At most one `appAccent` primary button per screen state; selected chips and the FAB are selection/floating actions. Content text stays ink.
6. State is never colour-only: ring fill amount, ✓/✕ icons and text, lock glyph and "Получено", `.isSelected` trait and weight.
7. `appCaution` only for the ring arc; `appLearning` graphics only (its light value is 3.06–3.25:1, so never text). The `appRingTrack` "new" segment of the Progress bar is a track-like graphic: the counts beside it are text. Semantic colours keep their meaning everywhere; success is `appMastery`, never the brand yellow.

Forbidden pairs: `appAccent` as text/icon on paper or card; `appInk` or `subtleText` on `appAccent` in dark mode (use `appOnAccent`); `appCaution` or `appLearning` as text.

## 3. Typography

SF Pro, text styles only. Custom sizes use `@ScaledMetric`. No fixed text point sizes.

| Use | Spec |
|---|---|
| Root screen titles | system large title; pushed screens inline |
| Hero number | `@ScaledMetric(relativeTo: .largeTitle)`, heavy, `.monospacedDigit()`, `.contentTransition(.numericText())` |
| Card word (flashcard, game card) | `WholeWordText`, never split mid-word |
| List word | `.title3.weight(.bold)`, wraps |
| Secondary / metadata | `.subheadline` or `.footnote`, `subtleText` |
| Card/tile title | `.headline` |
| Section header / kicker | `.footnote.weight(.bold)`, uppercase, tracking 0.6, `subtleText` |
| Buttons | `.body.weight(.bold)` |
| Chips | `.subheadline.weight(.semibold)`; selected `.bold` |
| Counts | `.monospacedDigit()` |

Hierarchy comes from weight and size; metadata uses `subtleText`; no coloured body text.

## 4. Spacing and radii

`AppSpacing` (4-pt grid): xxs 4, xs 8, s 12, m 16, l 20, xl 24, xxl 32.
`AppRadius`: control 12 (icon tiles, inputs, option rows), button 16 (primary buttons, FAB),
card 18 (grouped cards, mode tiles), hero 24 (Today/Achievements hero, prompt cards), flashcard 28.

- Shapes use `RoundedRectangle(style: .continuous)`; chips use `Capsule()`.
- Side margin 20, section gap 20.
- `cardStyle` = `cardBackground` + 1 pt `appCardEdge` stroke, no shadow. Shadows only for floating elements (FAB, banner).
- Open lists keep hairline `appBorder` separators; cards are for groups and hero blocks.
- Touch targets are at least 44x44 pt.
- At accessibility sizes, horizontal rows stack vertically and chip rows scroll horizontally.

## 5. Shared components

Reusable primitives in `Views/Components` and `Theme/`. Screen-specific layouts are not listed.

| Component | Rule |
|---|---|
| `PrimaryButtonStyle(kind:)` | full width, min height 50, radius button. `.accent` yellow + `appOnAccent` (one per screen state); `.inverse` only inside a yellow hero (`appOnInverse` fill + `appOnAccent` text, 15.3:1); `.ink` / `.card` neutral (sign-in, answer buttons). Pressed: scale 0.97 (opacity only with Reduce Motion) |
| Secondary action | system `Button`, `appAccentText`, min 44 pt; no custom secondary button |
| `chipStyle(isSelected:)` | capsule, 44 pt hit frame; selected yellow + `appOnAccent`, else `appSecondarySurface` + `appInk`; callers set no colours |
| `cardStyle()` | `cardBackground` + 1 pt `appCardEdge`, no shadow |
| `IconTile` | square tile, `appSecondarySurface` + ink medium glyph, hidden from accessibility; callers pass the `@ScaledMetric` size, font and radius; semantic fills via `background`/`glyph` |
| Tile row | 32–48 pt `@ScaledMetric` `appSecondarySurface` tile with an ink glyph, `.headline` title, `subtleText` subtitle, `chevron.right`; tile stacks above text at AX |
| `MarkerProgressBar`, `ProgressSegmentsBar`, `StepCapsules` | capsules, hidden from accessibility (callers supply label/value), `.snappy(0.3)` change, none with Reduce Motion |
| Knowledge ring | `appRingTrack` track, 25/50/75/100 % arc in error / `appCaution` / `appLearning` / `appMastery` |
| `FloatingActionButtons` | Add (yellow) + Scan (card), bottom trailing, floating shadow; scroll content uses `.floatingActionsBottomMargin()` |
| Banner / `UndoBanner` | `appInverseSurface` + 1 pt `appInverseEdge`, `appOnInverse` text, floating shadow |
| Pronounce button | 44 pt circle, `appSecondarySurface`, ink `speaker.wave.2` |
| `SignInButtons`, `AuthErrorLine`, `DailyLoadPicker`, `.accountToolbarButton()`, `.workspaceTitleMenu` | shared across screens; follow the rules above |

A component goes to `Views/Components/` only when two or more screens use it.

### Patterns

- **Copy:** English source strings and Russian translations in `Localizable.xcstrings`; English “…”, Russian «…».
- **Recoverable errors:** calm `info.circle` `.footnote` in `subtleText`, no red. `appError` only for failed saves and destructive actions.
- **Secondary actions on chips/cards:** tap = primary action, long press = `.contextMenu`; each menu action is also an `accessibilityAction`.
- **Practice and game screens** hide the tab bar.
- **Empty states:** 64 pt `appSecondarySurface` tile with an ink outline symbol, `.title3.bold` title, `subtleText` body, optional text action; fill the height in a `ScrollView` and clear floating buttons.
- **Answer feedback:** `appMasterySurface` / `appErrorSurface` + `checkmark.circle.fill` / `xmark.circle.fill` + text, never colour only.

## 6. Iconography

SF Symbols only, outline names, `.fontWeight(.medium)` on standalone images; `Label` icons follow
their text style; sizes from text styles or `@ScaledMetric`. Monochrome by default. Filled variants
only for state (selected tab, unlocked achievement, answer result). Feature icons on `appSecondarySurface`
tiles with an ink glyph (`IconTile`). One symbol keeps one meaning across the app:

| Meaning | Symbol |
|---|---|
| Add / scan text | `plus` / `text.viewfinder` |
| Recoverable hint / inline error | `info.circle` / `exclamationmark.circle` |
| Pronounce | `speaker.wave.2` |
| Hard word / warning | `exclamationmark.triangle` |
| Correct / wrong | `checkmark` / `xmark` (filled `.circle.fill` for answer state) |
| Navigation / menu | `chevron.right` / `chevron.down` |
| Close / retry / edit / delete | `xmark` / `arrow.clockwise` / `pencil` / `trash` |
| Account | `person.crop.circle` |

## 7. Motion and haptics

Every animation is 0.2–0.35 s `.snappy`/`.smooth`, never blocks the next action, and has a Reduce
Motion branch (usually opacity only or no animation). Counts use `.contentTransition(.numericText())`.
No animation under the finger in lists. Feedback delays are cancellable view tasks.

Haptics via `.sensoryFeedback` only: `.selection` for choices and ratings, `.success`/`.error` for
answers, light impact for a saved word (`WordSavedHaptic`) and an achievement banner. None on scroll,
flip, navigation or generic taps.

## 8. Accessibility checklist

- Dynamic Type up to AX5 without clipping; long words wrap.
- VoiceOver: localized labels (en, ru, pl, uk, de, es), decorative images hidden, grouped rows combined, custom controls with `.isButton`/`.isSelected` traits and named actions.
- Light and dark both designed; Increase Contrast keeps pairs readable.
- No colour-only state; touch targets at least 44 pt; reveal and answer actions are buttons, not tap gestures.
- Reduce Motion branch for every animation.

## 9. Competitors: borrow and do not copy

Borrow: one clear daily goal and next action (Lingvist), one large word per card (Vocabulary), short sessions with haptics (Drops),
visible word strength via ring (Busuu), friendly headings and bottom sheets (Promova).
Do not copy their palettes, illustrations, mascots, upsell screens, streak pressure or layouts one-to-one.

## 10. Change procedure

1. Edit this file only for a new or changed token, global rule or shared component;
   change `Theme.swift`, this file and `ThemeTests` in the same diff.
2. Feature and screen specs go to the plan's `## Design spec`, not here.
3. New visual decisions go to the user via an HTML mockup and approval before code.
4. Finish with the review rubric in `.claude/skills/mobile-ios-design/SKILL.md`.
