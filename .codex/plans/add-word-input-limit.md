# Add Word: 55-character input limit (lite)

## Goal
User instruction (verbatim): "огнаничь кол-во символов вводимых в экране добавления слова - сделай макс 55 символов".
On the Add Word screen, the source and translation fields accept at most 55 characters (Swift `Character` count).

## Acceptance criteria
- AC-1: Typing or pasting into the source field never leaves more than 55 characters; extra input is dropped (first 55 kept).
- AC-2: Dictation result committed to the source field is cut to 55 characters.
- AC-3: Prefilled `initialText` (AddWordView line ~106, goes through `setSource`) is cut to 55.
- AC-4: Typing or pasting into the translation field never leaves more than 55 characters.
- AC-5: Auto-translation results and picked alternatives are NOT truncated (see Risks); the user can still edit them, and any edit is clamped to 55.
- AC-6: Scanner screen (ScanResultDraft) unchanged. No new user-facing strings.

## Changes
1. `Remember/Stores/AddWordDraft.swift`
   - Add `static let maxTextLength = 55`.
   - `setSource(_:)`: `let new = String(text.prefix(Self.maxTextLength)); let changed = new != sourceText; sourceText = new; if changed { scheduleTranslation() }` (covers commitDictation and initialText; at the limit, extra keystrokes do not reset the translation).
   - Add `func setTranslation(_ text: String) { translatedText = String(text.prefix(Self.maxTextLength)) }`.
   - Leave `translatedText` assignment in `scheduleTranslation` and `select(_:)` unclamped.
2. `Remember/Views/Dictionary/AddWordView.swift` (~line 250): replace `$draft.translatedText` with
   `Binding(get: { draft.translatedText }, set: { draft.setTranslation($0) })`, same pattern as sourceField (~line 199).
   Note: clamping a value that is already over 55 (long machine result) happens only when the user edits it; the edit result is cut to 55. Acceptable.

## Verification
- Unit (`RememberTests/AddWordDraftTests.swift`): 
  - `setSource` with 60 chars -> `sourceText.count == 55` and equals the first 55.
  - `commitDictation` with 60 chars -> 55.
  - `setTranslation` with 60 chars -> 55; with 10 chars -> unchanged.
  - Typing past the limit with an existing translation -> `translatedText` kept, no new fetch.
  - Multi-scalar characters (e.g. "ё" composed / emoji) counted as one character.
- E2E (`RememberUITests/AddWordFlowTests.swift`): add `testSourceInputIsLimitedTo55Characters` using the same fixture/entry as `testAddPolishWordManuallyWithAlternativeTranslation`; type 60 ASCII chars into the source field and into the translation field (one launch); assert only field values have length 55, no waits on translation state. Run locally only `-only-testing:RememberUITests/AddWordFlowTests` on iOS 26 sim.
- Build Remember scheme with zero warnings; `scripts/check-localization.sh` (no catalog changes expected).
- Manual: paste a long sentence into both fields; dictate a long phrase; verify cursor behaves and no flicker.

## Risks
- Typed SwiftUI TextField re-sync after clamping can move the cursor to the end on paste; accepted.
- Long machine translations stay >55 until edited (by design, AC-5). If the product wants a hard cap on saved words, clamp in `scheduleTranslation`/`select` too — decided: no.
- Existing words longer than 55 are untouched (limit applies only to Add Word input; Edit word screen out of scope).

## Decisions
- 2026-12-11: auto-translations and alternatives are not truncated (user).
- Plan-review fixes applied: no translation reset at the limit; E2E covers both fields.

## Approval
- 2026-12-11: approved by user.
