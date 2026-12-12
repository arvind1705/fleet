#!/usr/bin/env bash
# Install Tailscale on an always-on Mac as the open-source tailscaled system daemon
# (Homebrew build, root LaunchDaemon, up before login) instead of the Tailscale app.
# Idempotent; prompts for sudo.
#
#   hosts/mini/setup-tailscale.sh [AUTH_KEY_FILE]
#
# AUTH_KEY_FILE: a file holding a one-off, non-ephemeral, untagged auth key from
# https://login.tailscale.com/admin/settings/keys. Without it, `tailscale up` prints a
# login URL instead. Remove the Tailscale app first if it is installed (see README).
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo "macOS only" >&2; exit 1; }

KEY_FILE="${1:-}"
HOSTNAME_TS="${TS_HOSTNAME:-mac-mini}"
OPERATOR="$(id -un)"
PLIST=/Library/LaunchDaemons/com.tailscale.tailscaled.plist
STATEDIR=/var/db/tailscale
BREW_PREFIX="$(brew --prefix)"
TSD="$BREW_PREFIX/opt/tailscale/bin/tailscaled"
TS="$BREW_PREFIX/opt/tailscale/bin/tailscale"

if [[ -d /Applications/Tailscale.app ]]; then
  echo "Tailscale.app is installed. Quit it, turn off its start at login, delete it, then rerun." >&2
  exit 1
fi

echo "==> Homebrew tailscale"
brew list --formula tailscale >/dev/null 2>&1 || brew install --formula tailscale

echo "==> LaunchDaemon $PLIST (state in $STATEDIR)"
sudo mkdir -p "$STATEDIR"; sudo chmod 700 "$STATEDIR"
tmp="$(mktemp)"
cat > "$tmp" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.tailscale.tailscaled</string>
  <key>ProgramArguments</key>
  <array>
    <string>$TSD</string>
    <string>--statedir=$STATEDIR</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardErrorPath</key><string>/var/log/tailscaled.log</string>
  <key>StandardOutPath</key><string>/var/log/tailscaled.log</string>
</dict>
</plist>
EOF
sudo install -o root -g wheel -m 0644 "$tmp" "$PLIST"; rm -f "$tmp"
sudo launchctl bootout system/com.tailscale.tailscaled 2>/dev/null || true
sudo launchctl bootstrap system "$PLIST"
for _ in $(seq 1 30); do [[ -S /var/run/tailscaled.socket ]] && break; sleep 1; done
[[ -S /var/run/tailscaled.socket ]] || { echo "tailscaled did not start; see /var/log/tailscaled.log" >&2; exit 1; }

echo "==> /usr/local/bin/tailscale -> Homebrew CLI (the fleet agent and expose-tailnet.sh call this path)"
sudo mkdir -p /usr/local/bin
sudo ln -sfn "$BREW_PREFIX/bin/tailscale" /usr/local/bin/tailscale

echo "==> tailscale up (hostname $HOSTNAME_TS, exit node, accept routes, operator $OPERATOR)"
args=(up --hostname="$HOSTNAME_TS" --advertise-exit-node --accept-routes --operator="$OPERATOR" --timeout=120s)
[[ -n "$KEY_FILE" ]] && args+=(--auth-key="file:$KEY_FILE")
sudo "$TS" "${args[@]}"

"$TS" status
echo "Done. In the admin console: disable key expiry, approve the exit node, and check the machine name/IP."
