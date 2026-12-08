# Add Word: drop privacy note, align speaker button (lite)

Base: 21746c5; pre-existing changes: `.codex/plans/feedback-todo.md`, `Remember/InfoPlist.xcstrings`.

## Goal
Clean up the New word sheet: remove the speech/translation privacy caption and stop the
pronounce button from sitting alone in an empty row at the bottom of the translation card.

## AC
- AC-1: The caption "Speech may be processed on Apple servers…" no longer appears in AddWordView.
  Its Localizable.xcstrings entry is removed. The Info.plist speech usage string stays (system prompt).
- AC-2: The pronounce button sits on the same row as the translation field, vertically centered,
  right-aligned; it appears only when a translation exists (as today).
- AC-3: Dictation stops by itself after ~2 s of silence (no new recognition result), then
  finalizes exactly like tapping stop (commit text, or "wasn't recognized" if nothing was said).

## Changes
- `Remember/Views/Dictionary/AddWordView.swift`: delete the caption `Text` in `voiceStatus`;
  wrap the translation `TextField` and `PronounceButton` in `HStack`, remove the bottom
  `HStack { Spacer(); PronounceButton }`.
- `Remember/Localizable.xcstrings`: remove the now-unused key.
- `Remember/Services/Speech/SpeechRecognitionService.swift`: `silenceTimeout` init param
  (default 2 s); a `silenceTask` restarted when listening starts and on every non-final result,
  calls `finish()`; cancelled in `teardown()`.
- `RememberTests/SpeechRecognitionServiceTests.swift`: silence auto-finishes and commits the
  partial; a new partial result postpones it.

## Verification
Build (zero warnings), `scripts/check-localization.sh`, unit tests. No E2E change: no test
references the caption or the button position; layout is visual-only (E2E = functional).

## Risks
Silence threshold is a guess (2 s); tune after a device try.
Privacy disclosure leaves the add screen; it remains in the system permission prompt (Info.plist).

## Approval
2026-12-08 — approved by user (implement in a new worktree).
