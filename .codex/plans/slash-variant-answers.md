# Plan: accept one "/" variant in typed answers (LITE)

## Goal
Feedback: "pić / wypić" forces typing the whole string. A typed answer that matches any one
"/"-separated variant of the expected text counts as correct; the full string still counts.

## Acceptance criteria
- AC-1 `similarity(expected: "pić / wypić", submitted: "pić")` == 1; same for "wypić", " WYPIĆ ".
- AC-2 Full string still scores 1: "pić / wypić", "pić/wypić" (spacing around "/" ignored).
- AC-3 Near miss scores against the closest variant: "wypic" vs "pić / wypić" == 1 - 1/5.
- AC-4 Empty segments ignored: "pić //" and "/ pić" accept "pić"; submitted "" scores 0;
  submitted "/" does not score 1.
- AC-5 Expected without "/" behaves exactly as today (existing tests unchanged and green).
- AC-6 Typing/dictation in Listening practice accepts one variant (all typed paths use
  `KnowledgeProgressService.similarity`: `isCorrect`, `assess`, `SRSEngine` grade mapping,
  `DailyStudyStore` logging).

## Changes
`Remember/Services/Practice/KnowledgeProgressService.swift` only.
- Rename the current body of `similarity(expected:submitted:)` to
  `private static func editSimilarity(_ expected: String, _ submitted: String) -> Double`
  (unchanged Levenshtein).
- New `similarity`:
  ```swift
  static func similarity(expected: String, submitted: String) -> Double {
      // "pić / wypić": any one variant counts; full string (spacing-insensitive) too.
      let variants = expected.split(separator: "/").map(String.init)
          .filter { !normalized($0).isEmpty }
      let whole = variants.map(normalized).joined(separator: "/")
      let submittedWhole = submitted.split(separator: "/").map(normalized)
          .filter { !$0.isEmpty }.joined(separator: "/")
      return ([editSimilarity(whole, submittedWhole)] + variants.map { editSimilarity($0, submitted) })
          .max() ?? 0
  }
  ```
  (`editSimilarity` already normalizes and returns 0 for empty expected, so expected "" or "/"
  yields 0 as today.)
- `ListeningQuestion.matches` is only used by tests (not by the practice flow) — leave it.
- No change to SRSEngine/FSRSScheduler: they keep consuming the similarity score.
- No UI change: feedback still shows `question.correctAnswer` in full.

## Verification
- Unit tests in `RememberTests/KnowledgeProgressServiceTests.swift`: AC-1..AC-4 cases plus
  `isCorrect(.typed(expected: "pić / wypić", submitted: "wypić"))` == true.
- No E2E: logic-only change, no visible UI difference; covered by unit tests.
- Build (zero warnings) + `RememberUnitTests`.
- Manual: Listening practice (typing) on a word "pić / wypić", type "pić" → correct.

## Risks
- Words with a literal "/" that is not a variant separator (e.g. "km/h") now accept "km" or
  "h" alone. Accepted as minor; no such words known in the catalog.
- Only "/" is split; "," or ";" variants are out of scope.
- Better similarity on partial answers slightly raises soft-miss/Hard grades for near misses —
  intended.

## Approval
2026-12-10 — approved by user. Added per review: test that a variant via `apply(.typed)` raises tier, and "pić/" scores 1.
