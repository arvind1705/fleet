# Monitoring

Scheduled health checks for the whole fleet, with alerts pushed to the phone.

- **Gatus** checks every service and node every one to two minutes and keeps the history. The status page is at <http://status.home.arpa> (and `status.local` on the LAN).
- **ntfy** delivers the alerts. It listens on `127.0.0.1:8090` and is published only to the tailnet at `https://dev-linux.tail6f092f.ts.net:8444`. Alerts go to the `fleet` topic.

Both run on devbox (`stack@monitoring`) with host networking, so the checks see the same names and ports as devbox itself. Together they use well under 100 MB of RAM.

## What is checked

The Gatus config is generated from `inventory.json` by `edge/render.py` and installed at `/etc/fleet/gatus/config.yaml` by `bin/fleet apply devbox`. Gatus reloads it when it changes, so adding a service to the inventory and applying devbox is enough.

| Check | Source | Alert after |
|---|---|---|
| Each service, at the URL people use (`url`, else `http://<name_host>.home.arpa`) plus its extra `checks` URLs | inventory `services` | 3 failed checks (3 minutes) |
| Services with no such URL (e.g. EasyCLIProxyAPI) | the node's fleet agent reports the service as `up` | 3 minutes |
| `<node> health`: agent reachable, disk, memory, swap, Tailscale running | `/api/nodes/<node>/system` | 2 failed checks (4 minutes) |
| `<node> CPU`: total CPU above the limit | same | 30 failed checks (30 minutes) |

Limits are in `inventory.json` under `monitoring.defaults`, with per-node overrides in `monitoring.nodes` (devbox alerts above 75% CPU). Services marked `optional` are shown but do not alert; `"monitor": false` leaves a service out. Recoveries are announced too.

Limits: a total-CPU check would not have caught the December 2026 ClickHouse merge loop (one of four threads busy, about 45% total). Nothing alerts if devbox itself is down or offline, because both Gatus and ntfy run there. Notice that by the status page or the portal not loading.

## Install

From the workstation, after the change is committed:

```sh
bin/fleet apply devbox                    # renders the Gatus config, Caddy route, tailnet HTTPS :8444
ssh devbox '~/dev/fleet/stacks/setup-stacks.sh'   # enables stack@monitoring at boot
bin/fleet stacks devbox up monitoring
bin/fleet check
```

## Phone

1. Install the **ntfy** app on the iPhone. Tailscale must be connected on the phone.
2. Add a subscription: topic `fleet`, **Use another server**, `https://dev-linux.tail6f092f.ts.net:8444`.
3. Send a test alert from devbox:

   ```sh
   ssh devbox 'curl -s -d "Test alert from devbox" http://127.0.0.1:8090/fleet'
   ```

iOS cannot hold a connection open to a self-hosted server. ntfy forwards a wake-up to `ntfy.sh` that carries only a hash of the topic URL; the app then fetches the message itself from devbox over Tailscale. Alert text never leaves the tailnet.

ntfy accepts anonymous publish and subscribe. That is acceptable only because it is reachable from the tailnet alone: keep it off Caddy (no `name_host`) and off the LAN.
