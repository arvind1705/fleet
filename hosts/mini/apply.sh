#!/usr/bin/env bash
# Host-local setup for the mini, called by `bin/fleet apply mini`.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FLEET_ROOT="$(cd "$DIR/../.." && pwd)"
mkdir -p "$HOME/.local/bin" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"

for cmd in kapitsa-start kapitsa-stop kapitsa-status minicpm-start minicpm-stop minicpm-status fleet-devbox-watch fleet-ups-watch; do
  ln -sfn "$DIR/bin/$cmd" "$HOME/.local/bin/$cmd"
done

plist="$HOME/Library/LaunchAgents/local.fleet.devbox-watch.plist"
sed -e "s#__HOME__#$HOME#g" -e "s#__FLEET_ROOT__#$FLEET_ROOT#g" \
  "$DIR/launchd/local.fleet.devbox-watch.plist" > "$plist.tmp"
install -m 0644 "$plist.tmp" "$plist"
rm -f "$plist.tmp"
launchctl bootout "gui/$(id -u)/local.fleet.devbox-watch" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$plist"

plist="$HOME/Library/LaunchAgents/local.fleet.ups-watch.plist"
sed -e "s#__HOME__#$HOME#g" -e "s#__FLEET_ROOT__#$FLEET_ROOT#g" \
  "$DIR/launchd/local.fleet.ups-watch.plist" > "$plist.tmp"
install -m 0644 "$plist.tmp" "$plist"
rm -f "$plist.tmp"
launchctl bootout "gui/$(id -u)/local.fleet.ups-watch" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$plist"

echo "==> Kapitsa on-demand commands linked in ~/.local/bin (kapitsa-start, kapitsa-stop, kapitsa-status)"
echo "==> MiniCPM on-demand commands linked in ~/.local/bin (minicpm-start, minicpm-stop, minicpm-status)"
echo "==> devbox watchdog loaded (launchd: local.fleet.devbox-watch)"
echo "==> UPS watchdog loaded (launchd: local.fleet.ups-watch)"
