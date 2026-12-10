#!/bin/bash
set -u

marker="$HOME/.local/share/t3-desk-alerts/active"
cli="$HOME/.local/bin/t3"
base_dir="$HOME/.t3"
last_applied=

restore() {
    "$cli" connect publish --base-dir "$base_dir"
    exit
}
trap restore TERM INT

while :; do
    desired=on
    if modified=$(/usr/bin/stat -f %m "$marker" 2>/dev/null); then
        age=$(( $(/bin/date +%s) - modified ))
        if (( age >= 0 && age < 35 )); then desired=off; fi
    fi
    if [[ "$desired" != "$last_applied" ]]; then
        args=(connect publish --base-dir "$base_dir")
        if [[ "$desired" == off ]]; then args+=(--disable); fi
        if "$cli" "${args[@]}"; then last_applied=$desired; fi
    fi
    /bin/sleep 2 &
    wait $!
done
