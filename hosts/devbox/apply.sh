#!/usr/bin/env bash
set -euo pipefail
dir="$(cd "$(dirname "$0")" && pwd)"
unit=fleet-playback.service
if ! cmp -s "$dir/$unit" "/etc/systemd/system/$unit"; then
  sudo install -m 0644 "$dir/$unit" "/etc/systemd/system/$unit"
  sudo systemctl daemon-reload
fi
sudo systemctl enable --quiet "$unit"
if systemctl is-active --quiet stack@media-server; then
  sudo systemctl restart "$unit"
fi
