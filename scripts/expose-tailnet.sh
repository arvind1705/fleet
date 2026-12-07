#!/usr/bin/env bash
# Apply the inventory's tailnet HTTPS routes and the TCP routes the edge needs.
set -euo pipefail

FLEET_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INV="$FLEET_DIR/scripts/inv.py"
node="$(python3 "$INV" node)"
if [[ "$(uname -s)" == Darwin ]]; then
  ts=(/Applications/Tailscale.app/Contents/MacOS/Tailscale)
else
  ts=(sudo -n tailscale)
fi

if [[ "$(python3 "$INV" get "nodes.$node.edge" 2>/dev/null || true)" != True ]]; then
  for port in $(python3 "$INV" serve-ports "$node"); do
    "${ts[@]}" serve --bg --yes --tcp "$port" "tcp://127.0.0.1:$port" >/dev/null
    echo "    tailnet :$port -> 127.0.0.1:$port"
  done
fi
for route in $(python3 "$INV" serve-https "$node"); do
  "${ts[@]}" serve --bg --yes --https "${route%:*}" "http://127.0.0.1:${route#*:}" >/dev/null
  echo "    tailnet HTTPS :${route%:*} -> 127.0.0.1:${route#*:}"
done
"${ts[@]}" serve status
