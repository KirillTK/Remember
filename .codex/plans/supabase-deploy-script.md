# Plan: Supabase deploy script (LITE)

## Goal
One script applies pending migrations and deploys Edge Functions to a chosen Supabase environment.
Task (verbatim): "Написать может скрипт который применяет миграции и деплоит функции supabase на выбранное окружение делай в отдельном workspace"

## Acceptance criteria
- AC-1 `scripts/deploy-supabase.sh` with no/unknown env prints `usage: scripts/deploy-supabase.sh <prod> [--dry-run]` and exits 2.
- AC-2 Missing `SUPABASE_ACCESS_TOKEN` or `SUPABASE_DB_PASSWORD` -> clear error, exit 1, nothing remote is touched.
- AC-3 Always runs `supabase db push --dry-run` first and prints the pending migrations; `--dry-run` stops there.
- AC-4 Without `--dry-run`, asks `Deploy to <env> (<ref>)? Type the env name:`; anything else aborts with exit 1.
- AC-5 On confirm: `db push` applies migrations, then every dir in `supabase/functions/` (skipping names starting with `_`) is deployed with JWT verification ON (never `--no-verify-jwt`).
- AC-6 Ends by printing the reminder to run security advisors (AGENTS.md).
- AC-7 Documented in docs/architecture.md (Supabase section) and the deploy step reference in `.codex/plans/account-deletion.md` stays valid.

## Changes
1. New `scripts/deploy-supabase.sh` (style of scripts/test-db.sh: bash, `set -euo pipefail`, usage line, `cd "$(dirname "$0")/.."`).
   - Env map in a `case`: `prod) ref=bjwptrfbtcmxlhjaxiip ;;` (add others per Open questions).
   - No `supabase link` (no config.toml, avoids writing `supabase/.temp`); target via flags (CLI v3.2.0, verified with --help):
     - `supabase db push --remote="$ref" --password "$SUPABASE_DB_PASSWORD" --dry-run`
     - `supabase db push --remote="$ref" --password "$SUPABASE_DB_PASSWORD" --yes`
     - `for d in supabase/functions/*/; do n=$(basename "$d"); [[ $n == _* ]] && continue; supabase functions deploy "$n" --remote="$ref" --use-api --yes; done`
       (`--use-api`: no Docker needed; JWT verification is the default without config.toml.)
   - `--yes` only after the typed confirmation (hosted commands otherwise prompt / require it).
   - Never echo the password or token.
2. `docs/architecture.md`: 3-4 lines under the Supabase / account-deletion paragraph: usage, required env vars, dry-run, advisors reminder.
No app, test-target, or project.yml changes; no xcodegen/build needed.

## Verification
- `bash -n scripts/deploy-supabase.sh` and `shellcheck scripts/deploy-supabase.sh` (if installed).
- AC-1/AC-2 locally (no network): no args, `foo`, `prod` without env vars.
- AC-3: `scripts/deploy-supabase.sh prod --dry-run` with real credentials -> expect "Remote database is up to date" or the list of pending files; no changes.
- Manual (user, only when a real deploy is intended): full run on prod, then `get_advisors` security; check `delete-account` still has Verify JWT ON in the dashboard.
- `scripts/check-secrets.sh` passes (no secret committed).
- No unit/E2E tests: shell-only change, no app flow.

## Risks
- Remote migration history must match local filenames; a mismatch (e.g. migrations applied via MCP `apply_migration` with different versions) makes `db push` refuse or re-apply. Dry-run surfaces this; fix with `supabase migration repair`, never `--include-all` blindly.
- `--remote=<ref>` + `--password` behaviour depends on CLI v3.x; older CLIs need `supabase link`. Script assumes the installed CLI (update to 3.6.0 recommended).
- Function secrets (APPLE_*, service role) are not managed by the script; a fresh environment needs `supabase secrets set` manually.
- Partial failure: migrations applied but a function deploy failed -> rerun is safe (db push is idempotent, deploy overwrites).

## Open questions
1. Which environments exist besides prod (`bjwptrfbtcmxlhjaxiip`)? Recommendation: keep the name->ref `case` in the script and add e.g. `staging` once a project exists; alternatively accept a raw ref as arg. Until answered, ship only `prod`.
2. Deploy functions with `--use-api` (no Docker) or local Docker bundling? Recommendation: `--use-api`.

## Decisions

- Environment is a script argument mapped to a project ref in a `case`; only `prod` for now, more environments later. Unknown names exit with an error; empty ref is rejected.
- Functions deploy with `--use-api` (no Docker).
- Plan review: check both env vars up front; `shopt -s nullglob` for the functions glob; failure stops the script (`set -e`).

## Approval

2026-12-12 — approved by user.

## Decisions (2026-12-12, follow-up)

- User asked for CI deploy after merge: job `deploy-supabase` in ci.yml, push to main only, needs build-and-test + backend-checks (not E2E), GitHub environment `prod` holds the secrets; script gets `--yes` to skip the typed prompt.
