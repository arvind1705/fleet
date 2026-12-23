# Monitoring

Scheduled health checks for the whole fleet, with alerts pushed to Discord.

- **Gatus** checks service routes, agents and UPS state every minute and resource and load limits every five minutes. The status page is at <http://status.home.arpa> (and `status.local` on the LAN).
- **Discord** receives all alerts and recoveries through a channel webhook. See [Discord](#discord-alert-channel).

Gatus runs on devbox (`stack@monitoring`) with host networking, so the checks see the same names and ports as devbox itself. The [Compose definition](compose.yaml) caps memory at 128 MiB.

## What is checked

The Gatus config is generated from `inventory.json` by `edge/render.py` and installed at `/etc/fleet/gatus/config.yaml` by `bin/fleet apply devbox`. Gatus reloads changed configuration. Apply the service owner as well to refresh upstream probes.

| Check | Source | Alert after |
|---|---|---|
| Each service, at the URL people use (`url`, else `http://<name_host>.home.arpa`) | inventory `services` (alerts default off for optional services and can be set explicitly with `alert`) | 5 failed checks (5 minutes) |
| Extra service `checks` URLs | inventory `services[].checks` | status page only (no duplicate alert) |
| Services with no such URL | the node's fleet agent reports the service as `up` | 5 failed checks (5 minutes) |
| `Agent` (per machine): agent reachable and Tailscale running | `/api/nodes/<node>/system` via the edge's loopback (`127.0.0.1`) | 5 failed checks (5 minutes) |
| `Resources` (per machine): disk, memory, plus swap (Linux) or memory pressure (macOS) | same, checked every 5 minutes | 3 failed checks (15 minutes) |
| `CPU load` (per machine): 5-minute load average above 85% of `cpu_threads`, checked every 5 minutes | same | 6 failed checks (30 minutes) |
| `UPS` (nodes with `"ups": true`): UPS switches to battery or charge drops to/below `ups_percent` | same | 3 failed checks (3 minutes) |

Limits are in `inventory.json` under `monitoring.defaults` (including `ups_percent` and `memory_free_percent`), with per-node overrides in `monitoring.nodes`; each node's `cpu_threads` sets its load limit (devbox 3.4, mini 10.2). `Resources` omits `swap_percent` on macOS (where swap grows dynamically in 1 GB chunks) and uses macOS `memory_pressure` instead. `Resources`, `CPU load` and `UPS` omit reachability checks so a reboot or node outage only fires `Agent` instead of cascading alerts. The `UPS` check only alerts on battery/low-charge events; USB-wedge disconnects are recovered and alerted by `fleet-ups-watch` on the mini. Services with `"alert": false` stay on the status page without pinging Discord. Optional services default to no alerts unless overridden. Setting `"monitor": false` leaves a service out. Recovery notifications follow two successful checks.

Limits: the load check would not have caught the December 2026 ClickHouse merge loop (one busy thread, load about 1.9 on devbox). If devbox itself goes down or offline, `fleet-devbox-watch` on the mini alerts Discord after 5 failed checks (5 minutes).

## Look and the portal

Fleet serves [Status](http://status.local/) on both status hostnames. Caddy serves the static dashboard at the root and forwards the API, health probe and [native diagnostics](http://status.local/?gatus=1) to Gatus. The native UI retains its own Gatus settings and styling. Fleet uses the same theme selector as Overview, saved separately on each origin.

The browser loads the expected groups, checks and intervals from `checks.json`, generated alongside Gatus configuration. Reload the page after changing inventory. One request fetches up to 30 samples per check every minute while visible. Bars represent samples, so five-minute checks cover a longer period. Expand a row and move the slider to inspect a timestamp, probe duration and failure details. Probe duration for CPU and resources measures the agent request. It does not measure CPU or memory usage.

Missing results, timestamps more than a minute ahead and samples older than two intervals plus 15 seconds need attention. Failed checks appear first. A refresh failure keeps the last readings with a warning. These display rules do not change Discord alert thresholds. Run `bin/fleet apply devbox` to deploy the UI and generated routes.

Caddy proxies Gatus's read-only API under `/api/status/` on the portal's names. The portal uses it for the 24-hour uptime column.

## Install

From the workstation, after the change is committed:

```sh
bin/fleet apply devbox                    # renders the Gatus config, Caddy route and Discord alert config
ssh devbox '~/dev/fleet/stacks/setup-stacks.sh'   # enables stack@monitoring at boot
bin/fleet stacks devbox up monitoring
bin/fleet check
```

## Discord (alert channel)

Gatus has a native Discord alert provider. When `DISCORD_WEBHOOK_URL` is set, every alert the status page defines (services, `Resources`, `CPU load`, `UPS`) goes to that Discord channel, with the same thresholds and a resolve message. Without the webhook, Gatus monitors and keeps history but sends no alerts.

1. In Discord, open **Server Settings → Integrations → Webhooks → New Webhook**, pick the channel and copy the webhook URL.
2. On devbox, use a private editor to set `DISCORD_WEBHOOK_URL` in `~/dev/fleet/stacks/monitoring/.env` with mode 600. Avoid shell history and preserve other keys. The mini’s [independent watchdog](../../hosts/mini/README.md#devbox-watchdog) uses a separate private copy. Rotate both together.

3. From the workstation, re-render and recreate Gatus, then check:

   ```sh
   bin/fleet apply devbox
   bin/fleet stacks devbox up monitoring
   bin/fleet check
   ```

`edge/render.py` emits the `discord` provider and Discord endpoint alerts only when `DISCORD_WEBHOOK_URL` is non-empty; `setup-edge.sh` reads the variable from `stacks/monitoring/.env` at render time. The generated config references `${DISCORD_WEBHOOK_URL}`, and the compose file passes the variable into the Gatus container, so the webhook itself is never written to the repo or `/etc/fleet`. To disable Gatus alerts, unset only the webhook entry and repeat the two commands. Discord receives alert and resolve messages; the live dashboard stays at the status page.
