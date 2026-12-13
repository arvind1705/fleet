#!/usr/bin/env bash
# Run Tailscale on the MacBook Air as the open-source tailscaled system daemon
# (Homebrew build, root LaunchDaemon, connects at boot before login), not the app.
# If Tailscale.app is installed it migrates from it (and rolls back on failure);
# otherwise it does a fresh install. Used for the Air's cutover on 2026-12-13.
#
# Run it in Terminal ON THE AIR, as your normal user (it asks for sudo):
#
#   hosts/air/setup-tailscale.sh [--ssh] [--auth-key-file FILE]
#
#   --ssh                 also turn on the Tailscale SSH server (off by default; the Air
#                         is a client only today)
#   --auth-key-file FILE  log in with an auth key instead of a browser login URL
#
# What it does:
#   1. (app installed) backs up the app's prefs, status, serve config and a zip of it
#   2. (app installed) carries over: accept-routes, accept-dns, exit node, LAN access,
#      shields-up. Fresh install: accept-routes on, everything else default
#   3. (app installed) stops the app, turns off its login start, removes it
#   4. installs Homebrew tailscale + LaunchDaemon com.tailscale.tailscaled (state in
#      /var/db/tailscale), symlinks /usr/local/bin/tailscale to the Homebrew CLI
#   5. tailscale up --hostname=mac-air --operator=$USER (so the CLI needs no sudo)
#   6. user LaunchAgent local.tailscale.taildrop that moves incoming Taildrop files
#      into ~/Downloads (the daemon has no app to do it)
#   7. removes leftover Rex tailnet bridge agents (they only worked with the app)
# If the daemon doesn't reach Running, it rolls back to the app.
set -uo pipefail

[[ "$(uname -s)" == Darwin ]] || { echo "macOS only" >&2; exit 1; }
[[ $EUID -ne 0 ]] || { echo "Run as your normal user, not with sudo." >&2; exit 1; }

WANT_SSH=false
KEY_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --ssh) WANT_SSH=true ;;
    --auth-key-file) KEY_FILE="${2:?}"; shift ;;
    *) echo "unknown argument: $1" >&2; exit 1 ;;
  esac
  shift
done

U="$(id -un)"
HOSTNAME_TS=mac-air
APPDIR=/Applications/Tailscale.app
APPCLI="$APPDIR/Contents/MacOS/Tailscale"
PLIST=/Library/LaunchDaemons/com.tailscale.tailscaled.plist
STATEDIR=/var/db/tailscale
SOCK=/var/run/tailscaled.socket
BK="$HOME/Backups/tailscale-setup-air-$(date +%Y-%m-%d)"
LOG="$BK/setup.log"
TD_LABEL=local.tailscale.taildrop
TD_PLIST="$HOME/Library/LaunchAgents/$TD_LABEL.plist"

mkdir -p "$BK"
exec > >(tee -a "$LOG") 2>&1
log() { echo "$(date '+%H:%M:%S') $*"; }
pyjson() { /usr/bin/python3 -c "import json,sys; d=json.load(sys.stdin); $1"; }

MIGRATE=false; [[ -x "$APPCLI" ]] && MIGRATE=true
log "setup start (user $U, migrate from app: $MIGRATE, backups in $BK)"
if [[ -n "$KEY_FILE" && ! -s "$KEY_FILE" ]]; then log "auth key file $KEY_FILE missing/empty"; exit 1; fi

# ---- 0. sudo up front, keep it alive for the run -------------------------------------
sudo -v || exit 1
while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done 2>/dev/null &
SUDO_KEEPALIVE=$!
trap 'kill $SUDO_KEEPALIVE 2>/dev/null' EXIT

# ---- 1. Homebrew tailscale (as the user, before anything is torn down) ---------------
command -v brew >/dev/null || { log "Homebrew not found"; exit 1; }
BREW_PREFIX="$(brew --prefix)"
TS="$BREW_PREFIX/opt/tailscale/bin/tailscale"
TSD="$BREW_PREFIX/opt/tailscale/bin/tailscaled"
if ! brew list --formula tailscale >/dev/null 2>&1; then
  log "installing Homebrew tailscale"
  brew install --formula tailscale || { log "brew install failed"; exit 1; }
fi
[[ -x "$TSD" ]] || { log "$TSD missing after install"; exit 1; }

# ---- 2. Back up the app's state and read settings to carry over ----------------------
[[ -e /usr/local/bin/tailscale ]] && cp -P /usr/local/bin/tailscale "$BK/usr-local-bin-tailscale"
ACCEPT_ROUTES=true ACCEPT_DNS=true LAN_ACCESS=false SHIELDS=false EXIT_NODE=""
if $MIGRATE; then
"$APPCLI" debug prefs        > "$BK/prefs.json"        2>/dev/null; chmod 600 "$BK/prefs.json"
"$APPCLI" status --json      > "$BK/status.json"       2>/dev/null
"$APPCLI" serve status --json > "$BK/serve.json"       2>/dev/null
"$APPCLI" ip -4              > "$BK/ip.txt"            2>/dev/null
for d in io.tailscale.ipn.macsys io.tailscale.ipn.macos; do
  defaults export "$d" "$BK/$d.plist" 2>/dev/null || true
done
log "zipping $APPDIR for rollback"
ditto -c -k --keepParent "$APPDIR" "$BK/Tailscale.app.zip" || { log "could not back up the app"; exit 1; }

pyjson 'print("ok")' < "$BK/prefs.json" >/dev/null 2>&1 \
  || { log "could not read the app's prefs (is the app running and connected?)"; exit 1; }
pref() { pyjson "v=d.get('$1'); print('' if v is None else v)" < "$BK/prefs.json" 2>/dev/null; }
ACCEPT_ROUTES=$([[ "$(pref RouteAll)" == True ]] && echo true || echo false)
ACCEPT_DNS=$([[ "$(pref CorpDNS)" == False ]] && echo false || echo true)
LAN_ACCESS=$([[ "$(pref ExitNodeAllowLANAccess)" == True ]] && echo true || echo false)
SHIELDS=$([[ "$(pref ShieldsUp)" == True ]] && echo true || echo false)
EXIT_NODE="$(pref ExitNodeIP)"
EXIT_ID="$(pref ExitNodeID)"
if [[ -z "$EXIT_NODE" && -n "$EXIT_ID" ]]; then
  EXIT_NODE=$(pyjson "print(next((p['TailscaleIPs'][0] for p in (d.get('Peer') or {}).values() if p.get('ID')=='$EXIT_ID'), ''))" < "$BK/status.json" 2>/dev/null)
fi
if [[ -s "$BK/serve.json" ]] && [[ "$(pyjson 'print(bool(d))' < "$BK/serve.json" 2>/dev/null)" == True ]]; then
  log "NOTE: the app had tailscale serve routes (saved in serve.json); re-apply them by hand afterwards"
fi
fi  # MIGRATE
log "settings: accept-routes=$ACCEPT_ROUTES accept-dns=$ACCEPT_DNS exit-node=${EXIT_NODE:-none} lan-access=$LAN_ACCESS shields-up=$SHIELDS ssh=$WANT_SSH"

UP_ARGS=(up --hostname="$HOSTNAME_TS" --operator="$U"
  --accept-routes="$ACCEPT_ROUTES" --accept-dns="$ACCEPT_DNS"
  --shields-up="$SHIELDS" --ssh="$WANT_SSH" --timeout=300s)
[[ -n "$EXIT_NODE" ]] && UP_ARGS+=(--exit-node="$EXIT_NODE" --exit-node-allow-lan-access="$LAN_ACCESS")
[[ -n "$KEY_FILE" ]] && UP_ARGS+=(--auth-key="file:$KEY_FILE")

state() { "$TS" status --json 2>/dev/null | pyjson 'print(d["BackendState"])' 2>/dev/null; }

rollback() {
  log "ROLLBACK: $*"
  sudo launchctl bootout system/com.tailscale.tailscaled 2>/dev/null
  sudo rm -f "$PLIST"
  sudo rm -f /usr/local/bin/tailscale
  [[ -e "$BK/usr-local-bin-tailscale" ]] && sudo cp -P "$BK/usr-local-bin-tailscale" /usr/local/bin/tailscale
  $MIGRATE || { log "no app to roll back to; daemon removed. See /var/log/tailscaled.log"; exit 1; }
  if [[ ! -d "$APPDIR" ]]; then sudo ditto -x -k "$BK/Tailscale.app.zip" /Applications; fi
  for d in io.tailscale.ipn.macsys io.tailscale.ipn.macos; do
    defaults read "$d" >/dev/null 2>&1 && defaults write "$d" TailscaleStartOnLogin -bool true
  done
  open -a "$APPDIR"; sleep 5
  for _ in $(seq 1 24); do "$APPCLI" up >/dev/null 2>&1 && break; sleep 5; done
  log "rollback finished; app state: $("$APPCLI" status --json 2>/dev/null | pyjson 'print(d["BackendState"])')"
  exit 1
}

# ---- 3. Stop and remove the app -------------------------------------------------------
if $MIGRATE; then
for d in io.tailscale.ipn.macsys io.tailscale.ipn.macos; do
  defaults read "$d" >/dev/null 2>&1 && defaults write "$d" TailscaleStartOnLogin -bool false
done
for a in local.tailscale.connect; do   # any hand-made "tailscale up" helper
  if [[ -f "$HOME/Library/LaunchAgents/$a.plist" ]]; then
    launchctl bootout "gui/$(id -u)/$a" 2>/dev/null
    mv "$HOME/Library/LaunchAgents/$a.plist" "$BK/"
  fi
done
"$APPCLI" down; log "app down rc=$?"
osascript -e 'quit app "Tailscale"' 2>/dev/null
sleep 3
pkill -x Tailscale 2>/dev/null
sudo rm -rf "$APPDIR" || rollback "could not remove $APPDIR"
log "app removed (zip kept in $BK)"
fi  # MIGRATE

# ---- 4. tailscaled LaunchDaemon --------------------------------------------------------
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
sudo launchctl bootout system/com.tailscale.tailscaled 2>/dev/null
sudo launchctl bootstrap system "$PLIST" || rollback "launchctl bootstrap failed"
for _ in $(seq 1 30); do [[ -S "$SOCK" ]] && break; sleep 1; done
[[ -S "$SOCK" ]] || rollback "no daemon socket (see /var/log/tailscaled.log)"
log "daemon up"

sudo mkdir -p /usr/local/bin
sudo ln -sfn "$BREW_PREFIX/bin/tailscale" /usr/local/bin/tailscale

# ---- 5. Join the tailnet ---------------------------------------------------------------
if [[ -z "$KEY_FILE" ]]; then
  log ">>> a login URL will appear below: open it in your browser and sign in (5 min limit)"
fi
sudo "$TS" "${UP_ARGS[@]}"; log "up rc=$?"
for _ in $(seq 1 30); do [[ "$(state)" == Running ]] && break; sleep 2; done
[[ "$(state)" == Running ]] || rollback "state is '$(state)', not Running"
log "daemon Running as $("$TS" ip -4) / $("$TS" status --json | pyjson 'print(d["Self"]["DNSName"])')"

# ---- 6. Taildrop receiver --------------------------------------------------------------
mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cat > "$TD_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$TD_LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$TS</string>
    <string>file</string><string>get</string>
    <string>--loop</string><string>--conflict=rename</string>
    <string>$HOME/Downloads</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/tailscale-taildrop.log</string>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/tailscale-taildrop.log</string>
</dict>
</plist>
EOF
launchctl bootout "gui/$(id -u)/$TD_LABEL" 2>/dev/null
launchctl bootstrap "gui/$(id -u)" "$TD_PLIST" && log "Taildrop receiver agent loaded (-> ~/Downloads)" \
  || log "WARN: could not load $TD_LABEL (non-fatal)"

# ---- 7. Leftover Rex tailnet bridge (needed the app's LocalAPI; Rex now uses SSH) -------
for a in local.rex.ts-bridge local.rex.server-tailnet; do
  if [[ -f "$HOME/Library/LaunchAgents/$a.plist" ]]; then
    launchctl bootout "gui/$(id -u)/$a" 2>/dev/null
    mv "$HOME/Library/LaunchAgents/$a.plist" "$BK/"
    log "removed leftover $a (plist saved in $BK)"
  fi
done

"$TS" status
log "setup done"
cat <<EOF

Next, in https://login.tailscale.com/admin/machines:
  1. Delete any OLD mac-air machine (e.g. the app's identity, now offline).
  2. If the new one is named mac-air-1, rename it to mac-air.
  3. Disable key expiry on it.
  4. If you renamed it or changed its IP, run:
       sudo launchctl kickstart -k system/com.tailscale.tailscaled
Then reboot once and check, before logging in, that mac-air shows online from the mini.
EOF
if $MIGRATE; then echo "When happy, delete $BK/Tailscale.app.zip."; fi
