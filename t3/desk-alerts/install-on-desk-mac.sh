#!/bin/bash
set -euo pipefail

mini_host="${1:-macmini}"
cli="${2:-$HOME/.t3/bin/t3}"
base_dir="${3:-${T3CODE_HOME:-$HOME/.t3}}"
if [[ "$cli" != /* || ! -x "$cli" || ! -d "$base_dir/userdata" ]]; then
    echo "Pass the Air's T3 CLI path and base directory after the SSH destination." >&2
    exit 1
fi
desk_dir="$HOME/.local/share/t3-desk-alerts"
label=local.t3-desk-presence
domain="gui/$(id -u)"
agent="$HOME/Library/LaunchAgents/$label.plist"

# The login agent needs the same non-interactive SSH access as this check.
if ! /usr/bin/ssh -nT -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=5 "$mini_host" true; then
    echo "Set up SSH key access to $mini_host for this Mac user, then rerun this installer." >&2
    exit 1
fi
/bin/mkdir -p "$desk_dir" "$HOME/Library/LaunchAgents"
staging=$(/usr/bin/mktemp -d "$desk_dir/install.XXXXXX")
trap '/bin/rm -rf "$staging"' EXIT
/usr/bin/scp -q -o BatchMode=yes "$mini_host:.local/share/t3-desk-alerts/desk-presence" "$staging/desk-presence"
/bin/chmod 700 "$staging/desk-presence"
"$staging/desk-presence" --status
/usr/bin/plutil -create xml1 "$staging/agent.plist"
/usr/bin/plutil -insert Label -string "$label" "$staging/agent.plist"
/usr/bin/plutil -insert ProgramArguments -json '[]' "$staging/agent.plist"
/usr/bin/plutil -insert ProgramArguments.0 -string "$desk_dir/desk-presence" "$staging/agent.plist"
/usr/bin/plutil -insert ProgramArguments.1 -string "$mini_host" "$staging/agent.plist"
/usr/bin/plutil -insert ProgramArguments.2 -string "$cli" "$staging/agent.plist"
/usr/bin/plutil -insert ProgramArguments.3 -string "$base_dir" "$staging/agent.plist"
/usr/bin/plutil -insert RunAtLoad -bool YES "$staging/agent.plist"
/usr/bin/plutil -insert KeepAlive -bool YES "$staging/agent.plist"
/usr/bin/plutil -insert LimitLoadToSessionType -string Aqua "$staging/agent.plist"
if /bin/launchctl print "$domain/$label" >/dev/null 2>&1; then
    /bin/launchctl bootout "$domain/$label"
fi
/bin/mv -f "$staging/desk-presence" "$desk_dir/desk-presence"
/bin/mv -f "$staging/agent.plist" "$agent"
# launchd may still be unloading the previous process after bootout returns.
for delay in 1 2 3; do
    if /bin/launchctl bootstrap "$domain" "$agent"; then break; fi
    if (( delay == 3 )); then exit 1; fi
    /bin/sleep "$delay"
done
echo "Desk presence installed. Using any app on this Mac pauses mobile publishing on the Air and mini."
