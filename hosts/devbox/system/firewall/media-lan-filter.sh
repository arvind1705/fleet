#!/bin/sh
# Allow the media-server ports (Jellyfin, qBittorrent WebUI, torrent, Jellyfin discovery)
# only from the LAN subnet. Docker-published ports bypass INPUT, so this hooks DOCKER-USER.
set -eu
SUBNET="${SUBNET:-192.168.0.0/24}"
DEVBOX_IP="${DEVBOX_IP:-192.168.0.128}"
LAN_IFACES="${LAN_IFACES:-enp2s0 wlp3s0}"
CHAIN=MEDIA-LAN
TCP_PORTS="8096 8081 6881"
UDP_PORTS="6881 7359"
iptables -N "$CHAIN" 2>/dev/null || true
iptables -F "$CHAIN"
iptables -C DOCKER-USER -j "$CHAIN" 2>/dev/null || iptables -I DOCKER-USER 1 -j "$CHAIN"
for port in $TCP_PORTS; do
  for iface in $LAN_IFACES; do
    iptables -A "$CHAIN" -i "$iface" -s "$SUBNET" -p tcp -m conntrack --ctstate DNAT --ctorigdst "$DEVBOX_IP" --ctorigdstport "$port" -j ACCEPT
    iptables -A "$CHAIN" -i "$iface" -p tcp -m conntrack --ctstate DNAT --ctorigdst "$DEVBOX_IP" --ctorigdstport "$port" -j DROP
  done
done
for port in $UDP_PORTS; do
  for iface in $LAN_IFACES; do
    iptables -A "$CHAIN" -i "$iface" -s "$SUBNET" -p udp -m conntrack --ctstate DNAT --ctorigdst "$DEVBOX_IP" --ctorigdstport "$port" -j ACCEPT
    iptables -A "$CHAIN" -i "$iface" -p udp -m conntrack --ctstate DNAT --ctorigdst "$DEVBOX_IP" --ctorigdstport "$port" -j DROP
  done
done
iptables -A "$CHAIN" -j RETURN
