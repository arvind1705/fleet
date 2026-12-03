# Rex over the machine's own Tailscale

Each machine's personal Rex server listens on the Tailscale the machine already runs, at `http://<tailscale-name>.<tailnet>.ts.net:7297` (Rex's `tailnet://` listener). Rex's built-in Tailscale (`--tailscale`, `rex server tailscale login`) is not used, so Rex never adds devices of its own to the tailnet. Access is limited to the machine owner's Tailscale account. The connection is plain HTTP inside Tailscale's encryption.

| Machine | Address | Setup |
|---|---|---|
| devbox | `http://devbox.<tailnet>.ts.net:7297` | `tailscale.conf` (systemd drop-in) |
| Mac mini | `http://aravinds-mini.<tailnet>.ts.net:7297` | `install-macos.sh` |
| MacBook Air | `http://aravinds-macbook-air.<tailnet>.ts.net:7297` | `install-macos.sh` |

## Connecting

- CLI: `rex -S http://devbox.<tailnet>.ts.net:7297 ls`, or save it once with `rex hosts add devbox http://devbox.<tailnet>.ts.net:7297` and then run `rex -S devbox ls`. Give the full `http://…:7297`; a bare hostname tries HTTPS first.
- Rex.app: **Add Remote Host…** (Settings › Remote Hosts) with the same address. `rex hosts` entries do not sync to the app.
- A connection from a machine to its own tailnet address is refused (403) by design. Test from another device.

## Linux (devbox)

The Linux `tailscaled` serves its LocalAPI on `/var/run/tailscale/tailscaled.sock`, which Rex finds on its own.

```bash
mkdir -p ~/.config/systemd/user/rex.service.d
cp rex/tailscale.conf ~/.config/systemd/user/rex.service.d/tailscale.conf
systemctl --user daemon-reload && systemctl --user restart rex
loginctl enable-linger "$USER"   # keep it running without a login
rex server status | grep listener   # expect tailnet://:7297
```

If Rex starts before `tailscaled` is up, it exits with an error and the unit's `Restart=on-failure` (every 5 s) retries until it binds.

## macOS (Mac mini, MacBook Air)

Two things need working around:

- The standalone Tailscale app has no `tailscaled` socket. Its LocalAPI is a TCP port (`/Library/Tailscale/ipnport`) guarded by a token (`/Library/Tailscale/sameuserproof-<port>`). Rex's `tailnet://` listener only talks to a Unix socket, so a small bridge exposes the LocalAPI as one at `~/.local/state/rex-tailnet/ts.sock` and adds the token. Rex gets it through `--tailscaled-socket`.
- Rex.app starts its own server with only a Unix socket and has no setting for extra server flags, and `rex server install` does not support macOS. A launch agent starts the server with the flags instead. Rex.app connects to whatever server holds the socket.

Run the installer from any terminal. It is self-contained and safe to rerun:

```bash
zsh rex/install-macos.sh            # install, switch the running server, print the address
zsh rex/install-macos.sh --no-start # only write the files
PORT=7297 zsh rex/install-macos.sh  # another port
```

It installs:

| File | Purpose |
|---|---|
| `~/.local/share/rex-tailnet/ts-localapi-bridge.py` | LocalAPI bridge |
| `~/.local/share/rex-tailnet/rex-server.sh` | Waits for Tailscale, replaces a Rex server that lacks the tailnet listener, then runs Rex.app's usual server command plus `--tailscaled-socket` and `--extra-listen tailnet://:7297` |
| `~/Library/LaunchAgents/local.rex.ts-bridge.plist` | Runs the bridge at login, kept alive |
| `~/Library/LaunchAgents/local.rex.server-tailnet.plist` | Runs `rex-server.sh` at login, kept alive (retry every 10 s) |

Logs are in `~/.local/state/rex-tailnet/`. The launch agent itself replaces Rex.app's server, so the switch completes even if the installer runs inside a Rex terminal (that window closes). Replacing a server keeps its sessions, but programs running in them end.

Undo:

```bash
launchctl bootout gui/$(id -u)/local.rex.server-tailnet
launchctl bootout gui/$(id -u)/local.rex.ts-bridge
rm ~/Library/LaunchAgents/local.rex.{server-tailnet,ts-bridge}.plist
rm -rf ~/.local/share/rex-tailnet ~/.local/state/rex-tailnet
```

Rex.app starts its own server again the next time it needs one.

Only the standalone Tailscale app (`/Library/Tailscale/ipnport`) is supported. With an open-source `tailscaled` (`/var/run/tailscaled.socket`), drop the bridge and `--tailscaled-socket`. The App Store build keeps its LocalAPI details elsewhere and is untested.

## After a reboot

- devbox: `rex.service` is enabled and lingering is on, so the server starts at boot and retries until `tailscaled` is up.
- Macs: the launch agents start at login. The mini logs in automatically. The Air serves Rex once someone logs in.
- If a Rex.app update or crash leaves a plain server running, the launch agent replaces it within about 10 s.

This setup is not documented by Rex. Check it after Rex updates: `rex --autostart=false server status | grep tailnet`.
