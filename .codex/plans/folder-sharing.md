# Folder sharing (share link via Supabase, import into a language pair)

Base: HEAD 52d0db4. Pre-existing unrelated changes: deleted `Package.resolved`, modified
`Remember/InfoPlist.xcstrings` (never include them; stage only this feature's hunks).

## Goal

A signed-in user shares one of their own folders as a link. The recipient opens the link in
Remember, sees a preview of the folder (name, pair, word list) and imports it: into the existing
workspace of that pair (folder + words copied), or, if the pair is missing, after adding the pair.

## Constraints (user instructions, verbatim)

> сделай фичу для шаринка папок и возможность их добавить/импортировать к себе в пару - если этой
> пары нет у тебя языковой - предложи создать ее - если уже есть то я ожидаю что папка скопируется

Caller constraints: smallest solution; reuse VocabularyStore / FolderLibraryStore / WorkspaceStore;
import dedupes against existing words and never loses words; no SRS progress is shared; all 6
locales. AGENTS.md DB invariants (RLS with WITH CHECK, no anon grants, rolled-back test, advisors,
no SECURITY DEFINER in public, only Backend/ imports Supabase, server rows validated in
`Backend/RemoteRecords.swift`); migrations deploy via `scripts/deploy-supabase.sh`, never MCP
`apply_migration`.

## Decisions (user, 2026-12-20)

1. Transport: Supabase share link, not a file.
2. Only user folders are shareable; the share button is hidden on auto "Sets" folders.
3. Name clash on import: "Food 2", "Food 3", ... (first free).
4. Before import a preview sheet lists the words (name, pair, word count, list) with Import /
   "Add language pair and import". It replaces the alert. Mockups go to the user before approval.

Second round (user, 2026-12-20):

5. Preview sheet: Direction A (List sheet) from `folder-sharing/mockups.html`; it is the Design spec.
6. Links: universal https links on the user's GitHub Pages site, not a custom scheme:
   `https://kirilltk.github.io/remember/folder/<uuid>`. The site repo `KirillTK/kirilltk.github.io`
   is created and owned by the user, outside this repo.
7. Guests: sign-in required to open a link.
8. No revoke or expiry; a snapshot lives until account deletion.

Planner choices inside these decisions:

- Read path: an Edge Function `shared-folder` (JWT verification on, like `delete-account`) reads
  one snapshot by id with the service role. No SELECT policy for other users, so nobody can list
  shares; no SQL function at all (no SECURITY DEFINER anywhere).
- Recipient must be signed in (the deploy script keeps JWT verification on for every function,
  and the anon role gets nothing). A guest opening a link sees the preview sheet with a sign-in
  prompt (`SignInButtons`), then the fetch runs.
- Link: universal link `https://kirilltk.github.io/remember/folder/<uuid>` (decision 6), handled by
  `.onOpenURL` and `.onContinueUserActivity(NSUserActivityTypeBrowsingWeb)`. Without the app the
  link opens a static fallback page. The share sheet text carries the link plus one line of copy.
- Snapshot is immutable: no UPDATE, no DELETE; account deletion cascades it.

## Acceptance criteria

- AC-1: In the Dictionary, with a user folder selected and non-empty, a "Share folder" toolbar
  button (`square.and.arrow.up`, id `shareFolderButton`) is shown. Hidden for "All words", auto set
  folders and empty folders.
- AC-2: Signed in: tapping it uploads a snapshot (button shows a `ProgressView` while running) and
  then opens the system share sheet with text "Folder “<name>” in Remember: <link>". Signed out:
  it opens a sheet "Sign in to share folders" with `SignInButtons`; after sign-in the user taps
  again.
- AC-3: The snapshot holds folder name, term and translation language codes and per active word:
  term, translation, entered side, topic stable id. No uuids, SRS/FSRS fields, dates, tiers,
  catalog ids, emails or any other user data. Re-sharing the same folder creates a new snapshot.
- AC-4: Opening `https://kirilltk.github.io/remember/folder/<uuid>` shows the preview sheet (once the workspace
  gate is `.ready`): loading state, then folder name, pair label, "<n> words" and the word list
  (term + translation). Malformed links are ignored silently.
- AC-5: Pair exists: the primary button reads "Import folder". It creates a new user folder in that
  workspace (switching to it if not active), adds every word (dedupe AC-6), adds them all to the
  folder in one save, dismisses the sheet, opens the Dictionary tab with that folder selected.
- AC-6: Dedupe: a word matching an existing active word of the target workspace (`Word.matches`) is
  reused unchanged (uuid, SRS, topic, other memberships) and only added to the new folder.
  Duplicates inside the snapshot count once. No existing word is modified or deleted.
- AC-7: Name collision: same name key as an active user folder of the target workspace -> "<name> 2",
  "<name> 3", ... Import never merges into an existing folder.
- AC-8: Pair missing (never added or soft-deleted): the primary button reads "Add language pair and
  import"; it calls `WorkspaceStore.create` (revives a deleted pair with its words) then imports as
  AC-5. Cancel changes nothing.
- AC-9: Not found / network error / invalid snapshot shows a calm `info.circle` footnote in the
  sheet ("This folder link doesn’t work anymore." / "Couldn’t load the folder. Check your
  connection." / "This folder can’t be imported.") with "Try again" for network errors. Nothing is
  written.
- AC-10: Signed out recipient: sheet shows "Sign in to open shared folders" + `SignInButtons`;
  after sign-in the fetch runs automatically.
- AC-11: A link opened while another sheet is up stays pending; the preview appears after the user
  closes that sheet. Practice and game screens (NavigationLink pushes) stay open under it. During
  the first-launch wizard it waits until a workspace exists.
- AC-12: Analytics: `folder.shared` (count) after a successful upload, `folder.imported` (count,
  inserted_count, term_language, target_language) after import. No names, words or ids.
- AC-13: All new strings in en, ru, pl, uk, de, es (plurals for word counts).

## Design spec

Follow mobile-ios-design. Mockups: `.codex/plans/folder-sharing/mockups.html` (directions A/B/C).
Chosen: Direction A (List sheet), decision 5:

- Share button: toolbar `.topBarLeading` next to "Delete folder"; system `Button` with
  `Label("Share folder", systemImage: "square.and.arrow.up")`; while uploading the label is
  replaced by `ProgressView()` and the button is disabled. Share sheet: `UIActivityViewController`
  via a small `ActivityView: UIViewControllerRepresentable` in `.sheet(item:)` (one screen uses it,
  so it lives in `Views/Sharing/`, not Components).
- Preview sheet `FolderImportPreviewView` (`.presentationDetents([.medium, .large])`, drag
  indicator visible), `NavigationStack` with inline title "Shared folder" and a "Cancel" toolbar
  button.
  - Header: `IconTile` (`folder`) 44 pt `@ScaledMetric`, folder name `.title2.bold` `appInk`,
    below it pair label (`WorkspaceLabels`) and "<n> words" in `.subheadline` `subtleText`.
  - Word list: `List` `.insetGrouped` rows: term `.body` `appInk`, translation `.subheadline`
    `subtleText`; row is one accessibility element "term, translation".
  - Bottom (`safeAreaInset(edge: .bottom)`): `PrimaryButtonStyle(kind: .accent)` button "Import
    folder" or "Add language pair and import"; under it, for the missing pair only, footnote
    "<pair label> will be added to your languages." `subtleText`.
  - Loading: centered `ProgressView` + "Loading folder…" (like `RootTabView.loading`).
  - Error: `info.circle` `.footnote` `subtleText` line + system "Try again" button (network only).
  - Signed out: title "Sign in to open shared folders", body `subtleText`, `SignInButtons()`.
  - During import the primary button shows `ProgressView` and is disabled; import failure shows the
    existing `.errorAlert(title: "Couldn’t import the folder", error:)` inside the sheet.
  - Success haptic `.sensoryFeedback(.success)`.
- Accessibility ids: `shareFolderButton`, `folderPreviewName`, `folderPreviewCount`,
  `folderPreviewImport`, `folderPreviewAddPair`, `folderPreviewCancel`, `folderPreviewError`.
- AX sizes: header stacks vertically (tile above text) at accessibility sizes; button text wraps.

## Changes by file

### Database

1. `supabase/migrations/<timestamp>_shared_folders.sql` (create with `supabase migration new
   shared_folders`), header comment with the security model like `study_days`:
   - `create table public.shared_folders (id uuid primary key, user_id uuid not null default
     auth.uid() references auth.users (id) on delete cascade, name text not null check
     (char_length(name) between 1 and 200), term_language text not null check (term_language ~
     '^[a-z]{2,3}$'), translation_language text not null check (translation_language ~
     '^[a-z]{2,3}$' and translation_language <> term_language), words jsonb not null check
     (jsonb_typeof(words) = 'array' and jsonb_array_length(words) between 1 and 2000 and
     octet_length(words::text) <= 1048576), created_at timestamptz not null default now())`.
   - `create index on public.shared_folders (user_id)` (RLS + cascade).
   - `alter table ... enable row level security`; `revoke all ... from anon, authenticated`;
     `grant insert (id, name, term_language, translation_language, words) on ... to authenticated`;
     no SELECT, UPDATE or DELETE grant (client inserts with `returning: .minimal`; only the Edge
     Function's service role reads).
   - One policy `to authenticated` for insert `with check ((select auth.uid()) = user_id)`.
   - id is client-generated `UUID()` (v4, 122 random bits) = the unguessable share token.
2. `supabase/tests/shared_folders.sql` (rolled back, style of `study_days.sql`): owner insert ok;
   insert with another `user_id` fails (WITH CHECK); neither the owner nor user B nor anon can
   select (permission denied); anon has no
   privilege (`has_table_privilege`); update/delete denied; each CHECK rejects (name length, codes,
   equal codes, non-array, 0 and 2001 words); cascade on `auth.users` delete.
3. `supabase/tests/account_deletion.sql`: add a `shared_folders` row and assert it is gone.
4. `supabase/functions/shared-folder/index.ts` (+ `index_test.ts`, `deno test`): POST `{ "id":
   "<uuid>" }`; validates the bearer with `auth.getUser` (401 for missing, invalid, or the anon/publishable key
   JWT, which has no user); id must match the uuid
   regex (400); service-role client `select name, term_language, translation_language, words from
   shared_folders where id = $1` (404 if none); 200 `{ name, term_language, translation_language,
   words }`. Never returns `user_id`. Logs status codes only. Service key read only from
   `Deno.env` (`SUPABASE_SERVICE_ROLE_KEY`), never from the request, like `delete-account`.
   `index_test.ts` (deno test, injected fake clients): no header -> 401, anon key JWT -> 401,
   bad uuid -> 400, unknown id -> 404, found -> 200 without `user_id`, non-POST -> 405. Deployed by the existing loop in `scripts/deploy-supabase.sh` (JWT on).
5. After deploying via `scripts/deploy-supabase.sh prod --dry-run` then real: run security
   advisors.

### Backend (only place importing Supabase)

6. `Remember/Backend/RemoteRecords.swift`:
   - `struct RemoteSharedFolderRecord: Decodable` (`name`, `term_language`,
     `translation_language`, `words: [RemoteSharedWord]` with `term`, `translation`, `side`,
     `topic?`); `static func sharedFolder(from: Data)`.
   - Validator `static func validate(_ record: RemoteSharedFolderRecord) throws -> SharedFolder`:
     `LanguagePair(termCode:translationCode:)` non-nil and codes differ; name whitespace-collapsed,
     1...200 chars (`maxFolderNameLength`, via the existing `validText`); words trimmed, skip empty or > 200 chars per side, side in {term, translation}
     (else `.term`), topic via `WordCategory(stableID:)` (unknown -> nil); 1...2000 valid words,
     else throw `RemoteRecordError` (existing error type) mapped to "can’t be imported".
7. `Remember/Backend/SupabaseFolderShareBackend.swift` (new) implements `FolderShareRemote`:
   - `publish(_ folder: SharedFolder) async throws -> UUID`: `UUID()`; `insert` into
     `shared_folders` with `returning: .minimal`.
   - `fetch(id: UUID) async throws -> SharedFolder`: `client.functions.invoke("shared-folder",
     body: ["id": id.uuidString])`, map 404 -> `FolderShareError.notFound`, 401 -> `.signedOut`,
     others -> `.network`; decode + validate via step 6.
   - Uses `SupabaseClientProvider` like `SupabaseFeedbackBackend`.

### Model / services

8. `Remember/Services/Sharing/SharedFolder.swift` (new): `struct SharedFolder: Equatable, Sendable
   { name, termCode, translationCode: String; words: [SharedWord] }`, `struct SharedWord { term,
   translation: String; side: WordSide; topic: WordCategory? }`;
   `static func make(name:workspace:words: [Word]) -> SharedFolder` (active words, side via
   `word.enteredSide(in:)`, topic = category); `var entry` on `SharedWord` -> `WordEntry`;
   `protocol FolderShareRemote { publish; fetch }`; `enum FolderShareError: LocalizedError
   { notFound, network, signedOut, invalid }`; `enum ShareLinkURL { static func make(id:) -> URL;
   static func id(from: URL) -> UUID? }` (scheme `https`, host `kirilltk.github.io`, path exactly
   `/remember/folder/<uuid>` with an optional trailing slash, valid UUID; everything else nil).
9. `Remember/Services/Data/FolderImportStore.swift` (new), `ScanWordStore` style (fresh context,
   autosave off, one save, rollback on error):
   `static func importFolder(_ folder: SharedFolder, workspace: WorkspaceContext, container:
   ModelContainer, now: Date) throws -> FolderImportResult` (`folderID`, `insertedWords`,
   `reusedWords`). Throws if workspace codes differ from the folder's. Name: first free of `name`,
   `name 2`, ... by `FolderStore.nameKey` over active user folders; when `name + " N"` would exceed
   200 chars, the base is cut (by `Character`, trailing whitespace trimmed) so the result is <= 200
   (unit test with a 200-char name); through
   `FolderStore.validatedName(_:excluding:existing:)`; insert `WordFolder` with the same fields as
   `FolderStore.create` (do not call it: it saves on its own). Per word: reuse first active scoped
   word with `matches`, else insert `Word(entry:pair:workspaceID:createdAt:category:)` (nil topic ->
   detect). Membership via `FolderStore.setMembership(wordID:folderID:workspaceID:included:among:
   context:now:undo:)`, one per distinct word uuid. One `save()`.
10. `Remember/Services/Data/DataRepositories.swift` / `SwiftDataRepositories.swift` /
    `LoggingRepositories.swift`: `VocabularyRepository.importFolder(_:workspace:)` +
    implementation + logging forwarder (storage failure logging as for `addWord`).
11. `Remember/Services/Logging/AppLog.swift`: `folderShared = "folder.shared"`,
    `folderImported = "folder.imported"`; new `LogKey.insertedCount = "inserted_count"`.
    `ProductAnalytics.swift`: add both to `events` (PH).
12. `Remember/Services/UITestSupport/`: `UITestFolderShareRemote` (no network; `publish` returns a
    fixed UUID; `fetch` returns the named snapshot or `notFound`); `UITestLaunchConfiguration`
    key `UITEST_SHARED_FOLDER=<name>` (unknown name crashes) that also injects the link at launch
    as if opened. Names: `polishFolder` (pl/ru, 3 words, one equal to a `basicVocabulary` word),
    `germanFolder` (de/ru, 2 words), `missingFolder` (fetch -> notFound). Data in `// l10n:data`.

### Stores

13. `Remember/Stores/VocabularyStore.swift`: `@discardableResult func importFolder(_ folder:
    SharedFolder) throws -> FolderImportResult` — `requireWorkspace()`, repository,
    `changeSignal?.notify()`, `onFoldersChanged?()`, log `.folderImported`
    `[.count, .insertedCount, .termLanguage, .targetLanguage]`.
14. `Remember/Stores/FolderShareStore.swift` (new, `@MainActor @Observable`, app-scoped, in the
    environment from `RememberApp` + previews), takes `FolderShareRemote` and `AuthStore`:
    - Share: `var shareURL: IdentifiedURL?`, `var isPublishing`; `func share(name:workspace:words:)
      async` -> `SharedFolder.make` -> `remote.publish` -> `shareURL`; logs `.folderShared [.count]`;
      error -> `shareError`.
    - Import: `var pendingID: UUID?`, `var state: PreviewState` (`loading`, `signedOut`,
      `loaded(SharedFolder)`, `failed(FolderShareError)`); `func open(url:)` (ignores non-folder
      URLs); `func load() async` (signed out -> `.signedOut`; re-run on sign-in via `.task(id:
      auth.isSignedIn)` in the view); `func needsNewPair(workspaces:) -> Bool`;
      `func confirm(workspaces:vocabulary:folders:) throws -> UUID`: missing pair ->
      `workspaces.create(term:translation:)`, else `workspaces.select(id:)` (both already load,
      select, and `onActiveChange` sets `vocabulary.workspace` and reloads folders); then only
      `vocabulary.importFolder`, `try folders.load()` once, `folders.selectedFolderID = id`; clears
      `pendingID`/state.

### Views

15. `Remember/RememberApp.swift`: build `FolderShareStore` with `SupabaseFolderShareBackend` (or
    the UITest remote in UI-test mode); `.environment(...)`; `.onOpenURL { shares.open(url: $0) }` and
    `.onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { $0.webpageURL.map(shares.open) }`.
16. Deferred presentation (AC-11), explicit instead of relying on SwiftUI re-presenting:
    - `Remember/Stores/ModalPresence.swift` (new, `@MainActor @Observable`, app-scoped):
      `private(set) var count = 0`; `.reportsModal()` view modifier (same file) does `count += 1`
      on appear, `-= 1` on disappear. Add `.reportsModal()` to the root content of every
      `.sheet`/`.fullScreenCover` in `Views/` (13 call sites today; grep `\.sheet(\|fullScreenCover(`),
      except the preview sheet itself and the wizard cover (gate handles it).
    - `FolderShareStore.shouldPresentPreview(phaseReady:modalCount:)` -> `pendingID != nil &&
      phaseReady && modalCount == 0` (pure, unit-tested).
    - `Remember/Views/RootTabView.swift`: `@State showPreview`; `.onChange(of: [pendingID,
      modals.count, phase], initial: true)` sets `showPreview = true` when the rule holds;
      `.sheet(isPresented: $showPreview) { FolderImportPreviewView }`; on success
      `selectedTab = .dictionary`; dismiss clears `pendingID`. Preview env.
17. `Remember/Views/Sharing/FolderImportPreviewView.swift` (new): Design spec; calls only the store.
18. `Remember/Views/Sharing/ActivityView.swift` (new): `UIViewControllerRepresentable` around
    `UIActivityViewController(activityItems: [text, url])`.
19. `Remember/Views/Dictionary/WordListView.swift`: share button in the leading toolbar item when
    `folderLibrary.userOptions` contains the selection and its words are non-empty; signed out ->
    sign-in sheet (`SignInButtons`); signed in -> `Task { await shares.share(...) }`;
    `.sheet(item: $shares.shareURL) { ActivityView(...) }`; `.errorAlert(title: "Couldn’t share the
    folder", ...)`.
20. `project.yml`, app target: `entitlements: { path: Remember/Remember.entitlements, properties:
    { com.apple.developer.associated-domains: [applinks:kirilltk.github.io] } }` (xcodegen writes
    the file); then `xcodegen generate`. Automatic signing (team `ZSQBQ4Q3R6`) adds the Associated
    Domains capability to the App ID on the next device build. No `CFBundleURLTypes` change.
20a. `docs/universal-links/` (new, source to copy to the site repo; not shipped in the app):
    - `.well-known/apple-app-site-association` (no extension, JSON):
      `{"applinks":{"details":[{"appIDs":["ZSQBQ4Q3R6.com.kirilltk.remember"],
      "components":[{"/":"/remember/folder/*","comment":"Shared Remember folder"}]}]}}`
    - `remember/folder/index.html` + `404.html` (GitHub Pages serves `404.html` for any
      `/remember/folder/<uuid>` path): one static page, no scripts or trackers, English text
      "This is a shared Remember folder. Open it on an iPhone with Remember installed." plus an
      App Store link (placeholder until the App Store id exists, see Defaults).
    - `.nojekyll` (so `.well-known` is served) and `README.md` with the copy steps.
    - Manual step (user): copy these to the root of `KirillTK/kirilltk.github.io`, enable Pages,
      check `curl -sI https://kirilltk.github.io/.well-known/apple-app-site-association` returns
      200 with a JSON or octet-stream type, and Apple's CDN
      (`https://app-site-association.cdn-apple.com/a/v1/kirilltk.github.io`) picks it up.
21. `Remember/Localizable.xcstrings`: all new strings, 6 locales, plurals. No InfoPlist strings
    needed.
22. `docs/architecture.md`: Folders (sharing, dedupe, naming), Backend (`shared_folders`,
    `shared-folder` function, sign-in required), Analytics table rows.

## Reuse

`Word.matches`, `WorkspaceScope.words`, `FolderStore.nameKey` / `validatedName` / `setMembership`,
`Word(entry:pair:…)`, `WordCategory(stableID:)` / `detect`, `WorkspaceStore.create` / `select`,
`WorkspaceID.make`, `WorkspaceLabels`, `LanguagePair(termCode:translationCode:)`,
`SupabaseClientProvider`, `RemoteRecords` validator pattern, `delete-account` function structure
and deno tests, `study_days` migration/test style, `SignInButtons`, `IconTile`,
`PrimaryButtonStyle`, `.errorAlert`, `LocalChangeSignal`, `onFoldersChanged`, UITest fixtures.

## Data compatibility

No SwiftData model change. Import only inserts `WordFolder`, `Word`, `FolderMembership` rows;
existing words are never modified. New server table is additive; old clients ignore it; sync
tables unchanged. Snapshots are not synced into the sender's vocabulary.

## Verification

Unit tests (RememberTests):
- `FolderSharingTests`: `make` exports active folder words only, no SRS; `ShareLinkURL` round trip
  and rejection of other hosts, `http`, other paths (`/remember/other/<uuid>`), extra components,
  bad uuids.
- `FolderImportStoreTests`: new folder + counts + memberships; existing word keeps uuid, SRS
  (`dueDate`, `fsrsStability`), other memberships and its `categoryRawValue` when the snapshot
  topic differs; in-snapshot duplicates once; soft-deleted match not reused; "Food" -> "Food 2",
  "Food"+"Food 2" -> "Food 3", set folders don't collide; workspace mismatch throws; save failure
  leaves no folder and no words.
- `RemoteRecordValidatorTests`: shared folder validation (codes, limits, skipped words, side,
  unknown topic).
- `FolderShareStoreTests` (fake remote): share logs `folder.shared` count only; open ignores
  foreign URLs; signed out -> `.signedOut`; notFound/network states; confirm with missing pair
  creates it and imports there; existing inactive pair selects; deleted pair revived.
- `VocabularyStore.importFolder` logs only allowed keys (`AppLogSpy`); `ProductAnalyticsTests`
  include both events.
- `UITestLaunchConfiguration` parses `UITEST_SHARED_FOLDER`.
- `ModalPresenceTests` / rule: link opened while a sheet is open (count 1) -> not presented; count
  back to 0 -> presented; phase not ready -> not presented; nested sheets count 2 -> 1 -> 0.

DB/function: `scripts/test-db.sh` (Docker postgres:17) for `shared_folders.sql` and
`account_deletion.sql`; `deno test supabase/functions/shared-folder`; after deploy: advisors.

E2E `RememberUITests/FolderSharingFlowTests.swift` (assign to the shard with `FoldersFlowTests`,
update `dictionary` `-skip-testing`, `check-e2e-shards.sh`); add `sharedFolder:` to
`E2ETestCase.launch`:
- `testImportIntoExistingPairCopiesFolder`: `basicVocabulary`, `auth: .signedIn`,
  `sharedFolder: polishFolder` -> preview shows name and 3 words -> `folderPreviewImport` ->
  Dictionary with the new folder selected, 3 words, shared existing word listed once.
- `testImportAddsMissingPair`: `germanFolder` -> `folderPreviewAddPair` -> German pair active,
  folder with 2 words.
- `testPreviewAsksGuestToSignIn`: `auth: .signedOut` -> sign-in prompt shown, no import button.
- `testBrokenLinkShowsError`: `missingFolder` -> `folderPreviewError`.
- `testLinkWhileSheetOpenShowsPreviewAfterClosing`: `UITEST_SHARED_FOLDER=polishFolder` plus
  `UITEST_SHARED_FOLDER_DELAY=addWord` (DEBUG: inject the link only after the Add word sheet
  reported itself) -> open Add word, preview absent -> close Add word -> preview shown.
- `testShareOnlyForUserFolders`: `foldersOrdered` (+ a set folder fixture, e.g. `catalogSets`)
  -> `shareFolderButton` present on a user folder, absent on a set folder and "All words".
- Name collision, dedupe details and upload logic stay unit-only.

Build: `xcodegen generate`; zero-warning build; `scripts/check-localization.sh`; unit tests on the
iOS 26 simulator; local E2E only `FolderSharingFlowTests` + `FoldersFlowTests`. PR: no e2e label
(shared stores and catalogs change -> all shards). DB change -> deploy script then advisors.

Manual checks (device; universal links do not fully work in the simulator): after the site is
deployed, tap a link in Messages, Notes and Telegram -> app opens the preview; without the app ->
fallback page; AASA JSON validates (`python3 -m json.tool`); real share between two accounts;
open link cold vs warm; open a link while Add word / scanner / account sheet is open -> preview
after closing it; during practice/game -> screens stay under the sheet; first launch -> preview
after the wizard; guest -> sign in from preview -> loads; VoiceOver, dark mode, AX text size, ru/de copy.

## Risks

- Universal links depend on the external site: until the user deploys the AASA file, links open
  the browser (fallback page). Apple caches AASA via its CDN (can take hours). Some in-app browsers
  (e.g. Telegram's) open links in-app instead of handing off; the fallback page then shows.
- The Associated Domains capability changes provisioning; a device build needs the updated
  profile (automatic signing), simulator/CI builds are unaffected.
- The App Store link on the fallback page is a placeholder until the app is published.
- Anyone holding a link (signed in) can read that snapshot forever; no revoke (decision 8). Snapshots
  contain only word text and the folder name.
- Abuse/size: 1 MB / 2000 words CHECK; no rate limit on inserts.
- Deferred sheet presentation after another sheet closes relies on SwiftUI re-presenting a still
  true binding; if it drops it, re-trigger via `.onChange` on sheet close (manual check).
- InfoPlist.xcstrings has unrelated local edits; `xcodegen` / Xcode may touch it: stage only this
  feature's hunks.

## Defaults (user, 2026-12-20)

- Fallback page App Store link: placeholder until the app is published.
- The preview does not mark words already in the recipient's dictionary.
- Fallback page: English only.

## Open questions

None.

## Approval

2026-12-20 — approved by user.
