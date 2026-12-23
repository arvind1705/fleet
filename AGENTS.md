# Working on Fleet

Start with the [service directory](README.md), [operations guide](docs/operations.md) and the affected host or stack README. Work from the MacBook Air checkout at `~/dev/fleet`. Check `git status -sb` and preserve unrelated edits. The public repository is the source of truth for desired configuration.

## Choose the source

- Edit [inventory.json](inventory.json) for node placement, service names, routes, health paths, controls and monitoring limits. Run `python3 scripts/docs.py --write` when inventory changes. The marked README table is generated.
- Edit [edge/render.py](edge/render.py) for generation rules. Avoid editing generated Caddy, DNS, mDNS, Gatus and portal inventory files on the hosts.
- Keep platform behavior under [hosts](hosts), telemetry under [agent](agent), static UI under [portal](portal) and service definitions under [stacks](stacks). Update the relevant runbook alongside each behavior change. Use [onboarding](docs/onboarding.md) for new nodes.
- Keep systemd paths, launchd paths, Compose project names, volume names and media library mounts stable. If a move is necessary, check deploy scripts, consumers, existing host files and rollback first. Runtime sync leaves old files in place.
- Never print, sync or commit private files, tokens, webhook URLs, credentials, media, service databases, app settings or `~/data`. Keep real `.env` files host-local. Use sanitized examples for validation. Avoid raw environment dumps, full Docker inspect output and private logs.

## Test and release

1. Run `bash scripts/validate.sh` and `git diff --check` before committing. Review staged changes. Validation checks local links, the service directory, inventory, metrics and queue tests, syntax, rendering and available optional tools. Check for skipped tools.
2. Deploy committed changes through [bin/fleet](bin/fleet) from the Air. The mini fast-forwards only to the exact published `origin/main` commit. Devbox receives an archive of the local commit with assigned stacks only. Keep fixes in Git. Avoid ad hoc host edits.
3. Use the [deployment matrix](docs/operations.md#deploy). A sync only transfers files. Apply restarts agents and reapplies host roles. Compose changes need a separate stack update. Documentation changes alone need no service restart.
4. After deployment verify revisions, `bin/fleet status`, `bin/fleet check` and the affected behavior. For portal work check the live layout, polling, freshness, focus and mobile behavior. Record any unverified items.

## Backup policy

Backups are intentionally out of scope. Do not propose or configure backup jobs unless explicitly requested. Preserve existing host data during maintenance.

## Headless machines

- [Devbox](hosts/devbox/README.md) has two cores, 8 GB and one HDD. Keep development on the mini. Prefer cached counters and bounded sampling. Check ongoing playback and downloads before restarting media. Use `sudo tailscale` on devbox. Its operator has passwordless sudo.
- [Mini](hosts/mini/README.md) depends on Wi-Fi and a logged-in launchd session for the agent and watchdogs. Keep remote access intact. Preserve AC and UPS settings and shutdown thresholds. Sudo needs the user's password.
- Compare like-for-like [metrics](docs/telemetry.md) before tuning. Record dated evidence and limitations in [reports](docs/README.md#reports). Keep transient readings out of desired configuration.
