#!/usr/bin/env bash
# Install and start media-lan-filter, then retire its predecessor (devdeps-lan-filter).
# Idempotent; the old chain is removed only after the new one is hooked into DOCKER-USER.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

sudo install -m 0755 "$DIR/media-lan-filter.sh" /usr/local/sbin/media-lan-filter
sudo install -m 0644 "$DIR/media-lan-filter.service" /etc/systemd/system/media-lan-filter.service
sudo systemctl daemon-reload
sudo systemctl enable --quiet media-lan-filter.service
sudo systemctl restart media-lan-filter.service
sudo iptables -C DOCKER-USER -j MEDIA-LAN

if [[ -f /etc/systemd/system/devdeps-lan-filter.service ]]; then
  sudo systemctl disable --now --quiet devdeps-lan-filter.service || true
  sudo rm -f /etc/systemd/system/devdeps-lan-filter.service /usr/local/sbin/devdeps-lan-filter
  sudo systemctl daemon-reload
fi
while sudo iptables -C DOCKER-USER -j DEVDEPS-LAN 2>/dev/null; do
  sudo iptables -D DOCKER-USER -j DEVDEPS-LAN
done
if sudo iptables -S DEVDEPS-LAN >/dev/null 2>&1; then
  sudo iptables -F DEVDEPS-LAN
  sudo iptables -X DEVDEPS-LAN
fi
# media-lan-filter owns firewall persistence. A saved iptables-persistent snapshot would
# restore stale Docker rules (old container IPs) and retired chains at every boot.
if systemctl is-enabled --quiet netfilter-persistent.service 2>/dev/null; then
  sudo systemctl disable --quiet netfilter-persistent.service
fi
sudo rm -f /etc/iptables/rules.v4 /etc/iptables/rules.v6
echo "    ✓ media-lan-filter active (chain MEDIA-LAN)"
