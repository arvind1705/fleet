# Network and access

[Service directory](../README.md#services) · [Inventory](../inventory.json) · [SSH aliases](../hosts/ssh_config.example) · [Edge renderer](../edge/render.py)

## Name resolution

Caddy on devbox handles the portal and named HTTP services. The portal reads both agents through the edge. Devbox reaches T3 Code and EasyCLIProxyAPI on the mini’s tailnet IP. Langfuse uses direct Tailscale HTTPS on devbox, with a separate signed attachment endpoint. Node records under `home.arpa` resolve to their own tailnet addresses. Devbox also serves the portal on its own name.

- **`*.home.arpa`**: answered by dnsmasq on devbox, listening only on its tailnet IP (`fleet-dns.service`). It knows only the names generated from `inventory.json`; any other `home.arpa` name gets NXDOMAIN, and Caddy answers unknown host names with 404. It needs one Tailscale admin setting: **DNS → Nameservers → Add nameserver → Custom → `100.109.219.37`, restrict to domain `home.arpa`**. Works at home and away, on any device signed in to Tailscale.
- **`*.local`**: published on the LAN by Avahi on devbox (`fleet-mdns.service`), for devices without Tailscale such as the TV.
- The mini's fleet agent binds to loopback. T3 Code runs headless via `t3 serve` (`com.t3tools.t3code.service`, `T3CODE_LAN=true`) and listens on port 3773 on all interfaces, so devbox reaches it directly on the tailnet (`tailnet_port_open`). Fleet manages the agent's Tailscale TCP route and the mini's direct HTTPS route; `t3 serve` also maintains its own `cloudflared` tunnel for mobile and remote access.

## LAN reservations

Home LAN `192.168.0.0/24` behind a TP-Link Archer C6 (`192.168.0.1`), with an Archer C64 access point on the same network. Sign in to the router's admin page with the TP-Link ID. DHCP hands out `192.168.0.100`–`.199` with 2-hour leases; the fleet machines have reservations, which the router lists as "Permanent" leases:

| Machine/interface | LAN IP | Reservation |
| --- | --- | --- |
| devbox Ethernet (`enp2s0`) | `192.168.0.128` | DHCP reservation for wired adapter MAC |
| devbox Wi-Fi (`wlp3s0`, disabled) | `192.168.0.172` | Existing reservation; radio soft-blocked |
| mini | `192.168.0.163` | macOS Private Wi-Fi Address, **Fixed** |
| MacBook Air | `192.168.0.141` | macOS Private Wi-Fi Address, **Fixed** |
| MacBook Pro | `192.168.0.115` | macOS Private Wi-Fi Address |

A Fixed private address stays the same only while the Mac remembers the network. If a Mac forgets and rejoins the Wi-Fi, check its address in Wi-Fi → network → Details and update the reservation. Devbox uses its wired IP (`192.168.0.128`), reserved against its Ethernet MAC. Its Wi-Fi radio is disabled with an rfkill soft block; the old `.172` reservation remains unused. MAC addresses are kept out of this public repo; the router's reservation list is the record.

Which path traffic takes depends on the address used, not on where the machines are:

- **LAN addresses** (`192.168.0.x`, `*.local`, the `ssh_config.example` LAN match) go straight over the home network.
- **Tailnet addresses** (`100.x`, `*.home.arpa`, `*.ts.net`) go through Tailscale. Use `tailscale status` to distinguish a direct connection from a relay. Devbox's Caddy reaches the mini this way.

## Tailscale by machine

| Machine | Build | Starts | Updates |
| --- | --- | --- | --- |
| devbox | `tailscaled` from Tailscale's apt repo | systemd at boot | Tailscale auto-update |
| mini | Homebrew `tailscaled` as a root LaunchDaemon ([details](../hosts/mini/README.md#tailscale)) | launchd at boot, before login | `brew upgrade tailscale` + restart the daemon |
| MacBook Air | Homebrew `tailscaled` as a root LaunchDaemon ([details](../hosts/air/README.md#tailscale)) | launchd at boot, before login | `brew upgrade tailscale` + restart the daemon |

Tailscale admin console settings the fleet depends on: key expiry disabled for devbox, the mini and the Air, the mini's exit node approved, and the `home.arpa` split-DNS nameserver (above). Renaming a machine or changing its tailnet IP in the console strands its `tailscale serve` HTTPS routes; re-run `bin/fleet apply <node>`, and on the mini restart `tailscaled` if its outbound tailnet traffic stops.

## Isolate a failure

1. Compare the LAN and tailnet addresses in the service directory. If only LAN names fail, check Avahi and `fleet-mdns` on devbox. If only split DNS fails, check `fleet-dns` and the Tailscale nameserver restriction.
2. Run `bin/fleet check` on the Air. Compare it with `bin/fleet status` for the upstream result. A healthy upstream with a failing route points to the proxy, name resolution or tailnet path.
3. Check `ssh devbox 'systemctl is-active caddy fleet-dns fleet-mdns avahi-daemon'`, `ssh devbox 'sudo tailscale serve status'` and `ssh macmini '/usr/local/bin/tailscale serve status'`. Check the mini’s listener if a proxied app returns 502.
4. Correct the [inventory](../inventory.json) and follow the [deployment guide](operations.md). Inspect old Serve routes separately when removing names. Applying the configured routes does not delete previous ones.
