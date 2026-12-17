#!/usr/bin/env bash
# =============================================================================
# Idempotent System Hardening & Configuration Setup for Linux Host
# =============================================================================
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "==> Skipping system setup: Not a Linux host."
  exit 0
fi

echo "==> Applying system configurations (may prompt for sudo)..."

# 1. Logind headless config (ignore lid close and idle sleep)
if [[ -d /etc/systemd/logind.conf.d ]]; then
  sudo cp "$DIR/logind/headless.conf" /etc/systemd/logind.conf.d/headless.conf
  sudo systemctl try-reload-or-restart systemd-logind.service || true
  echo "    ✓ logind headless config applied"
fi

# 2. SSH key-only authentication hardening
if [[ -d /etc/ssh/sshd_config.d ]]; then
  sudo cp "$DIR/ssh/01-key-only.conf" /etc/ssh/sshd_config.d/01-key-only.conf
  if sudo sshd -t; then
    sudo systemctl reload ssh || true
    echo "    ✓ sshd key-only config applied"
  else
    echo "    ✗ sshd config validation failed! Please check manually."
  fi
fi

# 3. Wi-Fi powersave disabling service
if [[ -f /usr/sbin/iw ]] || [[ -f /usr/bin/iw ]]; then
  sudo cp "$DIR/wifi/wifi-powersave-off.service" /etc/systemd/system/
  sudo systemctl daemon-reload
  sudo systemctl enable --now wifi-powersave-off.service || true
  echo "    ✓ wifi-powersave-off service enabled"
fi

# 4. Unattended upgrades configuration
if [[ -d /etc/apt/apt.conf.d ]]; then
  sudo cp "$DIR/apt/20auto-upgrades" /etc/apt/apt.conf.d/20auto-upgrades
  echo "    ✓ unattended upgrades config applied"
fi

# 5. Media LAN filter (iptables DOCKER-USER chain for the media-server ports)
if command -v iptables >/dev/null 2>&1; then
  "$DIR/firewall/install.sh"
fi

# 6. Sysctl performance tuning (swappiness & cache pressure for low-power host)
if [[ -d /etc/sysctl.d ]]; then
  sudo cp "$DIR/sysctl/99-devbox.conf" /etc/sysctl.d/99-devbox.conf
  sudo sysctl -p /etc/sysctl.d/99-devbox.conf || true
  echo "    ✓ sysctl low-swappiness & cache tuning applied"
fi

# 7. Enable DHCP on wired Ethernet and allow boot when either LAN interface is online.
if [[ -f "$DIR/netplan/90-fleet-ethernet.yaml" ]] && command -v netplan >/dev/null 2>&1; then
  sudo install -o root -g root -m 0600 "$DIR/netplan/90-fleet-ethernet.yaml" /etc/netplan/90-fleet-ethernet.yaml
  sudo netplan generate
  sudo netplan apply
  echo "    ✓ wired Ethernet DHCP enabled in Netplan"
fi

if [[ -f "$DIR/systemd/systemd-networkd-wait-online.service.d/override.conf" ]]; then
  sudo mkdir -p /etc/systemd/system/systemd-networkd-wait-online.service.d
  sudo cp "$DIR/systemd/systemd-networkd-wait-online.service.d/override.conf" /etc/systemd/system/systemd-networkd-wait-online.service.d/
  sudo systemctl daemon-reload
  echo "    ✓ network-online wait accepts Ethernet or Wi-Fi"
fi

# 8. Enable zswap compressed swap cache service
sudo cp "$DIR/zswap/zswap-enable.service" /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now zswap-enable.service || true
echo "    ✓ zswap compressed swap service enabled"

# 9. Laptop panel off 10 minutes after boot (devbox is a lid-open laptop).
if [[ -d /sys/class/backlight/intel_backlight ]]; then
  sudo cp "$DIR/display/devbox-display-off.service" "$DIR/display/devbox-display-off.timer" /etc/systemd/system/
  sudo systemctl daemon-reload
  sudo systemctl enable devbox-display-off.timer
  echo "    ✓ display-off timer enabled"
fi

# 10. Passwordless sudo for this user (bin/fleet and expose-tailnet.sh use sudo -n).
tmp="$(mktemp)"
sed "s/__USER__/$(id -un)/" "$DIR/sudoers/90-nopasswd" > "$tmp"
if sudo visudo -cf "$tmp" >/dev/null; then
  sudo install -o root -g root -m 0440 "$tmp" "/etc/sudoers.d/90-$(id -un)-nopasswd"
  echo "    ✓ passwordless sudo for $(id -un)"
fi
rm -f "$tmp"

echo "==> System setup complete."
