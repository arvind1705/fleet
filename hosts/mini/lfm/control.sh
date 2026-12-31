#!/usr/bin/env bash
# Invoked through the lfm-start, lfm-stop and lfm-status links.
set -euo pipefail
label=local.lfm3.metal
domain="gui/$(id -u)"
job="$domain/$label"
plist="$HOME/Library/LaunchAgents/$label.plist"
url=http://127.0.0.1:8026/health

loaded() { launchctl print "$job" >/dev/null 2>&1; }
health() {
  curl -fsS -m 2 "$url" 2>/dev/null | grep -E '"model"[[:space:]]*:[[:space:]]*"lfm3-1\.7b"'
}

case "${0##*-}" in
  start)
    [[ -f "$plist" ]] || { echo "Missing $plist. See docs/lfm.md for setup." >&2; exit 1; }
    loaded || launchctl bootstrap "$domain" "$plist"
    health >/dev/null || launchctl kickstart "$job"
    for _ in {1..60}; do
      if health >/dev/null; then
        echo "LFM3 is running on http://127.0.0.1:8026"
        exit 0
      fi
      sleep 0.5
    done
    echo "Startup failed. Check ~/Library/Logs/lfm3-metal.log" >&2
    exit 1 ;;
  status)
    if ! loaded; then
      echo "lfm: stopped"
    elif info=$(health); then
      echo "lfm: running on port 8026 $info"
    else
      echo "lfm: loaded but not responding"
    fi ;;
  stop)
    if loaded; then launchctl bootout "$job"; fi
    for _ in {1..60}; do
      if ! loaded && ! health >/dev/null; then
        echo "LFM3 is stopped."
        exit 0
      fi
      sleep 0.5
    done
    echo "LFM3 is still running. Check launchctl print $job" >&2
    exit 1 ;;
  *) echo "Use lfm-start, lfm-stop or lfm-status" >&2; exit 2 ;;
esac
