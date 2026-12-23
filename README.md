# Fleet

Configuration and tooling for the home machines, managed from the MacBook Air. Personal shell and editor config lives in [dotfiles](https://github.com/arvind1705/dotfiles).

| Machine | Hardware | Role | Runs |
| --- | --- | --- | --- |
| **devbox** (Linux, `ssh devbox`) | 2 cores / 4 threads, 8 GB, 1 TB HDD | Always-on edge and storage | Caddy, tailnet DNS, mDNS, fleet portal, media stack (Jellyfin, qBittorrent), shared Langfuse, monitoring (Gatus) |
| **mini** (macOS, `ssh macmini`) | Apple M-series, 24 GB, SSD | Compute | T3 Code, coding agents |

Rule of thumb: anything CPU- or memory-heavy goes on the mini; devbox keeps light, always-on, disk-bound jobs.

Fleet's [shared Langfuse stack](stacks/langfuse/README.md) runs independently on devbox.

[Monitoring](stacks/monitoring/README.md) on devbox checks every service and node from the inventory and sends alerts to Discord.

`inventory.json` is the single source of truth: nodes, which stacks each runs, and every service with its node, name and health check. The edge config, the portal and the agents are all generated from or read it.

## Names and access

All names resolve to devbox, which proxies each one to the machine that runs it (over Tailscale for the mini):

| Service | Tailnet name (anywhere) | LAN name |
| --- | --- | --- |
| Portal | `http://fleet.home.arpa` | `http://fleet.local`, `http://devbox.local` |
| Jellyfin | `http://jellyfin.home.arpa` | `http://jellyfin.local` |
| qBittorrent | `http://qbittorrent.home.arpa` | `http://qbittorrent.local` |
| T3 Code | `http://t3.home.arpa` | `http://t3.local` |
| Status (Gatus) | `http://status.home.arpa` | `http://status.local` |

Langfuse uses Tailscale Serve at `https://dev-linux.tail6f092f.ts.net:8443`.

`mini.home.arpa` and `devbox.home.arpa` point straight at each machine's tailnet IP.

- **`*.home.arpa`**: answered by dnsmasq on devbox, listening only on its tailnet IP (`fleet-dns.service`). It knows only the names generated from `inventory.json`; any other `home.arpa` name gets NXDOMAIN, and Caddy answers unknown host names with 404. It needs one Tailscale admin setting: **DNS → Nameservers → Add nameserver → Custom → `100.109.219.37`, restrict to domain `home.arpa`**. Works at home and away, on any device signed in to Tailscale.
- **`*.local`**: published on the LAN by Avahi on devbox (`fleet-mdns.service`), for devices without Tailscale such as the TV.
- The mini's fleet agent binds to loopback. T3 Code Nightly listens on port 3773 on all interfaces (network access enabled, `T3CODE_LAN=true`), so devbox reaches it directly on the tailnet (`tailnet_port_open`). Fleet manages the agent's Tailscale TCP route and the mini's direct HTTPS route.

## Network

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
- **Tailnet addresses** (`100.x`, `*.home.arpa`, `*.ts.net`) go through Tailscale. At home the peers still connect `direct` (via the router's NAT, never a relay), so traffic stays in the house, encrypted. Devbox's Caddy reaches the mini this way.

Tailscale per machine:

| Machine | Build | Starts | Updates |
| --- | --- | --- | --- |
| devbox | `tailscaled` from Tailscale's apt repo | systemd at boot | Tailscale auto-update |
| mini | Homebrew `tailscaled` as a root LaunchDaemon ([details](hosts/mini/README.md#tailscale)) | launchd at boot, before login | `brew upgrade tailscale` + restart the daemon |
| MacBook Air | Homebrew `tailscaled` as a root LaunchDaemon ([details](hosts/air/README.md#tailscale)) | launchd at boot, before login | `brew upgrade tailscale` + restart the daemon |

Tailscale admin console settings the fleet depends on: key expiry disabled for devbox, the mini and the Air, the mini's exit node approved, and the `home.arpa` split-DNS nameserver (above). Renaming a machine or changing its tailnet IP in the console strands its `tailscale serve` HTTPS routes; re-run `bin/fleet apply <node>`, and on the mini restart `tailscaled` if its outbound tailnet traffic stops.

## Layout

```
inventory.json            nodes, stacks, services
bin/fleet                 workstation CLI: sync, apply, status, stacks
agent/                    fleet-agent.py (Linux + macOS telemetry), systemd unit, launchd plist, installer
edge/                     devbox role: render.py -> Caddyfile, dnsmasq.conf, mDNS names, Gatus checks; setup-edge.sh
portal/                   the fleet dashboard (static; reads /inventory.json and /api/nodes/<node>/system)
stacks/                   Docker Compose stacks, stacks.sh, setup-stacks.sh, stack@.service
hosts/devbox/             devbox notes (README) and OS hardening in system/ (logind, ssh, wifi, apt, sysctl, zswap, media LAN filter)
hosts/mini/               Mac mini notes (README), setup-macos.sh, setup-tailscale.sh, sshd, launchd and on-demand commands
hosts/ssh_config.example  workstation SSH aliases (LAN, falling back to Tailscale)
rex/                      how Rex clients connect over SSH
docs/onboarding.md        checklist for adding a machine or handing the fleet to an agent
docs/config-in-git.md     fleet and dotfiles repos: what is in Git and how hosts sync
docs/kapitsa.md           on-demand local LLM server on the mini: start/stop commands and setup
scripts/                  inv.py (inventory queries), expose-tailnet.sh, validate.sh
```

## Workflow

Edit on the Air, then deploy the narrowest thing:

```bash
bin/fleet render            # review generated edge config in build/edge/
bash scripts/validate.sh    # syntax, render, Compose config with example env files
bin/fleet sync devbox       # copy committed files (keeps local data and secrets)
bin/fleet sync mini         # fast-forward the mini's main branch (push first)
bin/fleet apply devbox      # sync + edge role + agent + tailnet exposure (devbox)
bin/fleet apply mini        # sync + agent + tailnet exposure (mini)
bin/fleet status            # both machines via the portal API
bin/fleet check             # verify service and attachment routes from the Air
bin/fleet stacks devbox status
```

Each machine has `~/dev/fleet`. Commit tracked changes before deploying, and push to `origin/main` before deploying to the mini. The mini fast-forwards its local `main` to the Air's exact commit after verifying it against GitHub. On devbox, rsync copies the committed tree and only the assigned stacks, and `.deployed-revision` records the full commit ID. Files removed from Git can be retired separately on devbox. Private files such as `stacks/*/.env` stay on the machines.

First-time host setup: `hosts/devbox/system/setup-system.sh` (devbox OS) and `stacks/setup-stacks.sh` (stack env files, systemd units), then `bin/fleet apply <node>`.

## Portal and agents

`fleet-agent.py` runs on every node on `127.0.0.1:9108` (systemd `fleet-agent.service` on devbox, launchd `local.fleet.agent` on the mini). It reports CPU (per core), memory, swap, disk, network, top processes, containers with resource use, health of that node's services, and controllable stacks. The portal on devbox reads `/api/nodes/<node>/system` for each node; devbox's Caddy proxies that to the local agent or to the mini's agent over the tailnet. The portal pauses polling in hidden tabs. Open Details to request process lists and macOS Docker stats (`?details=1`, sampled asynchronously at most every 30 seconds). On devbox, workload CPU and memory use cgroup v2 deltas and memory.current minus inactive_file. One core is 100%. The I/O stall gauge is Linux PSI some avg10. The media stack can be started and stopped from the portal (`controls` in the inventory).

## Rebuilding from scratch

Order for a full reset; each host README has the numbered steps.

1. **Router:** DHCP reservations for every machine (see [Network](#network)).
2. **Tailscale admin console:** the `home.arpa` split-DNS nameserver (devbox's tailnet IP), then per machine: disable key expiry, approve the mini's exit node, keep the names `dev-linux`, `mac-mini` and `mac-air` and the tailnet IPs in `inventory.json`.
3. **devbox:** [Setup from scratch](hosts/devbox/README.md#setup-from-scratch). It is the edge, so it comes first.
4. **Mac mini:** [Setting up a Mac like this one](hosts/mini/README.md#setting-up-a-mac-like-this-one).
5. **Workstation (MacBook Air):** Tailscale with `hosts/air/setup-tailscale.sh` (not the app), dotfiles, this repo at `~/dev/fleet`, SSH keys and `~/.ssh/config` from `hosts/ssh_config.example`.
6. **Check:** `bin/fleet status`, `bin/fleet check`, the portal at `http://fleet.home.arpa`, and a reboot test of each server.

Private data is never in Git: `stacks/*/.env`, `~/data/media` on devbox, `~/.zsh/secrets.zsh`, EasyCLIProxyAPI's `~/Library/Application Support/com.cpa.gui`, Wi-Fi passwords, SSH keys. It stays host-local and is not copied anywhere by the fleet.

## Machines

- Per-host notes, boot behaviour and setup: [hosts/devbox/README.md](hosts/devbox/README.md), [hosts/mini/README.md](hosts/mini/README.md), [hosts/air/README.md](hosts/air/README.md) (workstation).
- Adding a machine: [docs/onboarding.md](docs/onboarding.md).
- Tailscale key expiry is disabled for devbox, the mini and the Air. Disable it for every new node too: an expired devbox key would take down `*.home.arpa` and the proxying to the mini.

## Adding a service

1. Add it to `services` in `inventory.json` (node, `upstream` as seen from its node, `health` path, containers). Set `name_host` to give it a route and a clickable portal card. A service reached at its own address (for example over `tailscale serve`) sets `url` instead, and its card links there. Set `"monitor": false` to omit it from the portal and skip its health probe while keeping its route.
2. If it runs on a non-edge node bound to loopback, `bin/fleet apply <node>` exposes its port on the tailnet.
3. `bin/fleet apply devbox` regenerates Caddy, DNS, mDNS names and the portal.
