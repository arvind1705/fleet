# Fleet operations

Run workstation commands in `~/dev/fleet` on the MacBook Air. SSH aliases come from [hosts/ssh_config.example](../hosts/ssh_config.example). The [CLI](../bin/fleet) accepts inventory keys `devbox` and `mini`. The mini’s SSH alias is `macmini`.

## Check the running fleet

```sh
git status -sb
git rev-parse HEAD
git ls-remote origin refs/heads/main
ssh devbox 'cat ~/dev/fleet/.deployed-revision'
ssh macmini 'git -C ~/dev/fleet status -sb && git -C ~/dev/fleet rev-parse HEAD'
bin/fleet status
bin/fleet check
bin/fleet stacks devbox status
```

The revision markers identify transferred files. Check running services independently. Read the status output for unreachable agents, stopped services and stale samples even if the command exits successfully. Check [portal](http://devbox.local), [edge history](http://status.home.arpa) and the application itself. An HTTP health check does not exercise a stream, a trace upload or a power outage.

## Deploy

1. Change the authoritative files listed in the [repository map](../README.md#where-to-change-things). Update the host or stack guide. Regenerate the README table with `python3 scripts/docs.py --write` after inventory changes.
2. Run `bin/fleet render` for edge changes and inspect `build/edge/`. Run `bash scripts/validate.sh` and `git diff --check`. Validation uses example environments. Node, Caddy and Docker Compose checks depend on locally installed tools.
3. Review staged files, commit and push from the Air. The mini requires the exact commit on GitHub main. The CLI rejects tracked edits and excludes untracked files from the archive.
4. Select the smallest applicable operation below. For changes spanning both endpoints deploy compatible agents first, then the consuming UI. Verify after each step.

| Change | Workstation command | Effect |
| --- | --- | --- |
| Documentation | Commit and push | No runtime action. Use `bin/fleet sync devbox` and `bin/fleet sync mini` if host copies need the new files. |
| Agent or launchd watchdogs on mini | `bin/fleet apply mini` | Pulls, restarts the agent, applies Serve routes, links tools and reloads both watchdogs. |
| Devbox agent, portal, edge or playback helper | `bin/fleet apply devbox` | Copies, applies edge configuration and UI, restarts the agent, applies Serve routes and installs the queue helper. The helper restarts if the media unit is active. |
| Compose definition or image | `bin/fleet sync devbox` then e.g. `bin/fleet stacks devbox up langfuse` | Compose reconciles the named stack. A restart alone leaves changed definitions unapplied. |
| Service registration | Apply its owning node and devbox | The owner reloads probes. The edge renders routes, published inventory and monitoring. Reconcile changed Compose stacks separately. |
| OS settings or fresh machine | Use the [host guides](../README.md#machines) | Host baseline installers and stack bootstrap are separate from normal apply. |

Devbox uses rsync with no deletion. Review stale files separately after renames, including old routes, generated assets and enabled units. The mini requires a clean clone and fast-forwards only. Neither operation backs up private data. See [Git and private state](config-in-git.md).

## Add a service

Edit [inventory.json](../inventory.json). Supply a unique ID, node, display name, upstream as seen from that node, health path and relevant containers. Use `name_host` for proxied LAN and tailnet names, `url` for direct access and `link_path` for an application landing page. Extra `checks` cover secondary routes. Set `alert: false` for visibility without service alerts. Set `monitor: false` to exclude it from probes, Gatus and portal listings. The workstation route check still evaluates configured URLs.

For a loopback service on a non-edge node, inspect `python3 scripts/inv.py serve-ports mini` and the generated Caddy upstream. Use `tailnet_port_open` only when the service already accepts connections there. After deployment, verify both upstream health and user-facing routes.

## Recovery

- **Cannot reach a service** — compare upstream and edge results using [network diagnostics](network.md#isolate-a-failure). Check [telemetry freshness](telemetry.md#dashboard) before acting on a cached reading.
- **Boot or helper failure** — inspect service state using the [devbox](../hosts/devbox/README.md) or [mini](../hosts/mini/README.md) runbook. Keep remote access working. Review logs locally and redact sensitive data.
- **Bad release** — identify the offending commit and review later changes. Revert the affected change on the Air, validate and publish a new forward commit. Reapply only affected roles and stacks. Check health and revisions again. Reverting Git cannot undo volume migrations, application settings or host-local secrets.

## Rebuild

1. Restore the [workstation](../hosts/air/README.md), its SSH access and the Fleet checkout. Confirm [router reservations and Tailscale DNS](network.md).
2. Provision [devbox](../hosts/devbox/README.md#setup-from-scratch) first. Keep existing settings and data intact. Initialize only missing services. Follow the [stack guides](../stacks/README.md) for first install.
3. Provision the [mini](../hosts/mini/README.md#setting-up-a-mac-like-this-one). Check the GUI login, pre-login Tailscale daemon, launch agents, UPS protections and application listeners.
4. Run the checks above. Arrange a supervised restart test with an alternate recovery path before relying on unattended recovery. A new machine also needs the [onboarding checklist](onboarding.md).
