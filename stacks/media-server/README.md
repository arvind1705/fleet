# Jellyfin and qBittorrent

[Portal](http://devbox.local) · [Jellyfin](http://jellyfin.local) · [qBittorrent](http://qbittorrent.local) · [Compose](compose.yaml) · [Devbox](../../hosts/devbox/README.md)

Both containers run on devbox. qBittorrent saves completed downloads directly into the folders Jellyfin watches. The Compose project is named `entertainment`. Keep that name and the existing library mounts stable when upgrading.

## Daily operation

Use **Machines → devbox → Details & controls** on the portal to stop or start the media stack. Stopping it interrupts streams and downloads. Check **Workloads** first. From the Air, run `bin/fleet stacks devbox status` for container state and `bin/fleet check` for routes.

For Compose changes, follow [deployment](../../docs/operations.md#deploy) and run `bin/fleet stacks devbox up media-server` while the stack is active. The [systemd template](../systemd/stack@.service) starts Compose with `up -d --wait` and stops it with `down`. Direct Compose commands bypass the parent unit. Use the portal or systemd for intentional stop/start so the playback helper follows the stack. Existing containers use `unless-stopped`. Image upgrades require a separate planned pull and recreation.

## First installation

1. Complete the [devbox baseline](../../hosts/devbox/README.md#setup-from-scratch) through stack bootstrap. [setup-stacks.sh](../setup-stacks.sh) creates directories and the private media environment if missing. The [example](.env.example) documents the keys. Reuse existing app data and matching credentials when present.
2. Check the host's LAN reservation, Docker access, Compose plugin, Python 3, curl and render/video groups. Confirm the host has `/dev/dri`. Start the unit on devbox with `sudo systemctl start stack@media-server`.
3. For a fresh installation only, run `cd ~/dev/fleet/stacks/media-server && ./set-credentials.sh` on devbox. This initializes the shared login and Jellyfin wizard, restarts containers as needed and verifies both logins. Skip this step when restoring a working login.
4. Configure the apps below. Run `bin/fleet apply devbox` from the Air to install and enable the [helper unit](../../hosts/devbox/fleet-playback.service). Verify both the media unit and helper are active.
5. For credential rotation, update the host-local media environment privately, rerun [set-credentials.sh](set-credentials.sh) and restart the helper to reload its environment. This resets both logins and can sign out clients. Avoid printing the environment or placing credentials in commands.

## Library and clients

The host root defaults to `~/data/media`. The compatibility symlink `~/entertainment` and second container mount preserve older Jellyfin database paths. Keep settings, databases, watch history and torrent state under `config/`. Temporary transcodes use disk-backed `cache/`.

| Content | qBittorrent save path | Host path relative to media root |
| --- | --- | --- |
| Movies | `/downloads/movies` | `library/movies` |
| Shows | `/downloads/tv` | `library/tv` |
| Incomplete | `/downloads/incomplete` | `library/incomplete` |

Set Movies as the default download path, use a TV category for shows and keep incomplete files separate. In Jellyfin add Movies and Shows libraries for the corresponding completed directories. Existing installations may use `/home/aravind/entertainment/library/movies` and `/home/aravind/entertainment/library/tv`. Avoid indexing both aliases. Enable real-time monitoring or scan the library manually. Moving a file outside qBittorrent can break seeding.

For TV discovery, the server advertises on UDP 7359. Enter `http://192.168.0.128:8096` manually if discovery fails. Prefer Direct Play. The qBittorrent WebUI uses port 8081 on both sides of the mapping. The peer port is 6881 TCP/UDP. Keep WebUI and streaming ports off public router forwarding. Use the [fleet access paths](../../docs/network.md) remotely.

## Playback priority

[playback.py](playback.py) runs as `fleet-playback.service` under the media stack. It checks local Jellyfin sessions every 30 seconds. A playing session allows one active download, while idle or paused sessions allow two. It verifies qBittorrent queue settings on transitions and every 15 minutes. It leaves speed settings and force-started torrents alone. Temporary API failures can leave the last limit in effect.

The helper uses the local media login. Only playback mode, unpaused stream count, queue limit, count and combined speed of downloading torrents with positive rates, and sample time go to `/run/fleet-playback/status.json`. The agent ignores samples older than 75 seconds. To suspend automation temporarily, stop the helper and set the desired queue in qBittorrent. The next stack start or devbox apply can bring the helper back. Make permanent policy changes in the repo.

## Playback performance

Jellyfin uses Intel Quick Sync on `/dev/dri/renderD128`. Keep hardware encoding and throttling enabled. The observed settings used a 180-second throttle delay and 720-second segment retention with deletion enabled. Keep transcodes on disk to avoid exhausting a small RAM disk during remuxing. The tested Intel driver advertised H.264 and HEVC Main, without Main10, VP9 or AV1. Prefer client decoding for those formats.

Check the driver on devbox with `docker exec jellyfin /usr/lib/jellyfin-ffmpeg/vainfo --display drm --device /dev/dri/renderD128`. Recheck the Intel render node after hardware changes. Jellyfin has 2.5 CPUs and 3 GiB of memory headroom; qBittorrent has 1 CPU and 512 MiB (December 2026). The [rollout report](../../docs/reports/2026-12-23.md) and [resource headroom report](../../docs/reports/2026-12-30.md) explain the resource budget.

## Troubleshooting

| Symptom | First check |
| --- | --- |
| Stack missing after reboot | On devbox run `systemctl status stack@media-server fleet-playback` and check the wired LAN address before restarting. |
| Workloads shows “up” without playback mode | Check helper state, sample age and authentication. Inspect logs locally. A host-local credential change requires reloading the helper. |
| qBittorrent rejects the UI request | Check both port settings, proxy route and hostname. Keep host-header validation enabled. |
| Empty library | Verify the configured path, permissions and completed download location. Rescan after correcting them. |
| Buffering | Check playback mode, the I/O stall gauge, memory ceiling events and simultaneous downloads before adjusting limits. |
