#!/usr/bin/env bash
# Headless-Mac baseline for a fleet compute node. Idempotent; prompts for sudo.
# Steps that need the GUI or a password (auto-login, app sign-ins) are listed in
# hosts/mini/README.md and are not automated here.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ "$(uname -s)" == Darwin ]] || { echo "macOS only" >&2; exit 1; }

echo "==> Remote Login (sshd), key-only"
sudo install -m 0644 "$DIR/sshd/000-key-only.conf" /etc/ssh/sshd_config.d/000-key-only.conf
sudo /usr/sbin/sshd -t
sudo systemsetup -getremotelogin | grep -q On || sudo systemsetup -f -setremotelogin on
sudo launchctl kickstart -k system/com.openssh.sshd 2>/dev/null || true

echo "==> Power: restart after power loss, never sleep (display may)"
sudo pmset -c autorestart 1 sleep 0 womp 1
# Keep serving until macOS reaches the configured UPS shutdown thresholds.
sudo pmset -u sleep 0

echo "==> Headless macOS defaults: disable AirPlay Receiver (ports 5000/7000)"
defaults write com.apple.airplay AirPlayReceiverEnabled -bool false
defaults -currentHost write com.apple.controlcenter AirplayRecieverEnabled -bool false

echo "==> T3 Code headless config (remove legacy desktop autostart if present)"
launchctl bootout "gui/$(id -u)/local.t3code.autostart" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/local.t3code.autostart.plist"
mkdir -p "$HOME/.t3"
grep -qx 'T3CODE_LAN=true' "$HOME/.t3/service.env" 2>/dev/null || echo 'T3CODE_LAN=true' >> "$HOME/.t3/service.env"

echo "==> Rex config: ~/.config/rex/init.lua -> $DIR/rex/init.lua"
mkdir -p "$HOME/.config/rex"
rex_cfg="$HOME/.config/rex/init.lua"
if [[ -e "$rex_cfg" && ! -L "$rex_cfg" ]]; then mv "$rex_cfg" "$rex_cfg.bak-$(date +%Y%m%d%H%M%S)"; fi
ln -sfn "$DIR/rex/init.lua" "$rex_cfg"
rex_cli="/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
if [[ -x "$rex_cli" ]]; then "$rex_cli" --autostart=false config reload 2>/dev/null || true; fi

echo "==> Checks"
pmset -g | grep -E "autorestart|^ sleep"
fdesetup status
sysadminctl -autologin status 2>&1 | tail -1
echo "Done. Next: hosts/mini/setup-tailscale.sh, then the manual steps in hosts/mini/README.md."
