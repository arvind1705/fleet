# Mac mini (compute node)

Headless Mac (Apple M-series, 24 GB, SSD) on Wi-Fi at `192.168.0.163` (DHCP reservation; see [Network](../../README.md#network)) and `100.85.3.99` on the tailnet (`mac-mini`). Real short username `aravind-mac-mini` (home `/Users/aravind-mac-mini`), with the login alias `aravind`.

Runs: T3 Code, Rex, coding agents, and EasyCLIProxyAPI (CLI proxy; listens on all interfaces at 8317, reached as `http://cliproxy.local` / `cliproxy.home.arpa` through the devbox edge). Kapitsa (local LLM server) is installed but **on demand only** — stopped by default and not started at boot or login; see [Kapitsa](#kapitsa) and [docs/kapitsa.md](../../docs/kapitsa.md).

## What starts after a reboot

| Layer | What | How |
|---|---|---|
| Power | Boots after a power cut, never sleeps | `pmset autorestart 1`, `sleep 0` |
| Login | Logs in automatically | Auto-login as `aravind-mac-mini` (needs FileVault off) |
| Tailscale | `tailscaled` system daemon (Homebrew build), up before login | `/Library/LaunchDaemons/com.tailscale.tailscaled.plist`, state in `/var/db/tailscale` |
| Apps at login | OrbStack, Rex, EasyCLIProxyAPI (its own `EasyCLIProxyAPI.plist` agent, `--autostart`) | Each app's "start at login" setting |
| launchd agents | `local.fleet.agent`, `local.fleet.devbox-watch` and `local.fleet.ups-watch` (`bin/fleet apply mini`), `local.t3code.autostart` (`setup-macos.sh`), `local.t3-mobile-publishing` (`bin/fleet apply mini t3-alerts`) | `~/Library/LaunchAgents` |
| Kapitsa (manual) | `ai.nace.kapitsa.qwen35-4b` is installed with `RunAtLoad` off and no `KeepAlive`, so it does **not** start at boot or login | `~/Library/LaunchAgents`, `kapitsa-start` / `kapitsa-stop` |
| Tailnet ports | 9108 (agent), T3 Code over HTTPS (`https://mac-mini.<tailnet>.ts.net` -> 3773) | `tailscale serve`, persisted by Tailscale |
| T3 Code for the edge proxy | 3773, reached directly (T3 listens on all interfaces) | `T3CODE_LAN=true` in `~/.t3/service.env` (`setup-macos.sh`) |
| EasyCLIProxyAPI for the edge proxy | 8317, reached directly (listens on all interfaces) | the app itself |

The Fleet portal links EasyCLIProxyAPI's management page (`http://cliproxy.local/management.html`) and
health-checks `GET /` through the edge. Fleet never calls its management API: failed management
requests get the caller's IP banned, and through the edge every browser shares devbox's tailnet IP.

## Devbox watchdog

The launchd agent `local.fleet.devbox-watch` runs `hosts/mini/bin/fleet-devbox-watch` every 60 seconds and posts to Discord if devbox is unreachable for 5 checks (5 minutes) and when it recovers. Its webhook lives in `~/.config/fleet/discord-webhook` (mode `600`), copied from devbox's monitoring `.env`; logs go to `~/Library/Logs/fleet-devbox-watch.log`.

## Kapitsa

Kapitsa serves `qwen3.5-4b` on `0.0.0.0:8000` (API key required) only while switched on. It is stopped by default and does not start at boot or login. The full setup is in [docs/kapitsa.md](../../docs/kapitsa.md).

```sh
kapitsa-start    # start on demand and wait for /health
kapitsa-stop     # stop and unload the launchd job
kapitsa-status   # running, loaded but idle, or stopped
```

`bin/fleet apply mini` links these commands from `hosts/mini/bin/` into `~/.local/bin`. The launch agent is `ai.nace.kapitsa.qwen35-4b`; its plist is mode `600` because it holds the API key. The server runs with `--context 131072` (the agents' 128K window), `--disk-cache 8G` and `--idle-unload 10`.

## UPS

Keep idle sleep disabled on both AC and UPS power (`pmset -c sleep 0` and `pmset -u sleep 0`). Check both profiles with `pmset -g custom`. The separate UPS shutdown protections remain active.

A UT2200EG UPS connects over USB (`Transport Type: USB`, `Type: UPS`) to the mini's **front** USB-C port — hub `2-1` (Apple USB2.0 Hub `05ac:800f`, per-port power switching) port 4; the Apple Watch cable is on port 1 of the same hub. macOS exposes its battery through `pmset -g ps` / `pmset -g ps -xml`; no NUT or other driver is installed. The fleet agent reads the plist and publishes `percent`, `source` (`AC Power` / `Battery Power`), `on_battery`, `low_battery`, `charging`, `runtime_minutes`, `transport` and `voltage` under `ups` in `/system`; the portal shows a UPS meter on the mini's card and a UPS block in Details. Gatus checks the mini's UPS (`"ups": true` in `inventory.json`): it alerts through Discord when the UPS switches to battery or drops to/below `monitoring.defaults.ups_percent` (30%).

After a power outage the UPS's USB chip can wedge: it vanishes from the USB bus entirely, `pmset` stops listing it, and neither `ioupsd` restarts nor a USB bus reset revives it — only cutting its USB power (VBUS) does, which is what manual replugging achieves. The launchd agent `local.fleet.ups-watch` runs `hosts/mini/bin/fleet-ups-watch` every 60 seconds: if `pmset` has no UT2200EG for 2 checks, it power-cycles front hub port 4 with `uhubctl -l 2-1 -p 4 -a cycle -d 5` (at most once per 10 minutes), and posts to Discord only if the UPS data is still missing after 5 checks (and when it recovers) so successful auto-recovery stays silent. Requires `uhubctl` (`brew install uhubctl`; macOS 26+ needs libusb 1.0.30+). Logs go to `~/Library/Logs/fleet-ups-watch.log`, state to `~/.local/state/fleet/ups-watch`. Verify the hub location with `uhubctl` if the front ports are ever re-cabled. If `pmset` stops listing the UPS and the watchdog does not recover it within ~10 minutes, replug the cable by hand.

## Setting up a Mac like this one

Run these in order on a fresh Mac. Steps marked *manual* need the GUI or a password.

1. **macOS (manual):** create the admin user (short name `aravind-mac-mini`; add `aravind` as an alias in Users & Groups › Advanced Options). Turn FileVault **off**, set **Automatically log in as** this user, leave automatic macOS updates on.
2. **Wi-Fi (manual):** join the home network, open Wi-Fi › network › Details, set **Private Wi-Fi Address** to **Fixed**, and reserve the address it shows on the router at `192.168.0.163` (see [Network](../../README.md#network)). Never turn Wi-Fi off remotely (see Notes).
3. **SSH key:** add the workstation's public key to `~/.ssh/authorized_keys`, and add the `macmini` entry to the workstation's `~/.ssh/config` (see `../ssh_config.example`).
4. **Homebrew and dotfiles:** install [Homebrew](https://brew.sh), clone `arvind1705/dotfiles` to `~/dev/dotfiles` and run `./install.sh --dotfiles` (shell config and the Brewfile). Copy `~/.zsh/secrets.zsh` from the workstation by hand, never through Git.
5. **Fleet repo:** `git clone https://github.com/arvind1705/fleet.git ~/dev/fleet`.
6. **Baseline:** `hosts/mini/setup-macos.sh`: Remote Login with key-only sshd, power (restart after power loss, never sleep, wake on LAN), the T3 Code launch agent, `T3CODE_LAN=true` and the Rex config link.
7. **Tailscale:** `hosts/mini/setup-tailscale.sh <auth-key-file>` (see [Tailscale](#tailscale)). Don't install the Tailscale app. In the admin console: name it `mac-mini`, disable key expiry, approve the exit node. If its tailnet IP isn't `100.85.3.99`, either set that IP in the console or update `tailscale_ip` in `inventory.json`.
8. **Apps (manual):**
   - **T3 Code (Nightly)**, signed in; it starts at login through `local.t3code.autostart`.
   - **Rex**, start at login on. It is reached over SSH (`../../rex/README.md`). `setup-macos.sh` links `~/.config/rex/init.lua` to `hosts/mini/rex/init.lua` (key bindings).
   - **OrbStack**, start at login on.
   - **EasyCLIProxyAPI**, start at login on. Its config and credentials live in `~/Library/Application Support/com.cpa.gui` and are private: restore them from a backup or sign in again in the app. Fleet only health-checks `GET /` and never uses its management key; remote management must stay allowed in the app for the `cliproxy` link to work.
9. **Fleet:** from the workstation, `bin/fleet apply mini` (agent and the tailnet serve routes for 9108 and T3 HTTPS), then `bin/fleet apply mini t3-alerts`, `bin/fleet apply devbox`, `bin/fleet status` and `bin/fleet check`.
10. **Reboot test:** `sudo shutdown -r now`, then from devbox check that the mini is back on the tailnet and `bin/fleet check` passes.

Optional headless tuning, done on this mini: Spotlight indexing off (`sudo mdutil -a -i off`), Apple Intelligence off, iCloud Photos and Desktop & Documents sync off (System Settings). `launchctl disable` of Apple agents does not survive a reboot, so use the settings instead.

## Tailscale

The mini runs the open-source `tailscaled` as a system daemon, not the Tailscale app. The app only starts after login, turned itself off at launch, and needed a `tailscale up` helper to come back after a reboot.

- `hosts/mini/setup-tailscale.sh [auth-key-file]` does all of this. It refuses to run while `Tailscale.app` is installed.
- Install: `brew install --formula tailscale`, then a root LaunchDaemon `com.tailscale.tailscaled` running `/opt/homebrew/opt/tailscale/bin/tailscaled --statedir=/var/db/tailscale` (`RunAtLoad`, `KeepAlive`). Don't use `sudo brew services` (root-owned files in the Cellar) or the default state dir `/Library/Tailscale` (the app's).
- Join: `sudo tailscale up --auth-key=file:<key> --hostname=mac-mini --advertise-exit-node --accept-routes --operator=aravind-mac-mini`. The operator lets `tailscale` and `tailscale serve` run without sudo.
- `/usr/local/bin/tailscale` is a symlink to the Homebrew CLI; the agent and `scripts/expose-tailnet.sh` call that path.
- DNS: `tailscaled` writes `/etc/resolver/*` files ("Added by tailscaled") for the tailnet, split-DNS domains such as `home.arpa`, and MagicDNS reverse zones. Don't hand-edit them.
- Upgrade: `brew upgrade tailscale && sudo launchctl kickstart -k system/com.tailscale.tailscaled`.
- Migrating from the app (as done on 2026-12-12): back up `tailscale serve status --json`; remove any `tailscale up` helper agent; `tailscale down`; quit the app and turn off its start at login; delete `/Applications/Tailscale.app`; run `setup-tailscale.sh`; in the console delete the old machine, rename the new one and restore its IP; `sudo launchctl kickstart -k system/com.tailscale.tailscaled` (outbound tailnet traffic stalls after a live IP change); `bin/fleet apply mini`. The app's system extension stays listed in `systemextensionsctl list` but is inert.

## T3 mobile notifications

The mini uses a short-lived signal from the MacBook Air to decide when to publish mobile agent alerts. Install both user agents from the Air with `bin/fleet apply mini t3-alerts`. The [T3 notification runbook](../../t3/desk-alerts/README.md) covers the Air’s lock-screen setting, delivery tests and rollback.

## CodeCommit (work repos)

The mini is the only machine with an AWS login: SSO profile `self` in `~/.aws/config` (`sso-session` format with `sso:account:access`, so the CLI refreshes tokens on its own). Sign in about once a workday with `aws sso login --profile self`. The Air gets its CodeCommit credentials from this session over SSH ([Air setup](../air/README.md#codecommit-work-repos)).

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

- Non-interactive `ssh macmini cmd` sessions cannot unlock the login keychain, so `gh` and Git credentials are unavailable there. The mini's dotfiles clone cannot fetch or push GitHub on its own; update it from the workstation with
  `git push ssh://macmini/Users/aravind-mac-mini/dev/dotfiles main:refs/remotes/origin/main`, then `git reset --hard origin/main` on the mini after checking `git status`. The fleet clone pulls the public repo over HTTPS without credentials.
- `sudo` on the mini needs the user's password.
- Rex is reached over SSH only (`ssh://macmini`): no network listener, and Settings › Server › Tailscale › "Serve over Tailscale" stays off.
- Rex config: `~/.config/rex/init.lua` is a symlink to `hosts/mini/rex/init.lua` in the fleet clone. Edit it here, push, `bin/fleet sync mini`, then `ssh macmini "'/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex' config reload"`.
- macOS restarts for automatic updates; the setup above brings everything back.
- The mini has no Ethernet, so Wi-Fi is its only link. Don't turn Wi-Fi off remotely: macOS keeps it off across reboots, and the mini comes back offline until someone runs `networksetup -setairportpower en1 on` at the console (this happened on 2026-12-12).
- T3 Code sometimes comes up listening only on `127.0.0.1:3773` after a reboot (seen when Wi-Fi was off at login), which makes `t3.home.arpa` return 502 while `https://mac-mini.<tailnet>.ts.net` still works. Check with `lsof -nP -iTCP:3773 -sTCP:LISTEN`; quitting and reopening T3 restores the `*:3773` listener.
