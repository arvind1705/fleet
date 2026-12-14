# MacBook Air (workstation)

The workstation: it holds the source-of-truth checkout of this repo and runs `bin/fleet`. It is a client only (Remote Login off, no Rex server reachable from other machines), it is not a fleet node in `inventory.json`, and it moves between networks. On the tailnet it is `mac-air` (`100.125.100.71`); on the home Wi-Fi see [Network](../../README.md#network).

## Tailscale

Since 2026-12-13 the Air runs the open-source `tailscaled` as a system daemon, not the Tailscale app, so it connects at boot, before login. It came back on the tailnet 44 seconds after a reboot test.

- `hosts/air/setup-tailscale.sh [--ssh] [--auth-key-file FILE]`, run on the Air as your user (it asks for sudo). If `Tailscale.app` is installed it migrates from it: it backs up the app's prefs and a zip of the app to `~/Backups/tailscale-setup-air-<date>/`, carries over accept-routes, DNS, exit node, LAN access and shields-up, removes the app, and puts it back if the daemon doesn't reach Running. Without the app it does a fresh install. With no auth key it prints a login URL.
- Same layout as the mini ([details](../mini/README.md#tailscale)): Homebrew `tailscale`, root LaunchDaemon `com.tailscale.tailscaled`, state in `/var/db/tailscale`, `/usr/local/bin/tailscale` symlinked to the Homebrew CLI, `/etc/resolver/*` written by `tailscaled`.
- Operator is `aravindg`, so the CLI needs no sudo. It replaces the menu-bar app:
  - `tailscale up` / `tailscale down`. `down` persists across reboots until the next `up`.
  - `tailscale set --exit-node=mac-mini --exit-node-allow-lan-access`, and `tailscale set --exit-node=` to stop.
  - `tailscale status`, `tailscale netcheck`.
- Changing networks, sleep and wake need nothing: `tailscaled` follows interface changes and reconnects by itself. For a captive portal, sign in to it in the browser as usual.
- Taildrop: the daemon only keeps received files in its inbox. The user LaunchAgent `local.tailscale.taildrop` (installed by the script) runs `tailscale file get --loop --conflict=rename ~/Downloads`; log in `~/Library/Logs/tailscale-taildrop.log`. If files stop arriving with "operation not permitted", macOS is blocking the CLI from `~/Downloads`.
- Tailscale SSH is off. `--ssh` turns it on, which would make the Air reachable over SSH from the tailnet.
- Not checked yet: whether ordinary DNS lookups go through an exit node. `tailscaled` on macOS only writes per-domain `/etc/resolver` files, so on public Wi-Fi other lookups may still go to the network's DNS server.
- Admin console: key expiry disabled. The 2026-12-13 migration created a new machine (`mac-air-1`, new IP); the old app machine was deleted and the new one renamed to `mac-air`. After a rename or IP change, restart `tailscaled` if outbound tailnet traffic stops.
- Upgrade: `brew upgrade tailscale && sudo launchctl kickstart -k system/com.tailscale.tailscaled`.

## CodeCommit (work repos)

Since 2026-12-14 the Air has no AWS CLI login: the mini holds the only AWS SSO session (profile `self`), and the Air borrows short-lived CodeCommit Git credentials from it over SSH.

- [`git-credential-codecommit-mini`](git-credential-codecommit-mini) is a Git credential helper. On `get` it runs `aws codecommit credential-helper get` on the mini through `ssh macmini` and passes the answer to Git; `store` and `erase` do nothing, so no password is saved on the Air. `~/.local/bin/git-credential-codecommit-mini` is a symlink to it.
- `~/.gitconfig` (local, not in dotfiles) scopes it to CodeCommit. The blank `helper =` drops Homebrew Git's system-wide `osxkeychain`, which otherwise piles up thousands of expired passwords in the Keychain:

  ```ini
  [credential "https://git-codecommit.us-east-1.amazonaws.com"]
  	helper =
  	helper = /Users/aravindg/.local/bin/git-credential-codecommit-mini
  	useHttpPath = true
  ```

- Work repos are cloned with HTTPS remotes (`https://git-codecommit.us-east-1.amazonaws.com/v1/repos/<repo>`). The `codecommit://` remotes the mini uses need a local AWS profile, so they don't work here.
- Needs the mini reachable over SSH (LAN or tailnet) and its SSO session valid. When it expires, run `ssh macmini 'aws sso login --profile self --use-device-code --no-browser'` and approve the code in the Air's browser.
- VS Code Git autofetch is off (dotfiles), so idle editors don't SSH to the mini every few minutes.
- Check: `GIT_TRACE=1 git -C <repo> ls-remote origin HEAD` shows one `git-credential-codecommit-mini get` and no `osxkeychain`.
- An hourly [keychain check](../../checks/codecommit-keychain/README.md) alerts the phone if CodeCommit passwords start being saved in the Keychain again.
