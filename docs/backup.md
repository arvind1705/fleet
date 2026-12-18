# Backup and alerting plan

The fleet has two machines on the same LAN/tailnet, so each can cover the other's most important gaps. This page records what is automated now and what still needs an external destination.

## What is backed up now

On devbox, `fleet-backup.timer` runs `/usr/local/sbin/fleet-backup` daily at 03:30 with up to 15 minutes of jitter (`Persistent=true`, so a missed run catches up after boot). The backup is a **restic** repository over SFTP on the mini:

| Piece | Location |
|---|---|
| Repository | `/Users/aravind-mac-mini/backups/restic-devbox` on the mini |
| Transport | Tailscale SFTP; root's SSH alias `macmini-backup` (`aravind@100.85.3.99`, key `/root/.ssh/id_ed25519_fleet_backup`) |
| Encryption password | `/etc/fleet/restic-password` on devbox (root, mode `600`); recovery copy at `/Users/aravind-mac-mini/backups/restic-devbox-password` on the mini (mode `600`) |
| Snapshot retention | 7 daily, 4 weekly, 6 monthly; pruned after each successful backup |
| Failure alert | Discord, through `DISCORD_WEBHOOK_URL` in `stacks/monitoring/.env` |

Each snapshot contains:

- `/home/aravind/dev/fleet`: the deployed fleet copy, including the host-local `.env` files in `stacks/*/` (the repo itself is remote, but the `.env` secrets are not)
- `/etc/fleet`: generated fleet edge config (Gatus, Caddy/DNS/mDNS inputs as present)
- `/home/aravind/data/media/config`: Jellyfin and qBittorrent configuration (~147 MB)

The backup script and units live in [`hosts/devbox/backup/`](../hosts/devbox/backup/); `bin/fleet apply devbox` installs/enables the timer when restic, the SSH key and the password file exist, and otherwise skips it with a message.

### Run, inspect, restore

```sh
# Trigger immediately and watch the result
ssh devbox 'sudo systemctl start fleet-backup.service'
ssh devbox 'sudo systemctl status fleet-backup.service --no-pager'
ssh devbox 'sudo journalctl -u fleet-backup.service -n 50 --no-pager'

# Timer schedule
ssh devbox 'systemctl list-timers fleet-backup.timer --no-pager'

# List snapshots
ssh devbox 'sudo restic -r sftp:macmini-backup:/Users/aravind-mac-mini/backups/restic-devbox --password-file /etc/fleet/restic-password snapshots'

# Restore one path from the latest snapshot into /tmp/restore (for a real restore, stop the target service first)
ssh devbox 'sudo restic -r sftp:macmini-backup:/Users/aravind-mac-mini/backups/restic-devbox --password-file /etc/fleet/restic-password restore latest --target /tmp/restore --include /home/aravind/dev/fleet/stacks/monitoring'
```

If devbox itself is lost, install restic on another machine, mount/copy the repository from the mini, and restore with the recovery password from the mini.

## Alerting

| Failure | Who alerts | Channel |
|---|---|---|
| A service, node resource, UPS, or the mini goes down | Gatus on devbox (13 checks) | Discord |
| **devbox** is unreachable | `local.fleet.devbox-watch` on the mini, every 60 seconds | Discord |
| Scheduled backup fails on devbox | `fleet-backup.service` trap | Discord |

The devbox watchdog checks the fleet agent over both the tailnet (`http://100.109.219.37/api/nodes/devbox/system`) and the LAN (`http://192.168.0.128/api/nodes/devbox/system`). It alerts after 3 consecutive failed checks (about 3 minutes) and sends a recovery message on the first successful check. Its webhook is stored only on the mini at `~/.config/fleet/discord-webhook` (mode `600`), copied from devbox's monitoring `.env`; the script and launchd unit are in `hosts/mini/` and installed by `bin/fleet apply mini`. Logs: `~/Library/Logs/fleet-devbox-watch.log`.

**Known gap:** if both machines are offline/dead at once, neither can send a Discord alert. A small external dead-man's-switch (for example healthchecks.io or UptimeRobot pinging the public status endpoint) is the missing piece for true always-on alerting. If the Discord webhook is rotated, update devbox's `stacks/monitoring/.env` and the mini's `~/.config/fleet/discord-webhook` together.

## Not yet backed up

These need a destination decision or a consistent-dump step and remain the main risk:

- **Media library** `/home/aravind/data/media/library` (~59 GB) on devbox. It is currently on a single disk with no backup.
- **Langfuse data** in Docker volumes (~16 GB: Postgres, ClickHouse, MinIO, Redis). Copying live volumes is not a safe database backup; use logical dumps (Postgres/ClickHouse) and MinIO/object export, then back up the dumps with restic.
- **Mini local data**: `~/.t3` (~9.5 GB), `~/aruba` work repos (~1.7 GB), `~/dev` (~0.5 GB), OrbStack volumes, T3 Code, Rex, EasyCLIProxyAPI config, and secrets like `~/.zsh/secrets.zsh` and the Kapitsa plist/API key.
- **Time Machine** on the mini: `tmutil destinationinfo` reports no destinations configured.

### Recommended next steps

1. **Attach an external SSD/USB disk** (one with room for the fleet) for an off-machine copy and Time Machine on the mini; this turns the current two-host copy into a real 3-2-1 setup. Add it as a second restic repository or copy the restic repo to it.
2. **Backup media and Langfuse** once there is space: add `/home/aravind/data/media/library` to a separate restic run if the disk allows, and schedule `pg_dump`/ClickHouse dumps into a backup directory included in restic.
3. **Back up mini secrets** (Kapitsa plist, `~/.zsh/secrets.zsh`, EasyCLIProxyAPI plist, `~/.ssh/authorized_keys`) to devbox or the external disk.
4. **Test a restore** of the encrypted repo at least once, and move the recovery password into the user's password manager rather than relying only on the mini copy.
5. **Add an external heartbeat** (healthchecks.io/UptimeRobot or similar) to cover the both-machines-down case.
