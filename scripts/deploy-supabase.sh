#!/usr/bin/env bash
# Applies pending supabase/migrations and deploys supabase/functions to a Supabase environment.
# Usage: scripts/deploy-supabase.sh <prod> [--dry-run|--yes]
# Needs SUPABASE_ACCESS_TOKEN and SUPABASE_DB_PASSWORD in the environment (never echoed).
set -euo pipefail

usage="usage: scripts/deploy-supabase.sh <prod> [--dry-run|--yes]"
env_name="${1:-}"
dry_run=false
confirmed=false
case "${2:-}" in
    "") ;;
    --dry-run) dry_run=true ;;
    --yes) confirmed=true ;;  # CI: the GitHub environment approval is the confirmation
    *) echo "$usage" >&2; exit 2 ;;
esac
[ "$#" -le 2 ] || { echo "$usage" >&2; exit 2; }

case "$env_name" in
    prod) ref=bjwptrfbtcmxlhjaxiip ;;
    *) echo "$usage" >&2; exit 2 ;;
esac
[ -n "$ref" ] || { echo "Empty project ref for $env_name" >&2; exit 2; }

for var in SUPABASE_ACCESS_TOKEN SUPABASE_DB_PASSWORD; do
    [ -n "${!var:-}" ] || { echo "error: $var is not set" >&2; exit 1; }
done

cd "$(dirname "$0")/.."

echo "Pending migrations for $env_name ($ref):"
supabase db push --remote="$ref" --password "$SUPABASE_DB_PASSWORD" --dry-run
if $dry_run; then
    exit 0
fi

if ! $confirmed; then
    read -r -p "Deploy to $env_name ($ref)? Type the env name: " answer
    [ "$answer" = "$env_name" ] || { echo "Aborted." >&2; exit 1; }
fi

supabase db push --remote="$ref" --password "$SUPABASE_DB_PASSWORD" --yes

shopt -s nullglob
for dir in supabase/functions/*/; do
    name="$(basename "$dir")"
    [[ "$name" == _* ]] && continue
    # JWT verification stays ON (default); never pass --no-verify-jwt.
    supabase functions deploy "$name" --remote="$ref" --use-api --yes
done

echo "Done. Now run the Supabase security advisors (get_advisors, type security)."
