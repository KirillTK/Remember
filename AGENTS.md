# Remember

Remember (`com.kirilltk.remember`): iPhone dictionary and practice app for Russian speakers learning Polish. SwiftUI, SwiftData,
Swift 5.9, iOS 18+. Optional Supabase account (Apple/Google); words and folders sync offline-first,
local vocabulary is the source of truth. UI copy: English source + Russian in String Catalogs.
Code, comments, file names and instructions are English. Details per area:
[docs/architecture.md](docs/architecture.md) (read only the part you touch); install: README.md.

## Invariants

- Logic and persistence live in Stores/ and Services/, never in Views; views write words and
  folders only via VocabularyStore/FolderLibraryStore. Smallest complete change; reuse services.
- Never lose stored words: SwiftData properties are optional or defaulted, no rename/remove
  without a migration; soft-delete via `deletedAt` (+ `updatedAt`); removing folders never
  deletes words; server rows are validated (Backend/RemoteRecords.swift) and never hard-delete.
- Only Backend/ imports Supabase; auth uses supabase-swift's native API. Only the publishable
  key ships (`scripts/check-secrets.sh`).
- DB: new migration files only; every table has RLS `(select auth.uid()) = user_id` with WITH
  CHECK, no `anon` grants, a rolled-back test in supabase/tests; run security advisors after
  applying; no SECURITY DEFINER in `public`.
- Logging (AppLog): enum keys, Int/Bool/ASCII values; never user text, emails, tokens, messages.
- Every user-facing string goes through the String Catalogs with `en`, `ru`, `pl`, `uk`, `de` and `es` (all plural
  forms) in the same change; domain data stays in `// l10n:data` regions.
- Scheduling goes only through SRSEngine/FSRSScheduler; games never touch FSRS.
- UI work: read [DESIGN.md](DESIGN.md) first. OCR and camera need a physical device.

## Verification

Pick `<device>` from `xcrun simctl list devices available` (set
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer if CommandLineTools is active).
Filter output with `| grep -E 'error:|warning:|SUCCEEDED|FAILED|Executed'`.

```sh
xcodegen generate   # after adding files or changing project.yml
# Build — zero warnings (CI adds -onlyUsePackageVersionsFromResolvedFile)
xcodebuild -project Remember.xcodeproj -scheme Remember \
  -destination 'platform=iOS Simulator,name=<device>' build
scripts/check-localization.sh <DerivedData>
# Unit tests; E2E: -scheme RememberE2E, locally only affected -only-testing:RememberUITests/<Class>
xcodebuild -project Remember.xcodeproj -scheme RememberUnitTests -parallel-testing-enabled NO \
  -destination 'platform=iOS Simulator,name=<device>' test
scripts/test-db.sh <empty Postgres URL>   # after DB changes
```

- Nontrivial logic and every bug fix need committed unit tests.
- Changed user-facing flows need XCUITest scenarios on named `UITEST_FIXTURE` fixtures; never
  seed data through UI steps. Never run tests through the Remember app scheme.
- Documentation-only changes need no build.
- Done = clean build + green unit tests + green E2E for changed flows + list of manual checks.

## Skills

Load the matching skill; skill rules never override the invariants.

| Skill | When |
|---|---|
| `/ios-feature-flow [--lite]` (Codex: `$feature-flow`) | feature across several files |
| `mobile-ios-design` | any UI or visual work |
| `xcuitest-e2e` | writing or debugging E2E |
| `supabase` | auth, SDK, Edge Functions, Supabase errors |
| `supabase-postgres-best-practices` | any SQL (pinned in skills-lock.json) |

## Boundaries

- No commit/push without authorization; never discard user changes.
- `main` is protected: merge only via PR with a green `ci-passed` check. Plans: .codex/plans/.
- Opening a PR: add one `e2e:<shard>` label per E2E shard (ci.yml matrix `e2e`) whose classes
  cover the changed flows. Shared code (Stores/, Services/, E2ETestCase, catalogs) with consumers
  across screens gets no label (all shards); a targeted change (grep: one screen uses the type,
  removed or one-screen catalog keys) gets the shards of the classes that open that screen.
- AGENTS.md and DESIGN.md hold only global rules; do not edit them for feature work. Feature
  details go to docs/architecture.md, procedures to skills, history and screen specs to plans.
