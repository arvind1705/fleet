#!/bin/bash
# Run as the mini's logged-in T3 user. The Air fetches the signed binary over SSH.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
dest="$HOME/.local/share/t3-desk-alerts"
domain="gui/$(id -u)"
label=local.t3-mobile-publishing
agent="$HOME/Library/LaunchAgents/$label.plist"
[[ -x "$HOME/.local/bin/t3" && -d "$HOME/.t3/userdata" ]] || {
    echo "Set up the mini's T3 CLI and environment before installing desk alerts." >&2
    exit 1
}
mkdir -p "$dest" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
stage="$(mktemp -d "$dest/build.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

xcrun clang -arch arm64 -arch x86_64 -mmacosx-version-min=12.0 -fobjc-arc \
    -Wall -Wextra -Werror -O2 -framework AppKit -framework CoreGraphics -framework IOKit \
    "$src/main.m" -o "$stage/desk-presence"
codesign --force --sign - "$stage/desk-presence"
codesign --verify --all-architectures "$stage/desk-presence"
install -m 700 "$src/publish-from-presence.sh" "$src/install-on-desk-mac.sh" "$stage/"

python3 - "$stage/agent.plist" "$label" "$dest" <<'PY'
import plistlib
import sys
from pathlib import Path

output, label, dest = sys.argv[1:]
log = str(Path.home() / "Library/Logs/t3-mobile-publishing.log")
with open(output, "wb") as f:
    plistlib.dump(dict(Label=label, KeepAlive=True, RunAtLoad=True,
                       ProgramArguments=["/bin/bash", f"{dest}/publish-from-presence.sh"],
                       StandardOutPath=log, StandardErrorPath=log), f)
PY
plutil -lint "$stage/agent.plist"
if launchctl print "$domain/$label" >/dev/null 2>&1; then
    launchctl bootout "$domain/$label"
fi
mv -f "$stage/desk-presence" "$stage/publish-from-presence.sh" "$stage/install-on-desk-mac.sh" "$dest/"
mv -f "$stage/agent.plist" "$agent"
for delay in 1 2 3; do
    if launchctl bootstrap "$domain" "$agent"; then exit 0; fi
    if (( delay == 3 )); then exit 1; fi
    sleep "$delay"
done
