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
sudo pmset -a autorestart 1 sleep 0 womp 1

echo "==> T3 Code at login"
mkdir -p "$HOME/Library/LaunchAgents"
install -m 0644 "$DIR/launchd/local.t3code.autostart.plist" "$HOME/Library/LaunchAgents/"
launchctl bootout "gui/$(id -u)/local.t3code.autostart" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/local.t3code.autostart.plist" || true

echo "==> T3 Code listens on all interfaces (devbox reaches it on the tailnet)"
mkdir -p "$HOME/.t3"
grep -qx 'T3CODE_LAN=true' "$HOME/.t3/service.env" 2>/dev/null || echo 'T3CODE_LAN=true' >> "$HOME/.t3/service.env"

echo "==> Rex config: ~/.config/rex/init.lua -> $DIR/rex/init.lua"
mkdir -p "$HOME/.config/rex"
rex_cfg="$HOME/.config/rex/init.lua"
if [[ -e "$rex_cfg" && ! -L "$rex_cfg" ]]; then mv "$rex_cfg" "$rex_cfg.bak-$(date +%Y%m%d%H%M%S)"; fi
ln -sfn "$DIR/rex/init.lua" "$rex_cfg"
rex_cli="/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
if [[ -x "$rex_cli" ]]; then "$rex_cli" --autostart=false config reload 2>/dev/null || true; fi

if [[ -x /opt/homebrew/bin/kapitsa ]]; then
  echo "==> kapitsa LLM server at login (flags in ~/.cache/kapitsa/serve.json)"
  sed "s#__HOME__#$HOME#g" "$DIR/launchd/local.kapitsa.serve.plist" > "$HOME/Library/LaunchAgents/local.kapitsa.serve.plist"
  launchctl bootout "gui/$(id -u)/local.kapitsa.serve" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/local.kapitsa.serve.plist" || true
fi

echo "==> Checks"
pmset -g | grep -E "autorestart|^ sleep"
fdesetup status
sysadminctl -autologin status 2>&1 | tail -1
echo "Done. Next: hosts/mini/setup-tailscale.sh, then the manual steps in hosts/mini/README.md."
