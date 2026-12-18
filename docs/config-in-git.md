# Configuration in Git

The fleet's configuration backup is Git. Two repositories are tracked:

| Repo | Where | Remote |
|---|---|---|
| **fleet** | `~/dev/fleet` on the Air, devbox and mini | `github.com/arvind1705/fleet` |
| **dotfiles** | `~/dev/dotfiles` on the Air and mini; runtime copy on devbox | `github.com/arvind1705/dotfiles` |

There is no separate backup job, Time Machine destination, or copy of media, T3 Code data, Langfuse/Docker volumes, or app credentials. Host-local secrets stay on the hosts and are not committed: `stacks/*/.env`, `~/.zsh/secrets.zsh`, the Kapitsa plist/API key, EasyCLIProxyAPI credentials, Wi-Fi passwords and SSH private keys.

## Keeping machines in sync

The Air is the source of truth. Commit and push there, then update the hosts.

**Fleet**

```sh
bin/fleet sync <node>      # update the checkout only
bin/fleet apply <node>     # update and apply the node's roles
```

**Dotfiles on the mini**

The mini's clone cannot authenticate to GitHub from a non-interactive SSH session. Push the Air's branch to the mini's remote-tracking ref, then reset the mini after checking it is clean:

```sh
git -C ~/dev/dotfiles push ssh://macmini/Users/aravind-mac-mini/dev/dotfiles main:refs/remotes/origin/main
ssh macmini 'cd ~/dev/dotfiles && git status --short && git reset --hard origin/main'
```

**Dotfiles on devbox**

`~/dev/dotfiles` is a runtime copy with `.deployed-revision`, not a Git checkout. Refresh it from the Air at the current `origin/main` commit:

```sh
cd ~/dev/dotfiles
git archive --format=tar HEAD | ssh devbox 'rm -rf ~/dev/dotfiles && mkdir -p ~/dev/dotfiles && tar -xf - -C ~/dev/dotfiles'
git rev-parse HEAD | ssh devbox 'cat > ~/dev/dotfiles/.deployed-revision'
```

After updating, run `~/dev/dotfiles/install.sh --dotfiles` on the host if the shell/editor config changed.
