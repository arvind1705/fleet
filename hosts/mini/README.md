# Mac mini (compute node)

Headless Mac (Apple M-series, 24 GB, SSD) on Wi-Fi at `192.168.0.163` (DHCP reservation; see [Network](../../docs/network.md)) and `100.85.3.99` on the tailnet (`mac-mini`). Real short username `aravind-mac-mini` (home `/Users/aravind-mac-mini`), with the login alias `aravind`.

Runs: headless T3 Code (`t3 serve` + `cloudflared`), Rex, coding agents, and EasyCLIProxyAPI (CLI proxy; listens on all interfaces at 8317, reached as `http://cliproxy.local` / `cliproxy.home.arpa` through the devbox edge). Kapitsa (local LLM server) is installed but **on demand only** — stopped by default and not started at boot or login; see [Kapitsa](#kapitsa) and [docs/kapitsa.md](../../docs/kapitsa.md).

## What starts after a reboot

| Layer | What | How |
|---|---|---|
| Power | Boots after a power cut, never sleeps | `pmset autorestart 1`, `sleep 0` |
| Login | Logs in automatically | Auto-login as `aravind-mac-mini` (needs FileVault off) |
| Tailscale | `tailscaled` system daemon (Homebrew build), up before login | `/Library/LaunchDaemons/com.tailscale.tailscaled.plist`, state in `/var/db/tailscale` |
| Apps at login | OrbStack, Rex, EasyCLIProxyAPI (its own `EasyCLIProxyAPI.plist` agent, `--autostart`) | Each app's "start at login" setting |
| T3 Code (headless) | `com.t3tools.t3code.service` launches standalone `~/.t3/runtime/launcher/t3 __service-launcher` → `t3 serve`, `t3-resource-monitor`, and `cloudflared` tunnel (no desktop `.app` installed) | `~/Library/LaunchAgents/com.t3tools.t3code.service.plist` (managed by `t3 service`) |
| Fleet launchd agents | `local.fleet.agent`, `local.fleet.devbox-watch` and `local.fleet.ups-watch` (`bin/fleet apply mini`) | `~/Library/LaunchAgents` |
| Kapitsa (manual) | `ai.nace.kapitsa.qwen35-4b` is installed with `RunAtLoad` off and no `KeepAlive`, so it does **not** start at boot or login | `~/Library/LaunchAgents`, `kapitsa-start` / `kapitsa-stop` |
| Tailnet ports | 9108 (agent), T3 Code over HTTPS (`https://mac-mini.<tailnet>.ts.net` -> 3773) | `tailscale serve`, persisted by Tailscale |
| T3 Code for the edge proxy | 3773, reached directly (`t3 serve` listens on all interfaces) | `T3CODE_LAN=true` in `~/.t3/service.env` (`setup-macos.sh`) |
| EasyCLIProxyAPI for the edge proxy | 8317, reached directly (listens on all interfaces) | `cli-proxy-api` supervised by `EasyCLIProxyAPI` (`cpa-gui`) |

The Fleet portal links EasyCLIProxyAPI's management page (`http://cliproxy.local/management.html`) and
health-checks `GET /` through the edge. Fleet never calls its management API: failed management
requests get the caller's IP banned, and through the edge every browser shares devbox's tailnet IP.
Keep `EasyCLIProxyAPI.app` (`cpa-gui`) running rather than replacing it with a bare `cli-proxy-api`
LaunchAgent: `cli-proxy-api` handles the proxy, `codex-quota-scheduler` plugin and 15-minute OAuth
refresh on its own, while `cpa-gui` exclusively runs the live `usage.db` telemetry collector and
automatic `cpa-core` binary updates.

## T3 Code (headless)

The mini runs T3 Code **headless only** — `/Applications/T3 Code (Nightly).app` is not installed, and
the mini is controlled remotely from the [MacBook Air](../air/README.md) desktop app and the mobile app.

- **Runtime:** `~/Library/LaunchAgents/com.t3tools.t3code.service.plist` (`RunAtLoad`, `KeepAlive`)
  starts `~/.t3/runtime/launcher/t3 __service-launcher`, which spawns the standalone arm64 binary
  `~/.t3/runtime/versions/<version>/t3 serve`, `t3-resource-monitor`, and `~/.t3/tools/cloudflared/...`
  with `T3CODE_HOME=~/.t3`. Logs write to `~/Library/Logs/T3Code/boot-service.log`.
- **Browser tooling:** T3 ships its own bundled `chrome-headless-shell` under `~/.t3/tools/`; system
  Google Chrome is not installed on the mini.
- **Access paths:**
  - `*:3773` directly on LAN/tailnet (`T3CODE_LAN=true` in `~/.t3/service.env`), proxied by devbox edge
    as `http://t3.local` and `http://t3.home.arpa`.
  - Tailscale Serve HTTPS at `https://mac-mini.<tailnet>.ts.net` → `http://127.0.0.1:3773`.
  - Cloudflare Tunnel (`cloudflared`, managed by `t3 serve`) for mobile and remote access.
- **Maintenance:** The headless runtime updates and manages its own service independently of the
  desktop app:

```sh
~/.t3/runtime/versions/<version>/t3 service status
~/.t3/runtime/versions/<version>/t3 update --channel nightly
launchctl kickstart -k "gui/$(id -u)/com.t3tools.t3code.service"
```

## Devbox watchdog

The launchd agent `local.fleet.devbox-watch` runs `hosts/mini/bin/fleet-devbox-watch` every 60 seconds and posts to Discord if devbox is unreachable for 5 checks (5 minutes) and when it recovers. Its webhook lives in `~/.config/fleet/discord-webhook` (mode `600`), copied from devbox's monitoring `.env`; logs go to `~/Library/Logs/fleet-devbox-watch.log`.

## Kapitsa

Kapitsa serves `qwen3.5-4b` on `0.0.0.0:8025` (API key required) only while switched on. It is stopped by default and does not start at boot or login. The full setup is in [docs/kapitsa.md](../../docs/kapitsa.md).

```sh
kapitsa-start    # start on demand and wait for /health
kapitsa-stop     # stop and unload the launchd job
kapitsa-status   # running, loaded but idle, or stopped
```

`bin/fleet apply mini` links these commands from `hosts/mini/bin/` into `~/.local/bin`. The launch agent is `ai.nace.kapitsa.qwen35-4b`; its plist is mode `600` because it holds the API key. The server runs with `--context 131072` (the agents' 128K window), `--disk-cache 8G` and `--idle-unload 10`.

## UPS

Keep idle sleep disabled on both AC and UPS power (`pmset -c sleep 0` and `pmset -u sleep 0`). Check both profiles with `pmset -g custom`. Verify `pmset -g ups` separately. The deployed shutdown thresholds are 25% charge or 10 minutes remaining. The [baseline](setup-macos.sh) sets sleep policy only for the UPS profile. It does not set shutdown thresholds. Check these manually on a rebuilt host. The 30% Gatus alert is an earlier warning.

A UT2200EG UPS connects over USB (`Transport Type: USB`, `Type: UPS`) to the mini's **front** USB-C port — hub `2-1` (Apple USB2.0 Hub `05ac:800f`, per-port power switching) port 4; the Apple Watch cable is on port 1 of the same hub. macOS exposes its battery through `pmset -g ps` / `pmset -g ps -xml`; no NUT or other driver is installed. The fleet agent reads the plist and publishes `percent`, `source` (`AC Power` / `Battery Power`), `on_battery`, `low_battery`, `charging`, `runtime_minutes`, `transport` and `voltage` under `ups` in `/system`; the portal shows a UPS meter on the mini's card and a UPS block in Details. Gatus checks the mini's UPS (`"ups": true` in `inventory.json`): it alerts through Discord when the UPS switches to battery or drops to/below `monitoring.defaults.ups_percent` (30%).

After a power outage the UPS's USB chip can wedge: it vanishes from the USB bus entirely, `pmset` stops listing it, and neither `ioupsd` restarts nor a USB bus reset revives it — only cutting its USB power (VBUS) does, which is what manual replugging achieves. The launchd agent `local.fleet.ups-watch` runs `hosts/mini/bin/fleet-ups-watch` every 60 seconds: if `pmset` has no UT2200EG for 2 checks, it power-cycles front hub port 4 with `uhubctl -l 2-1 -p 4 -a cycle -d 5` (at most once per 10 minutes), and posts to Discord only if the UPS data is still missing after 5 checks (and when it recovers) so successful auto-recovery stays silent. Requires `uhubctl` (`brew install uhubctl`; macOS 26+ needs libusb 1.0.30+). Logs go to `~/Library/Logs/fleet-ups-watch.log`, state to `~/.local/state/fleet/ups-watch`. Verify the hub location with `uhubctl` if the front ports are ever re-cabled. If `pmset` stops listing the UPS and the watchdog does not recover it within ~10 minutes, replug the cable by hand.

## Setting up a Mac like this one

Run these in order on a fresh Mac. Steps marked *manual* need the GUI or a password.

1. **macOS (manual):** create the admin user (short name `aravind-mac-mini`; add `aravind` as an alias in Users & Groups › Advanced Options). Turn FileVault **off**, set **Automatically log in as** this user, leave automatic macOS updates on.
2. **Wi-Fi (manual):** join the home network, open Wi-Fi › network › Details, set **Private Wi-Fi Address** to **Fixed**, and reserve the address it shows on the router at `192.168.0.163` (see [Network](../../docs/network.md)). Never turn Wi-Fi off remotely (see Notes).
3. **SSH key:** add the workstation's public key to `~/.ssh/authorized_keys`, and add the `macmini` entry to the workstation's `~/.ssh/config` (see `../ssh_config.example`).
4. **Homebrew and dotfiles:** install [Homebrew](https://brew.sh), clone `arvind1705/dotfiles` to `~/dev/dotfiles` and run `./install.sh --dotfiles` (shell config and the Brewfile). Copy `~/.zsh/secrets.zsh` from the workstation by hand, never through Git.
5. **Fleet repo:** `git clone https://github.com/arvind1705/fleet.git ~/dev/fleet`.
6. **Baseline:** `hosts/mini/setup-macos.sh`: Remote Login with key-only sshd, power (restart after power loss, never sleep, wake on LAN), AirPlay Receiver off, `T3CODE_LAN=true` in `~/.t3/service.env`, and the Rex config link.
7. **Tailscale:** `hosts/mini/setup-tailscale.sh <auth-key-file>` (see [Tailscale](#tailscale)). Don't install the Tailscale app. In the admin console: name it `mac-mini`, disable key expiry, approve the exit node. If its tailnet IP isn't `100.85.3.99`, either set that IP in the console or update `tailscale_ip` in `inventory.json`.
8. **Apps and headless services (manual):**
   - **T3 Code (headless):** install the standalone runtime and boot service (`t3 service install`, creating `com.t3tools.t3code.service.plist`), then link the mini from the MacBook Air or mobile app. Do not install `/Applications/T3 Code (Nightly).app` or `local.t3code.autostart.plist`.
   - **Rex**, start at login on. It is reached over SSH ([connection guide](../../docs/rex.md)). `setup-macos.sh` links `~/.config/rex/init.lua` to `hosts/mini/rex/init.lua` (key bindings).
   - **OrbStack**, start at login on.
   - **EasyCLIProxyAPI**, start at login on (`EasyCLIProxyAPI.plist` with `--autostart`). Its config and credentials live in `~/Library/Application Support/com.cpa.gui` and stay private. Sign in through the app on a fresh install. Fleet only health-checks `GET /` and never uses its management key; remote management must stay allowed in the app for the `cliproxy` link to work.
9. **Fleet:** from the workstation, `bin/fleet apply mini` (agent and the tailnet serve routes for 9108 and T3 HTTPS), then `bin/fleet apply devbox`, `bin/fleet status` and `bin/fleet check`.
10. **Reboot test:** `sudo shutdown -r now`, then check tailnet access and run `bin/fleet check` on the Air. Verify `launchctl list | grep -E 'local\.fleet|t3tools'` on the mini after login.

Optional headless tuning, done on this mini: Spotlight indexing off (`sudo mdutil -a -i off`), Apple Intelligence off (`RemoveMacAI`), AirPlay Receiver off (`defaults write com.apple.airplay AirPlayReceiverEnabled -bool false`, closing TCP `5000`/`7000`), `WeatherMenu` disabled/booted out, Google Chrome omitted (T3 uses its own `chrome-headless-shell`), and iCloud Photos and Desktop & Documents sync off (System Settings). `launchctl disable` of SIP-protected Apple agents under `/System/Library/LaunchAgents` does not prevent them from loading after a reboot, so prefer System Settings and `defaults` where available.

## Tailscale

The mini runs the open-source `tailscaled` as a system daemon, not the Tailscale app. The app only starts after login, turned itself off at launch, and needed a `tailscale up` helper to come back after a reboot.

- `hosts/mini/setup-tailscale.sh [auth-key-file]` does all of this. It refuses to run while `Tailscale.app` is installed.
- Install: `brew install --formula tailscale`, then a root LaunchDaemon `com.tailscale.tailscaled` running `/opt/homebrew/opt/tailscale/bin/tailscaled --statedir=/var/db/tailscale` (`RunAtLoad`, `KeepAlive`). Don't use `sudo brew services` (root-owned files in the Cellar) or the default state dir `/Library/Tailscale` (the app's).
- Join: `sudo tailscale up --auth-key=file:<key> --hostname=mac-mini --advertise-exit-node --accept-routes --operator=aravind-mac-mini`. The operator lets `tailscale` and `tailscale serve` run without sudo.
- `/usr/local/bin/tailscale` is a symlink to the Homebrew CLI; the agent and `scripts/expose-tailnet.sh` call that path.
- DNS: `tailscaled` writes `/etc/resolver/*` files ("Added by tailscaled") for the tailnet, split-DNS domains such as `home.arpa`, and MagicDNS reverse zones. Don't hand-edit them.
- Upgrade: `brew upgrade tailscale && sudo launchctl kickstart -k system/com.tailscale.tailscaled`.
- Migrating from the app (as done on 2026-12-12): review `tailscale serve status`; remove any `tailscale up` helper agent; `tailscale down`; quit the app and turn off its start at login; delete `/Applications/Tailscale.app`; run `setup-tailscale.sh`; in the console delete the old machine, rename the new one and restore its IP; `sudo launchctl kickstart -k system/com.tailscale.tailscaled` (outbound tailnet traffic stalls after a live IP change); `bin/fleet apply mini`. Run `systemextensionsctl gc` (macOS 27+) to purge the orphaned `io.tailscale.ipn.macsys.network-extension` (clears completely on the next reboot).

## CodeCommit (work repos)

The mini is the only machine with an AWS login: SSO profile `self` in `~/.aws/config` (`sso-session` format with `sso:account:access`, so the CLI refreshes tokens on its own). Sign in about once a workday with `aws sso login --profile self`. Workstation access depends on separate client configuration. Fleet does not install a CodeCommit credential helper on the Air.

- Work repos use `codecommit://self@<repo>` remotes (`git-remote-codecommit` in `~/.local/bin`, which non-interactive SSH sessions also have on `PATH`).
- `~/.gitconfig` scopes the AWS credential helper to CodeCommit and puts a blank `helper =` first, so `osxkeychain` never stores the 15-minute SigV4 passwords. Before this, the Keychain held about 4,500 of them.

  ```ini
  [credential "https://git-codecommit.us-east-1.amazonaws.com"]
  	helper =
  	helper = \"!f() { if test \\\"$1\\\" = get; then aws --profile self codecommit credential-helper get; fi; }; f\"
  	useHttpPath = true
  ```

  The helper answers only `get`, so Git doesn't start the AWS CLI again for `store`.

- VS Code uses Homebrew Git (`git.path`) with autofetch off, to avoid concurrent SSO token refreshes from several open repos.

## Notes

- Fleet pulls the public GitHub repository over HTTPS. For private dotfiles use the [workstation procedure](../../docs/config-in-git.md#dotfiles-updates).
- `sudo` on the mini needs the user's password.
- Rex is reached over SSH only (`ssh://macmini`): no network listener, and Settings › Server › Tailscale › "Serve over Tailscale" stays off.
- Rex config: `~/.config/rex/init.lua` is a symlink to `hosts/mini/rex/init.lua` in the fleet clone. Edit it here, push, `bin/fleet sync mini`, then `ssh macmini "'/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex' config reload"`.
- macOS restarts for automatic updates; the setup above brings everything back.
- The mini has no Ethernet, so Wi-Fi is its only link. Don't turn Wi-Fi off remotely: macOS keeps it off across reboots, and the mini comes back offline until someone runs `networksetup -setairportpower en1 on` at the console (this happened on 2026-12-12).
- T3 Code sometimes comes up listening only on `127.0.0.1:3773` after a reboot (seen when Wi-Fi was off at login), which makes `t3.home.arpa` return 502 while `https://mac-mini.<tailnet>.ts.net` still works. Check with `lsof -nP -iTCP:3773 -sTCP:LISTEN`; restarting the headless service with `launchctl kickstart -k "gui/$(id -u)/com.t3tools.t3code.service"` restores the `*:3773` listener.
