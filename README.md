# Fleet

Fleet manages two headless servers from the [MacBook Air](hosts/air/README.md). The [portal](http://devbox.local) shows current resource use and service health. [Fleet Status](http://status.local/) shows check history and [Gatus diagnostics](http://status.local/?gatus=1).

**Start here** · [Operations](docs/operations.md) · [Fleet report](docs/reports/2026-12-23.md) · [Metrics](docs/telemetry.md) · [Network](docs/network.md) · [Recovery](docs/operations.md#rebuild) · [Agent instructions](AGENTS.md)

## Machines

| Host | Responsibilities | Deployment |
| --- | --- | --- |
| [devbox](hosts/devbox/README.md) | Ubuntu, 2 cores / 4 threads, 8 GB, 1 TB HDD. Edge, DNS, media, shared tracing and monitoring. | `ssh devbox` · committed runtime copy |
| [Mac mini](hosts/mini/README.md) | Apple silicon, 24 GB, SSD. T3 Code, EasyCLIProxyAPI, coding agents and on-demand inference. | `ssh macmini` · fast-forward Git clone |

Keep compute-heavy development on the mini. Preserve disk bandwidth for playback on devbox.

## Services

<!-- inventory:start -->
| Service | Node | LAN | Tailnet |
| --- | --- | --- | --- |
| Portal | devbox | [fleet.local](http://fleet.local), [devbox.local](http://devbox.local) | [fleet.home.arpa](http://fleet.home.arpa), [devbox.home.arpa](http://devbox.home.arpa) |
| Jellyfin | devbox | [jellyfin.local](http://jellyfin.local) | [jellyfin.home.arpa](http://jellyfin.home.arpa) |
| qBittorrent | devbox | [qbittorrent.local](http://qbittorrent.local) | [qbittorrent.home.arpa](http://qbittorrent.home.arpa) |
| Langfuse | devbox | — | [dev-linux.tail6f092f.ts.net:8443](https://dev-linux.tail6f092f.ts.net:8443) |
| EasyCLIProxyAPI | mini | [cliproxy.local/management.html](http://cliproxy.local/management.html) | [cliproxy.home.arpa/management.html](http://cliproxy.home.arpa/management.html) |
| T3 Code | mini | [t3.local](http://t3.local) | [t3.home.arpa](http://t3.home.arpa) |
| Status | devbox | [status.local](http://status.local) | [status.home.arpa](http://status.home.arpa) |
<!-- inventory:end -->

Run `python3 scripts/docs.py --write` after changing the inventory. The table uses application paths. `bin/fleet check` tests health paths and extra routes, including signed attachment storage.

## Daily checks

Run from the Air in `~/dev/fleet`.

```sh
bin/fleet status
bin/fleet check
bin/fleet stacks devbox status
```

Before deployment, run `bash scripts/validate.sh`, review the diff and commit. Push to `origin/main` before updating the mini. [Choose the right operation](docs/operations.md#deploy) for files, running agents, the edge or Compose services.

## Where to change things

| Concern | Authoritative source | Guide |
| --- | --- | --- |
| Node and service placement, addresses, alerts and controls | [inventory.json](inventory.json) | [Onboarding](docs/onboarding.md) |
| Deployments and checks | [bin/fleet](bin/fleet), [scripts](scripts) | [Operations](docs/operations.md) |
| Routing, DNS, service checks and published inventory | [edge](edge) | [Network](docs/network.md), [monitoring](stacks/monitoring/README.md) |
| Agent API and platform installers | [agent](agent) | [Telemetry](docs/telemetry.md) |
| Dashboard and shared styles | [portal](portal) | [Dashboard behavior](docs/telemetry.md#dashboard) |
| Resource limits, storage and startup | [stacks](stacks/README.md) | [Media](stacks/media-server/README.md), [Langfuse](stacks/langfuse/README.md), [Gatus](stacks/monitoring/README.md) |
| Host boot, power, watchdogs and access | [hosts](hosts) | [devbox](hosts/devbox/README.md), [mini](hosts/mini/README.md), [Air](hosts/air/README.md) |
| Operator references and dated measurements | [docs](docs/README.md) | [Rex](docs/rex.md), [Kapitsa](docs/kapitsa.md), [MiniCPM](docs/minicpm.md), [Git and private state](docs/config-in-git.md) |

This public repository holds the desired configuration. Generated files and running hosts are deployment outputs. Credentials, media, databases and application state stay private on the hosts. Git alone cannot restore that data.
