# Dictionary list redesign (A v4) — LITE

Base: HEAD 4a2a632. Pre-existing changes not ours: `.codex/plans/feedback-todo.md`, `Remember/InfoPlist.xcstrings` (do not stage).
Mockup: `.codex/plans/dictionary-list-redesign/mockups-a4.html`.

## Goal
On the Dictionary tab, search must always be reachable and come back when you pull down. The search field and the folder/topic filter row scroll away with the list. Rows become calmer: two lines, a topic icon that opens a menu, the ring and the pronounce button.

User (verbatim): "search пропал - я его больше не вижу, также как импрув страницы и лейаута - я бы хотел что когда скролишь - хедер уходил бы - чтоб больше контекта было видно и также сам список выглядит нагроможденно я хочу варианты от тебя по улучшению с точки зрения дизайна"

## Design spec
- Nav bar: no change (workspace title menu, account button, "Delete folder" leading item).
- The search field stays as `.searchable(text:prompt: "Find a word")`. It moves to the view that owns the `NavigationStack` content (the outer container), with the default placement. It hides when you scroll down and comes back when you pull down.
- Filter row (`categoryFilters`): no visual change. It becomes the first `List` row, so it scrolls away with the content. Row modifiers: `.listRowInsets(EdgeInsets())`, `.listRowBackground(Color.clear)`, `.listRowSeparator(.hidden)`. Keep the internal horizontal padding.
- WordRow, regular size: `HStack(spacing: AppSpacing.s)` = [topicIcon] [VStack(alignment: .leading, spacing: 2) { term `.headline` bold appInk; translation `.subheadline` subtleText }] Spacer [ring] [PronounceButton].
  - The term font changes from `.title3.bold` to `.body.weight(.bold)` to cut the clutter. Drop the `minWidth: 160`. Both texts use `lineLimit(2)`.
- WordRow, accessibility sizes: a VStack(alignment: .leading) of [HStack { topicIcon; Spacer }, term, translation, HStack { ring; PronounceButton }].
- topicIcon: `Image(systemName: word.category.symbol)`, `.body`, `.medium` weight, `Color.subtleText`, no fill. Frame 44×44 via `@ScaledMetric(relativeTo: .body)` with base 44, plus `contentShape(Rectangle())`.
  - If the word has at least one user folder: overlay `Image(systemName: "folder.fill")` at `.bottomTrailing`, `.caption2`, `Color.subtleText`, offset by about (-8, -8) so it sits on the glyph corner inside the 44pt frame.
- No animation is added, so there is no Reduce Motion work.

## Decisions
- D1 Search: `.searchable` moves from the inner `List` to the root of the `NavigationStack` content (the existing outer modifier chain, next to `.workspaceTitleMenu`), and the `VStack(spacing: 0)` wrapper is removed. Cause (hypothesis): `.searchable` sat on a List nested in a VStack under a pinned row, so it lost the nav-bar drawer state. On the root it should attach to the nav bar properly. The first implementation step confirms hide-on-scroll and return-on-pull-down on a long list in the simulator. Fallback: `placement: .navigationBarDrawer(displayMode: .always)`. In the `words.isEmpty` state the search field also shows. That is accepted: it filters nothing and is harmless.
- D2 Filters: move `categoryFilters` into the List as the first row, before the "No matching words" empty state. No custom scroll-offset header.
- D3 Menu: a single `@ViewBuilder var rowMenuContent` holds two parts:
  - the topic `Picker("Category", selection: categoryBinding)`, the same content as CategoryMenu;
  - a `Section` with the user-folder toggles + "Remove from all folders" (moved from `folderMenu`), shown only if `!folderLibrary.userOptions.isEmpty`.
  It is used by both `Menu { rowMenuContent } label: { topicIcon }` and `.contextMenu { rowMenuContent }` on the row. CategoryMenu.swift stays unchanged (ScannerView still uses it). The Picker is inlined because CategoryMenu wraps its own Menu.
- D4 Remove `categoryMenu`, `folderMenu` and the capsule from WordRow. Swipe-to-delete in WordListView stays unchanged.

## Acceptance criteria
- AC-1 On the Dictionary tab with words, the "Find a word" field is visible at the top on launch. After scrolling down and pulling back to the top, it is visible again, with no empty gap.
- AC-2 The folder/topic filter row scrolls off-screen together with the words. The FolderPicker chip, the topic chips and their behaviour are unchanged. On an empty dictionary the filter row stays above the empty state.
- AC-3 Each row shows the term over the translation, a topic icon on the left, and the ring + pronounce button on the right. There is no category capsule or folder button.
- AC-4 The topic icon shows the per-category symbol. A `folder.fill` badge appears only when the word is in at least one user folder.
- AC-5 Tapping the icon (and long-pressing the row) opens a menu. Choosing a topic changes the word's category. Toggling a user folder adds/removes membership. "Remove from all folders" appears only when the word is in at least one folder.
- AC-6 The icon's VoiceOver label names the word, the topic and the folder state. Its target is at least 44pt. At accessibility sizes the row lays out vertically with no truncation of the term.
- AC-7 Swipe-to-delete still works. All new strings have en + ru.

## Changes
1. `Remember/Services/Data/WordCategory.swift`: add `var symbol: String`, a switch over the cases:
   - basics `bubble.left`, time `clock`, food `fork.knife`, home `house`, travel `airplane`, nature `leaf`
   - people `person.2`, shopping `cart`, leisure `gamecontroller`, work `briefcase`, health `stethoscope`, other `square.grid.2x2`
   No persistence change.
2. `Remember/Views/Dictionary/WordListView.swift`:
   - body: remove the `VStack(spacing: 0)` + `categoryFilters` wrapper and keep `Group { if words.isEmpty … else List … }`.
     - In the List, first row: `categoryFilters` with the row modifiers from the Design spec.
     - Move `.searchable(text: $searchText, prompt: "Find a word")` from the List to the outer chain (after `.frame(...)`).
     - In the empty-words branch, put `categoryFilters` above `EmptyStateView` inside the existing ScrollView. CatalogFlowTests taps `folderPickerButton` on an empty dictionary.
   - WordRow: rebuild per the Design spec.
     - Add `categoryBinding` (the existing get/set with `categoryError`).
     - Add `userFolderIDs`, a computed `folderIDs.intersection(folderLibrary.userOptions.map(\.id))`.
     - Add `rowMenuContent`, then `topicMenu` = `Menu { rowMenuContent } label: { topicIcon }` with:
       - `.accessibilityIdentifier("wordTopicMenu-\(word.term)")`
       - `.accessibilityLabel(userFolderIDs.isEmpty ? "\(word.term): topic \(word.category.title)" : "\(word.term): topic \(word.category.title), in folders")`
       - `.accessibilityHint("Change topic or folders")`
     - Add `.contextMenu { rowMenuContent }` on the row body.
     - Delete `categoryMenu` and `folderMenu`. Keep both errorAlerts.
3. `Remember/Localizable.xcstrings` (wherever the existing catalog lives):
   - Add en + ru for `%@: topic %@` → "%1$@: тема %2$@", `%@: topic %@, in folders` → "%1$@: тема %2$@, в папках", `Change topic or folders` → "Изменить тему или папки".
   - Remove the now-unused keys "Word category %@: %@", "Choose another category" and "Folders of the word %@", if they are no longer referenced (check with grep; ScannerView may still use some).
4. `RememberUITests/DictionaryRowMenuFlowTests.swift` (new; then `xcodegen generate`). No existing UI test taps the row's category/folder controls (checked with grep), so nothing else needs an update.
   - `testSearchReturnsAndRowMenuChangesTopicAndFolder` on fixture `.foldersOrdered`, which has user folders "Урок 1/2/3" and the word "woda".
   - Steps:
     1. Assert `app.searchFields.firstMatch` exists.
     3. Type a term to filter, then clear it.
     4. Tap `wordTopicMenu-woda` (only the icon Menu; the contextMenu is a manual check), choose a topic (ru title of another category), and assert the button label contains the new topic.
     5. Open the menu again, tap the folder "Урок 1", and assert the label contains "в папках".
     6. Select folder "Урок 1" via `folderPickerButton` / `folderOption-Урок 1` and assert "woda" is visible.
   - Use E2ETestCase helpers (`element`, `waitForLabel`); no UI seeding. Pick the menu item labels from the ru catalog. "woda" is confirmed as not in "Урок 1".
5. PR label: `e2e:dictionary` (the catch-all shard; no ci.yml edit).

## Verification
- `xcodegen generate`, then build with zero warnings, then `scripts/check-localization.sh <DerivedData>`.
- Unit tests: run the `RememberUnitTests` scheme green. Add a test for `WordCategory.symbol`: every case has a non-empty, unique symbol and `UIImage(systemName:) != nil`. This catches typos in symbol names.
- E2E: `-scheme RememberE2E -only-testing:RememberUITests/DictionaryRowMenuFlowTests` `FoldersFlowTests` and `CatalogFlowTests` (shared screen).
- Manual checks:
  - search hides on scroll and returns on pull-down on a real long list;
  - the icon menu and the long-press context menu both work;
  - VoiceOver label on the icon;
  - AX5 vertical layout;
  - dark mode contrast of the subtleText icon.

## Risks
- `.searchable` on the NavigationStack root also applies to pushed catalog screens (`CatalogRoute`). It is attached to the root content view, not the stack, so pushed destinations should not inherit it. Manual check: the catalog set screen has no search field.
- A Menu inside a List row can steal the row tap or conflict with swipe. The rows have no tap action today, so the risk is low.
- The folder.fill overlay is easy to miss. It is decorative, and the a11y label carries the state.
- Removing the visible folder button lowers discoverability. The context menu and the icon menu mitigate this.

## Open decisions
None. OD-1 is resolved as keep (filters above the empty state).

## Approval
2026-12-05 — approved by user. No commit or PR until the user says so.

## Decisions (after pilot)
- 2026-12-05: the folder.fill badge on the topic icon is removed (it merged with the icon on device). The row shows no folder mark; topic and folders change via the topic icon menu or long-press. Mockup: dictionary-list-redesign/mockups-folder.html.
