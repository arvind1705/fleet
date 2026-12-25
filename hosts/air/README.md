# MacBook Air (workstation)

The workstation: it holds the source-of-truth checkout of this repo and runs `bin/fleet`. It is a client only (Remote Login off, no Rex server reachable from other machines), it is not a fleet node in `inventory.json`, and it moves between networks. On the tailnet it is `mac-air` (`100.125.100.71`); on the home Wi-Fi see [Network](../../docs/network.md).

## Tailscale

Since 2026-12-13 the Air runs the open-source `tailscaled` as a system daemon, not the Tailscale app, so it connects at boot, before login. It came back on the tailnet 44 seconds after a reboot test.

- `hosts/air/setup-tailscale.sh [--ssh] [--auth-key-file FILE]`, run on the Air as your user (it asks for sudo). If `Tailscale.app` is installed it migrates from it: it backs up the app's prefs and a zip of the app to `~/Backups/tailscale-setup-air-<date>/`, carries over accept-routes, DNS, exit node, LAN access and shields-up, removes the app, and puts it back if the daemon doesn't reach Running. Without the app it does a fresh install. With no auth key it prints a login URL.
- Same layout as the mini ([details](../mini/README.md#tailscale)): Homebrew `tailscale`, root LaunchDaemon `com.tailscale.tailscaled`, state in `/var/db/tailscale`, `/usr/local/bin/tailscale` symlinked to the Homebrew CLI, `/etc/resolver/*` written by `tailscaled`.
- Operator is `aravindg`, so the CLI needs no sudo. It replaces the menu-bar app:
  - `tailscale up` / `tailscale down`. `down` persists across reboots until the next `up`.
  - `tailscale set --exit-node=mac-mini --exit-node-allow-lan-access`, and `tailscale set --exit-node=` to stop.
  - `tailscale status`, `tailscale netcheck`.
- Changing networks, sleep and wake need nothing: `tailscaled` follows interface changes and reconnects by itself. For a captive portal, sign in to it in the browser as usual.
- Taildrop: the daemon keeps received files in its inbox, and nothing moves them automatically. Run `tailscale file get --conflict=rename ~/Downloads` to collect them. If that fails with "operation not permitted", macOS is blocking the CLI from `~/Downloads`.
- Tailscale SSH is off. `--ssh` turns it on, which would make the Air reachable over SSH from the tailnet.
- Not checked yet: whether ordinary DNS lookups go through an exit node. `tailscaled` on macOS only writes per-domain `/etc/resolver` files, so on public Wi-Fi other lookups may still go to the network's DNS server.
- Admin console: key expiry disabled. The 2026-12-13 migration created a new machine (`mac-air-1`, new IP); the old app machine was deleted and the new one renamed to `mac-air`. After a rename or IP change, restart `tailscaled` if outbound tailnet traffic stops.
- Upgrade: `brew upgrade tailscale && sudo launchctl kickstart -k system/com.tailscale.tailscaled`.

## EasyCLIProxyAPI

The [login agent](local.fleet.cliproxy.plist) forwards Air loopback to the mini over SSH using its Tailscale IP and the existing macmini SSH alias. Use http://127.0.0.1:8317/v1 with a mini API key or open http://127.0.0.1:8317/management.html. The mini must be online. No app state is replicated.

Install from the repository root with `install -m 644 hosts/air/local.fleet.cliproxy.plist ~/Library/LaunchAgents/` and `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.fleet.cliproxy.plist`. To disable, run `launchctl bootout gui/$(id -u)/local.fleet.cliproxy` and remove the installed plist. Without forwarding, the direct tailnet base URL is http://100.85.3.99:8317/v1.
