#!/usr/bin/env bash
# Invoked through the minicpm-start, minicpm-stop and minicpm-status links.
set -euo pipefail
label=local.openbmb.minicpm5
domain="gui/$(id -u)"
job="$domain/$label"
plist="$HOME/Library/LaunchAgents/$label.plist"
url=http://127.0.0.1:8026/health

loaded() { launchctl print "$job" >/dev/null 2>&1; }
health() {
  curl -fsS -m 2 "$url" 2>/dev/null | grep -E '"model"[[:space:]]*:[[:space:]]*"openbmb/MiniCPM5-2B-MLX"'
}

case "${0##*-}" in
  start)
    [[ -f "$plist" ]] || { echo "Missing $plist. See docs/minicpm.md for setup." >&2; exit 1; }
    loaded || launchctl bootstrap "$domain" "$plist"
    health >/dev/null || launchctl kickstart "$job"
    for _ in {1..60}; do
      if health >/dev/null; then
        echo "MiniCPM is running on http://127.0.0.1:8026"
        exit 0
      fi
      sleep 0.5
    done
    echo "Startup failed. Check ~/Library/Logs/minicpm5-mlx.log" >&2
    exit 1 ;;
  status)
    if ! loaded; then
      echo "minicpm: stopped"
    elif info=$(health); then
      echo "minicpm: running on port 8026 $info"
    else
      echo "minicpm: loaded but not responding"
    fi ;;
  stop)
    if loaded; then launchctl bootout "$job"; fi
    for _ in {1..60}; do
      if ! loaded && ! health >/dev/null; then
        echo "MiniCPM is stopped."
        exit 0
      fi
      sleep 0.5
    done
    echo "MiniCPM is still running. Check launchctl print $job" >&2
    exit 1 ;;
  *) echo "Use minicpm-start, minicpm-stop or minicpm-status" >&2; exit 2 ;;
esac
