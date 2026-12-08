# Small UX improvements (lite)

Base: cf09846. Task from user (Russian): shared folder selection, scanner cleanup and overlapping blocks,
autofocus on typing steps, and "Plan for today" serving learned words.

## Goal

1. One folder selection shared by Practice (TodayView) and Dictionary (WordListView). AddWordView keeps
   its own picker: it neither writes the shared selection nor follows changes made inside it.
2. Scanner: remove the "Scanning" pill, keep only the capture button (renamed), fix overlapping block
   rectangles after a frozen frame.
3. Typing steps (Listening spelling) focus the text field so the keyboard opens.
4. Today plan batches serve weak/learning words before ring-learned (green) words.

## Acceptance criteria

- AC-1: Pick folder X in Practice, switch to Dictionary: X is selected there (and back the other way).
- AC-2: Changing the folder inside the Add Word sheet does not change the Practice/Dictionary selection.
  Opening Add Word still preselects the current user folder as it does today.
- AC-3: Deleting the selected folder or switching workspace resets the shared selection to All in both tabs.
- AC-4: The scanner has no "Scanning" pill; the close button stays top-right. Bottom bar has the
  capture button (label per Open decision 1) and, after capture, "Retake" plus "Translate selected".
- AC-5: After a freeze, the bounds of no two built blocks intersect.
- AC-6: For each spelling question (first and every next one), the answer field is focused and the
  keyboard is shown; choice questions do not focus; after submit it unfocuses (as today).
- AC-7: Wherever a review batch is cut (plan, off-plan, no-goal), words that are not ring-learned are
  served before ring-learned ones; pending words still lead.
- AC-8: Practice tab shows the folder picker; live scanner no longer offers translate-all (intentional).

## Changes

### Stores/FolderLibraryStore.swift
- Add `var selectedFolderID: UUID?` (observable, in memory only; no persistence across launches).
- In `delete(id:)`: after a successful delete, if `selectedFolderID == id` set it to nil.
- No workspace hook exists: add `didSet { if workspaceID != oldValue { selectedFolderID = nil } }` to the
  `@ObservationIgnored var workspaceID` (the reset writes the observed `selectedFolderID`, so views update).

### Views/Dictionary/WordListView.swift and Views/Today/TodayView.swift
- Remove `@State private var selectedFolderID`; add `private var selectedFolderID: UUID? { store.selectedFolderID }`
  so plain reads compile unchanged. Read sites: TodayView.swift:31,40,42,66,72,80,124,304,395-412;
  WordListView.swift:30,105-125,143-152.
- `FolderPicker(selectedFolderID:)` (TodayView:66, WordListView:143) gets
  `Binding(get: { store.selectedFolderID }, set: { store.selectedFolderID = $0 })`.
- Writes: WordListView "Show all words" (line 64) sets `folderLibrary.selectedFolderID = nil`. Drop
  WordListView's reset after delete (line 117) and in the workspace `onChange` (line 131), and TodayView's
  reset at line 107 if it is the workspace/delete reset (store does it).
- AddWordView call sites unchanged (initial value only; AddWordView keeps its own `@State`, never writes back).

### Views/Dictionary/ScannerView.swift
- Delete the `Text("Scanning")` pill and keep `Spacer` + close button in the HStack.
- Delete the "All" `compactControl` (user: "keep only the Freeze button"). Losing translate-all in the live
  view is intentional (tap a line, or capture and select blocks).
- Delete now unused: view `activeLines`, view `@State recognizedLines` (and its reset in Retake), the
  `onRecognized` parameter of the camera representable and its Coordinator property/call (line 759). The
  Coordinator's private `recognizedLines` stays (tap hit-testing, line 763). Keep `ScannedTextSelection` only
  if still referenced elsewhere (grep), otherwise leave it (tests use it).
- Rename: title `"Freeze"` -> `"Capture"`, accessibility `"Freeze the frame"` -> `"Capture the frame"`,
  instruction `"Tap a line or freeze the frame"` -> `"Tap a line or capture the frame"`. Add en+ru to
  Localizable.xcstrings (ru: «Снять», «Снять кадр», «Нажмите на строку или снимите кадр»). Remove dead keys
  "Scanning", "Freeze", "Freeze the frame", "Tap a line or freeze the frame", "Translate all text" and "All"
  only after grepping that no other view uses them ("All" likely has other users; then keep it).

### Services/Scanning/ScannedTextTokenizer.swift (ScannedTextBlockBuilder)
- Cause (lines 46-60): the pairwise loop groups any two close lines, also across a skipped line, so line 0
  and line 2 can share a group while line 1 (other x range, cap reached or not close enough) lands in
  another group lying inside their union; the groups' bounds intersect.
- Fix: after union-find, merge any two groups whose union bounds intersect, repeating until none do. The
  3-line cap does not apply to this pass. Block ID stays the sorted member IDs joined by ":"; sort unchanged.

### Views/Practice/ListeningPracticeView.swift
- The field is reused across questions. Add `.task { if current question is not .choices { answerFocused = true } }`
  for the first question and `.onChange(of: currentIndex) { if the new question is not .choices { answerFocused = true } }`
  on the view. Submit keeps `answerFocused = false`.

### Services/Practice/DailyPlan.swift (`reviewBatch`)
- Cause: reviews are FSRS-due words ordered most-overdue first; ring-learned (green) words are FSRS-due as
  well and, being oldest, fill the 10-word batch before weaker or new words get in.
- Fix inside `reviewBatch` (covers all 3 call sites: no-goal, plan, off-plan): sort `others` by
  `KnowledgeProgressService.isLearned` (false first), then `dueDate`, then `isOlder`.
  Update the doc comment and docs/architecture.md (Today plan part) by one line.

### Stores/DailyStudyStore.swift (`planBatch`, decision 4b)
- Folder scope = `!includesCatalog`. In `planBatch`, for the `.plan` (step 1) and `.offPlan` (step 2) results
  only when `!includesCatalog`: `room = DailyPlan.sessionSize - words.count - intros.count`; if `room > 0`
  append `extraNewWords(for: scopeWords, excluding: words, now: now).prefix(room)` (already `isNew`, active,
  not pending, oldest-first). Kind stays `.plan`/`.offPlan`. Step 3 (`.extra`) is unchanged and already
  serves these words when nothing else is due. Slot counts and the progress bar are untouched.
- Whole-workspace scope (`includesCatalog`) is unchanged: the quota still applies there.

## Verification

- Unit (RememberTests):
  - `ScannedTextTokenizerTests`: fixture of lines 0 and 2 close to each other (grouped), line 1 in a different
    x range but inside their union bounds (not grouped with them on HEAD) -> assert built blocks' bounds are
    pairwise non-intersecting and every line appears once. Confirm it fails on HEAD before the fix.
  - `DailyPlanTests`: `reviewBatch` with a learned overdue word and a learning less-overdue word, limit 1 ->
    returns the learning word; pending word still first. Update existing DailyPlanTests (and DailyStudyStore
    tests) that assume pure oldest-overdue order when their words have different learned states.
  - DailyStudyStore tests (4b): folder scope, quota used up (introduced today >= goal), 5 due learned words
    + 3 new words -> batch = 5 reviews + 3 new words oldest-first, kind `.plan`/`.offPlan`; same input in the
    workspace scope (`includesCatalog: true`) -> no new words added; a full batch of 10 reviews -> no top-up.
  - `FolderLibraryStore` test: delete of the selected folder and workspace switch reset `selectedFolderID`.
- E2E (RememberE2E): `FoldersFlowTests` new scenario on an existing fixture with user folders: verify the
  Practice tab shows the folder picker, select a folder there, open Dictionary, assert the folder chip is
  selected and the list filtered; select All in Dictionary, back to Practice shows All.
  `ListeningFlowTests`: on the first and the next spelling question assert `listeningAnswer` `hasKeyboardFocus`.
  Keep `ListeningFlowTests` and `GuidedSessionFlowTests` green (focus/keyboard may cover buttons). Scanner
  needs a device: no E2E.
- Build zero warnings, `scripts/check-localization.sh`, unit tests, affected E2E classes.
- Manual: Listening spelling at AX5 Dynamic Type with the keyboard up (Check button reachable).
- Manual (device): scanner without pill, "Capture" label, dense text frozen -> no overlapping rectangles.

## Risks

- Merging intersecting groups can create large blocks on dense pages (less granular selection); acceptable vs. overlap.
- 4b introduces words beyond the day's new-word goal in folder scope (intended); the day count grows.
- Root cause of green-but-due words (reinforcement answers do not schedule) is not changed here.
- Shared selection: a set folder (catalog set) selected in Practice also filters the Dictionary; fine but new.
- Reordering reviews changes which due words are served first; plan counts unchanged. Learned words may
  starve (stay overdue) while many weak words are due.
- Autofocus keyboard can hide the Check button / feedback on small screens; existing E2E taps may need waits.

## Decisions (user, 2026-12-07)

1. Label "Capture" (ru «Снять»); accessibility "Capture the frame" (ru «Снять кадр»).
2. Remove the "All" button: yes.
3. Folder selection in memory only (while the app runs).
4. Today plan: (a) `reviewBatch` sorts not-learned (ring) first, learned last, then dueDate;
   (b) in a folder scope, empty batch slots are filled with that folder's new words even when today's
   new-word quota is used up.

## Evidence (Supabase, no user text)

- The folder had 5 ring-green words FSRS-due since 2026-11-24 (stability 7, last flashcard 11-17).
- Quiz/listening inside the guided session are reinforcement (`affects_schedule = false`,
  `DailyStudyStore.recordAnswerOnly`): the ring went green while FSRS stayed overdue.
- Today 17 new words were already introduced (goal 10 min), so the quota excluded the folder's 15 new words.

## Approval

2026-12-07 — approved by user.
