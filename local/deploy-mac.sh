#!/usr/bin/env bash
# Updates a server running natively on macOS (as a launchd agent) to the code
# in this checkout, safely:
#
#   1. snapshot the setup through the API (kegs, taps, beverages, settings)
#   2. back up the database folder
#   3. optionally fast-forward to a branch, fetch dependencies, compile
#   4. restart the launchd agent and wait for the kegs to reconnect
#   5. compare the snapshot, and report version and log errors
#
# Usage: local/deploy-mac.sh [branch]
#
# Environment (defaults in brackets):
#   OPK_LAUNCHD_LABEL  launchd agent label       [local.open-plaato-keg]
#   OPK_URL            the server's base URL     [http://localhost:8085]
#   OPK_LOG            the server's log file     [~/Library/Logs/open-plaato-keg.log]
#   DATABASE_FILE_PATH database file             [priv/db/keg_data.bin]
#
# Exit status: 0 = deployed and the setup is unchanged; 1 = failed;
# 2 = deployed, but the setup differs from before (review the diff).
set -euo pipefail

cd "$(dirname "$0")/.."
label=${OPK_LAUNCHD_LABEL:-local.open-plaato-keg}
url=${OPK_URL:-http://localhost:8085}
log=${OPK_LOG:-$HOME/Library/Logs/open-plaato-keg.log}
db_dir=$(dirname "${DATABASE_FILE_PATH:-priv/db/keg_data.bin}")
branch=${1:-}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

say() { printf '\n== %s\n' "$*"; }
connected_count() { curl -s -m 3 "$url/api/kegs/connected" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))' 2>/dev/null || echo 0; }

if [ -n "$(git status --porcelain)" ]; then
  echo "The working tree has uncommitted changes; commit or stash them first." >&2
  exit 1
fi

say "Snapshot before"
python3 local/snapshot.py "$url" "$work/before.json"
before_connected=$(connected_count)
echo "kegs connected: $before_connected"

say "Backup"
backup="$(dirname "$PWD")/open-plaato-keg-db-backup-$(date +%Y%m%d-%H%M%S)"
cp -Rp "$db_dir" "$backup" && echo "$backup"
# Keep the 10 newest backups.
find "$(dirname "$PWD")" -maxdepth 1 -name 'open-plaato-keg-db-backup-*' | sort -r | tail -n +11 | while read -r old; do rm -rf "$old"; done

if [ -n "$branch" ]; then
  say "Update to $branch"
  git merge --ff-only "$branch"
fi

say "Dependencies and compile"
mix deps.get 2>&1 | grep -iE "vulnerab" || true
MIX_ENV=prod mix compile 2>&1 | grep -E "warning:|error" || echo "compiled, no warnings"

say "Restart"
launchctl kickstart -k "gui/$(id -u)/$label"
for _ in $(seq 1 60); do curl -s -m 2 "$url/api/alive" >/dev/null && break; sleep 1; done
curl -s -m 3 "$url/api/alive" || { echo "server did not come back" >&2; exit 1; }
echo

if [ "$before_connected" -gt 0 ]; then
  for _ in $(seq 1 40); do [ "$(connected_count)" -ge "$before_connected" ] && break; sleep 3; done
fi
echo "kegs connected: $(connected_count) (before: $before_connected)"

say "Snapshot after"
sleep 20 # let kegs report in before comparing
python3 local/snapshot.py "$url" "$work/after.json" >/dev/null
status=0
if diff "$work/before.json" "$work/after.json"; then
  echo "SETUP IDENTICAL before/after"
else
  echo "SETUP DIFFERS (see diff above)"
  status=2
fi

say "Log"
start=$(grep -n "TCP keg listener starting" "$log" 2>/dev/null | tail -1 | cut -d: -f1 || true)
if [ -n "$start" ]; then
  errors=$(tail -n +"$start" "$log" | grep -c '\[error\]' || true)
  echo "errors since restart: $errors"
  [ "$errors" -eq 0 ] || status=1
fi
exit $status
