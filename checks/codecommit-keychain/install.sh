#!/bin/bash
# Install the hourly CodeCommit keychain check for the current user on this Mac.
set -euo pipefail
src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir="$HOME/.local/share/codecommit-keychain-check"
label=local.codecommit-keychain-check
plist="$HOME/Library/LaunchAgents/$label.plist"
mkdir -p "$dir" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
install -m 0755 "$src/check.sh" "$dir/check.sh"
# Start from today's count, so only new entries (or the last ones going away) alert.
if [[ ! -f "$dir/last-count" ]]; then
  security dump-keychain "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null |
    grep -c '"srvr"<blob>="git-codecommit\.' > "$dir/last-count" || true
fi
cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>$dir/check.sh</string></array>
  <key>StartInterval</key><integer>3600</integer>
  <key>RunAtLoad</key><true/>
  <key>ProcessType</key><string>Background</string>
  <key>LowPriorityIO</key><true/>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/codecommit-keychain-check.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/codecommit-keychain-check.log</string>
</dict></plist>
PLIST
launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$plist"
echo "    ✓ $label on $(scutil --get ComputerName): $(cat "$dir/last-count") CodeCommit entries now"
