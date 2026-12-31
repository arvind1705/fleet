# Git and private state

Fleet holds the desired host, service, monitoring and network configuration. [Dotfiles](https://github.com/arvind1705/dotfiles) owns personal shell and editor setup. Keep one owner for each setting.

| Location | Fleet copy | Update path |
| --- | --- | --- |
| Air | Authoring checkout at `~/dev/fleet` | Validate, commit and publish to GitHub main |
| Mini | Public HTTPS clone at `~/dev/fleet` | Fleet verifies the published commit and fast-forwards clean main |
| Devbox | Runtime directory at `~/dev/fleet` | Fleet copies a committed archive and records `.deployed-revision` |

Use the [operations guide](operations.md) for Fleet. On devbox, the deployment archive includes only assigned Compose stack directories plus common tooling. A file left on disk after a rename is not evidence that it remains managed.

## Recovery boundaries

- **Git** contains templates, scripts, inventory, application definitions and public runbooks. Keep example environments sanitized.
- **Host-local state** includes real environment files, credentials, SSH keys, Discord hooks, the private Kapitsa plist, the shared local inference key and model files, app sign-ins, media and application data. Keep them out of Git and transcripts. Backups are intentionally outside Fleet’s scope.
- **External state** includes DHCP reservations, Tailscale admin settings and account access. Record the procedure in [network notes](network.md). Store actual secrets outside the repository.

Preserve existing volumes and matching credentials during maintenance. On a fresh host, initialize empty services and sign in again. A fresh service initialization can create a different identity even when it uses the same URL.

## Dotfiles updates

The Air and mini use Git checkouts. Devbox uses a separate runtime copy. Use the dotfiles repository's install procedure. For the mini, if a noninteractive session lacks GitHub keychain access, verify a clean checkout and transfer a fast-forward from the Air.

```sh
git -C ~/dev/dotfiles push ssh://macmini/Users/aravind-mac-mini/dev/dotfiles main:refs/remotes/origin/main
ssh macmini 'cd ~/dev/dotfiles && test -z "$(git status --porcelain)" && git switch main && git merge --ff-only origin/main'
```

For the devbox copy, verify that the dotfiles commit is published and contains only intended files. Transfer the committed tree without deleting host-only files.

```sh
set -o pipefail
git -C ~/dev/dotfiles archive HEAD | ssh devbox 'mkdir -p ~/dev/dotfiles && tar -xf - -C ~/dev/dotfiles' &&
  git -C ~/dev/dotfiles rev-parse HEAD | ssh devbox 'cat > ~/dev/dotfiles/.deployed-revision'
```

Run `~/dev/dotfiles/install.sh --dotfiles` on the target if the shell or editor configuration changed.
