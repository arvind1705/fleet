#!/usr/bin/env bash
# Host-local setup for devbox, called by `bin/fleet apply devbox`.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if ! command -v restic >/dev/null 2>&1 \
  || ! sudo test -s /etc/fleet/restic-password \
  || ! sudo test -f /root/.ssh/id_ed25519_fleet_backup; then
  echo "==> fleet backup not configured yet (see docs/backup.md); skipping timer install"
  exit 0
fi

sudo install -m 0755 "$DIR/backup/fleet-backup" /usr/local/sbin/fleet-backup
sudo install -m 0644 "$DIR/backup/fleet-backup.service" /etc/systemd/system/fleet-backup.service
sudo install -m 0644 "$DIR/backup/fleet-backup.timer" /etc/systemd/system/fleet-backup.timer
sudo systemctl daemon-reload
sudo systemctl enable --now fleet-backup.timer
echo "==> fleet-backup.timer enabled (daily encrypted backup to mini)"
