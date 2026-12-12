# Mac mini (compute node)

Headless Mac (Apple M-series, 24 GB, SSD) on Wi-Fi at `192.168.0.163` (DHCP reservation; see [Network](../../README.md#network)) and `100.85.3.99` on the tailnet (`mac-mini`). Real short username `aravind-mac-mini` (home `/Users/aravind-mac-mini`), with the login alias `aravind`.

Runs: T3 Code, Rex, and coding agents.

## What starts after a reboot

| Layer | What | How |
|---|---|---|
| Power | Boots after a power cut, never sleeps | `pmset autorestart 1`, `sleep 0` |
| Login | Logs in automatically | Auto-login as `aravind-mac-mini` (needs FileVault off) |
| Tailscale | `tailscaled` system daemon (Homebrew build), up before login | `/Library/LaunchDaemons/com.tailscale.tailscaled.plist`, state in `/var/db/tailscale` |
| Apps at login | OrbStack, Rex, EasyCLIProxyAPI | Each app's "start at login" setting |
| launchd agents | `local.fleet.agent`, `local.t3code.autostart`, `local.t3-mobile-publishing` | `~/Library/LaunchAgents` |
| Tailnet ports | 9108 (agent), T3 Code over HTTPS (`https://mac-mini.<tailnet>.ts.net` -> 3773) | `tailscale serve`, persisted by Tailscale |
| T3 Code for the edge proxy | 3773, reached directly (T3 listens on all interfaces) | T3 Code network access |

The Fleet portal only health-checks EasyCLIProxyAPI (`GET /` on 127.0.0.1:8317). The agent
never calls its management API: failed management requests get localhost IP-banned.

## Setting up a Mac like this one

1. **macOS:** create the user, turn FileVault **off**, set **Users & Groups → Automatically log in as** this user (needs the password, so it stays manual), and leave automatic macOS updates on.
2. **Tailscale:** use the open-source daemon, not the app (see [Tailscale](#tailscale) below), then in the admin console **disable key expiry** and approve the exit node.
3. **SSH key:** add the workstation's public key to `~/.ssh/authorized_keys`, and add an entry to the workstation's `~/.ssh/config` (see `../ssh_config.example`).
4. **Baseline:** copy or clone this repo to `~/dev/fleet` and run `hosts/mini/setup-macos.sh` (key-only sshd, power settings, T3 Code launch agent).
5. **Apps:** install OrbStack, Rex, T3 Code and anything else the node runs; enable start at login for OrbStack and Rex. Rex is reached over SSH and needs no further setup (`../../rex/README.md`).
6. **Dotfiles:** clone `arvind1705/dotfiles` to `~/dev/dotfiles` and run `./install.sh --dotfiles`. Copy `~/.zsh/secrets.zsh` from the workstation by hand, never through Git.
7. **Fleet:** `git clone https://github.com/arvind1705/fleet.git ~/dev/fleet`, put each stack's private `.env` in place (or let `stacks/setup-stacks.sh` generate them), add the node to `inventory.json` on the workstation, push, then `bin/fleet apply <node>` (agent and tailnet exposure).

## Tailscale

The mini runs the open-source `tailscaled` as a system daemon, not the Tailscale app. The app only starts after login, turned itself off at launch, and needed a `tailscale up` helper to come back after a reboot.

- Install: `brew install --formula tailscale`, then a root LaunchDaemon `com.tailscale.tailscaled` running `/opt/homebrew/opt/tailscale/bin/tailscaled --statedir=/var/db/tailscale` (`RunAtLoad`, `KeepAlive`). Don't use `sudo brew services` (root-owned files in the Cellar) or the default state dir `/Library/Tailscale` (the app's).
- Join: `sudo tailscale up --auth-key=file:<key> --hostname=mac-mini --advertise-exit-node --accept-routes --operator=aravind-mac-mini`. The operator lets `tailscale` and `tailscale serve` run without sudo.
- `/usr/local/bin/tailscale` is a symlink to the Homebrew CLI; the agent and `scripts/expose-tailnet.sh` call that path.
- DNS: `tailscaled` writes `/etc/resolver/*` files ("Added by tailscaled") for the tailnet, split-DNS domains such as `home.arpa`, and MagicDNS reverse zones. Don't hand-edit them.
- Upgrade: `brew upgrade tailscale && sudo launchctl kickstart -k system/com.tailscale.tailscaled`.

## T3 mobile notifications

The mini uses a short-lived signal from the MacBook Air to decide when to publish mobile agent alerts. Install both user agents from the Air with `bin/fleet apply mini t3-alerts`. The [T3 notification runbook](../../t3/desk-alerts/README.md) covers the Air’s lock-screen setting, delivery tests and rollback.

## Notes

- Non-interactive `ssh macmini cmd` sessions cannot unlock the login keychain, so `gh` and Git credentials are unavailable there. The mini's dotfiles clone cannot fetch or push GitHub on its own; update it from the workstation with
  `git push ssh://macmini/Users/aravind-mac-mini/dev/dotfiles main:refs/remotes/origin/main`, then `git reset --hard origin/main` on the mini after checking `git status`. The fleet clone pulls the public repo over HTTPS without credentials.
- `sudo` on the mini needs the user's password.
- Rex is reached over SSH only (`ssh://macmini`): no network listener, and Settings › Server › Tailscale › "Serve over Tailscale" stays off.
- macOS restarts for automatic updates; the setup above brings everything back.
- The mini has no Ethernet, so Wi-Fi is its only link. Don't turn Wi-Fi off remotely: macOS keeps it off across reboots, and the mini comes back offline until someone runs `networksetup -setairportpower en1 on` at the console (this happened on 2026-12-12).
- T3 Code sometimes comes up listening only on `127.0.0.1:3773` after a reboot (seen when Wi-Fi was off at login), which makes `t3.home.arpa` return 502 while `https://mac-mini.<tailnet>.ts.net` still works. Check with `lsof -nP -iTCP:3773 -sTCP:LISTEN`; quitting and reopening T3 restores the `*:3773` listener.
