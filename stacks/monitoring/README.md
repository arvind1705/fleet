# Monitoring

Scheduled health checks for the whole fleet, with alerts pushed to Discord (ntfy is the fallback when no Discord webhook is set).

- **Gatus** checks every service and node every one to two minutes and keeps the history. The status page is at <http://status.home.arpa> (and `status.local` on the LAN).
- **Discord** receives all alerts and recoveries through a channel webhook. See [Discord](#discord-optional).
- **ntfy** is the fallback when no Discord webhook is set. It listens on `127.0.0.1:8090` and is published only to the tailnet at `https://dev-linux.tail6f092f.ts.net:8444`. Alerts go to the `fleet` topic.

Both run on devbox (`stack@monitoring`) with host networking, so the checks see the same names and ports as devbox itself. Together they use well under 100 MB of RAM.

## What is checked

The Gatus config is generated from `inventory.json` by `edge/render.py` and installed at `/etc/fleet/gatus/config.yaml` by `bin/fleet apply devbox`. Gatus reloads it when it changes, so adding a service to the inventory and applying devbox is enough.

| Check | Source | Alert after |
|---|---|---|
| Each service, at the URL people use (`url`, else `http://<name_host>.home.arpa`) plus its extra `checks` URLs | inventory `services` | 3 failed checks (3 minutes) |
| Services with no such URL (e.g. EasyCLIProxyAPI) | the node's fleet agent reports the service as `up` | 3 minutes |
| `Resources` (per machine): agent reachable, disk, memory, swap, Tailscale running | `/api/nodes/<node>/system` via the edge's loopback (`127.0.0.1`) | 2 failed checks (4 minutes) |
| `CPU load` (per machine): 5-minute load average above 85% of `cpu_threads`, checked every 5 minutes | same | 6 failed checks (30 minutes) |
| `UPS` (nodes with `"ups": true`): agent reports the UPS present, on AC power and above `ups_percent` | same | 3 failed checks (3 minutes) |

Limits are in `inventory.json` under `monitoring.defaults` (including `ups_percent`), with per-node overrides in `monitoring.nodes`; each node's `cpu_threads` sets its load limit (devbox 3.4, mini 10.2). The load average smooths short spikes, so a brief burst neither alerts nor shows as a failed check. The UPS check alerts on any switch to battery or when charge falls to `ups_percent`, and also if the UPS disappears. Services marked `optional` are shown but do not alert; `"monitor": false` leaves a service out. Recoveries are announced too.

Limits: the load check would not have caught the December 2026 ClickHouse merge loop (one busy thread, load about 1.9 on devbox). Nothing alerts if devbox itself is down or offline, because both Gatus and ntfy run there. Notice that by the status page or the portal not loading.

## Look and the portal

The status page shares the portal's design. `edge/render.py` puts `portal/fleet.css` (colour tokens, light and dark) and `edge/gatus.css` (overrides for Gatus's own markup) into `ui.custom-css`, and sets the fleet mark, an **Overview** / **Status** header and group sorting. Gatus starts each machine's group collapsed, showing a tick or a count of failing checks; the browser remembers which groups you open. `edge/gatus.css` targets Gatus's markup, so check the page after changing the image tag.

Caddy proxies Gatus's read-only API under `/api/status/` on the portal's names. The portal uses it for the 24-hour uptime column.

## Install

From the workstation, after the change is committed:

```sh
bin/fleet apply devbox                    # renders the Gatus config, Caddy route, tailnet HTTPS :8444
ssh devbox '~/dev/fleet/stacks/setup-stacks.sh'   # enables stack@monitoring at boot
bin/fleet stacks devbox up monitoring
bin/fleet check
```

## Discord (alert channel)

Gatus has a native Discord alert provider. When `DISCORD_WEBHOOK_URL` is set, every alert the status page defines (services, `Resources`, `CPU load`, `UPS`) goes **only** to that Discord channel — ntfy is not configured in Gatus — with the same failure/success thresholds and a resolve message.

1. In Discord, open **Server Settings → Integrations → Webhooks → New Webhook**, pick the channel and copy the webhook URL.
2. On devbox, put the URL in the stack-local `.env` (gitignored, never synced, mode `600`):

   ```sh
   ssh devbox 'umask 077; printf "DISCORD_WEBHOOK_URL=%s\n" "<webhook-url>" > ~/dev/fleet/stacks/monitoring/.env'
   ```

3. From the workstation, re-render and recreate Gatus, then check:

   ```sh
   bin/fleet apply devbox
   bin/fleet stacks devbox up monitoring
   bin/fleet check
   ```

`edge/render.py` emits the `discord` provider and Discord endpoint alerts when `DISCORD_WEBHOOK_URL` is non-empty, and falls back to ntfy otherwise; `setup-edge.sh` reads the variable from `stacks/monitoring/.env` at render time. The generated config references `${DISCORD_WEBHOOK_URL}`, and the compose file passes the variable into the Gatus container, so the webhook itself is never written to the repo or `/etc/fleet`. To switch back to ntfy, remove the `.env` file and repeat the two commands. Discord receives alert and resolve messages; the live dashboard stays at the status page. The ntfy container still runs (it is an inventory service, health-checked on the status page) but Gatus does not alert through it while Discord is configured.

## Phone (ntfy fallback)

1. Install the **ntfy** app on the iPhone. Tailscale must be connected on the phone.
2. Add a subscription: topic `fleet`, **Use another server**, `https://dev-linux.tail6f092f.ts.net:8444`.
3. Send a test alert from devbox:

   ```sh
   ssh devbox 'curl -s -d "Test alert from devbox" http://127.0.0.1:8090/fleet'
   ```

iOS cannot hold a connection open to a self-hosted server. ntfy forwards a wake-up to `ntfy.sh` that carries only a hash of the topic URL; the app then fetches the message itself from devbox over Tailscale. Alert text never leaves the tailnet.

ntfy accepts anonymous publish and subscribe. That is acceptable only because it is reachable from the tailnet alone: keep it off Caddy (no `name_host`) and off the LAN.
