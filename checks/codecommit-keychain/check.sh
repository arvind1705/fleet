#!/bin/bash
# Phone alert when Git starts saving CodeCommit passwords in this Mac's login keychain.
# Reads entry attributes only (never passwords). Runs hourly from a LaunchAgent.
set -uo pipefail
NTFY_URL="${NTFY_URL:-https://dev-linux.tail6f092f.ts.net:8444/fleet}"
STATE="${STATE_FILE:-$HOME/.local/share/codecommit-keychain-check/last-count}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
mac="$(scutil --get ComputerName 2>/dev/null || hostname -s)"

dump="$(security dump-keychain "$KEYCHAIN" 2>/dev/null)" || { echo "$(date '+%F %T') keychain unreadable" >&2; exit 1; }
count="$(grep -c '"srvr"<blob>="git-codecommit\.' <<<"$dump" || true)"
prev="$(cat "$STATE" 2>/dev/null || echo 0)"
echo "$(date '+%F %T') count=$count previous=$prev"

msg=""
if (( count > prev )); then
  msg="$mac: $count saved CodeCommit passwords in the login keychain (was $prev). Git is storing them again; check the blank 'helper =' line in ~/.gitconfig."
elif (( count == 0 && prev > 0 )); then
  msg="$mac: CodeCommit passwords are gone from the login keychain."
fi
if [[ -n "$msg" ]]; then
  curl -fsS -m 20 -H "Title: CodeCommit keychain" -H "Tags: key" -d "$msg" "$NTFY_URL" >/dev/null || { echo "ntfy failed" >&2; exit 1; }
fi
mkdir -p "$(dirname "$STATE")" && echo "$count" > "$STATE"
