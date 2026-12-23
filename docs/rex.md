# Rex over SSH

Remote Rex connections use SSH, which [Rex's remote access guide](https://www.superlogical.com/rex/docs/linux/remote-access) recommends. Rex servers listen only on local sockets: no Rex network listener, no built-in Tailscale, no Tailscale Serve.

| Machine | Address | Reached through |
|---|---|---|
| devbox | `ssh://devbox` | the `devbox` SSH alias |
| Mac mini | `ssh://macmini` | the `macmini` SSH alias |

The aliases come from [the SSH alias template](../hosts/ssh_config.example) (LAN, falling back to Tailscale). The MacBook Air is a client only: Remote Login is off, so other machines cannot connect to its Rex server.

## Connecting

- Rex.app: **Add Remote Host…** and enter `ssh://devbox` or `ssh://macmini`. Rex runs the system `ssh`, so it uses your keys and `~/.ssh/config`.
- CLI: `rex -S ssh://devbox ls`. To save a label, `rex hosts add devbox ssh://devbox`, then `rex -S devbox ls`.
- Rex.app keeps its own host list and writes it over the CLI's matching entries when it starts. Change those hosts in the app, not with `rex hosts edit`.

## Server requirements

- SSH key access from the client.
- Linux: `systemctl --user enable rex.socket` and `loginctl enable-linger "$USER"`. Without lingering, sessions end when you log out. devbox also enables `rex.service`.
- macOS: Remote Login on, and Rex.app set to start at login. If no server is running, an SSH connection starts one itself, and programs under that server may not be able to use the login keychain.
