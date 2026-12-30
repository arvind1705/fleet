# Langfuse

Shared tracing for fleet clients. The web app and API are at
`https://dev-linux.tail6f092f.ts.net:8443`. Signed attachment URLs use port
`10000` on the same tailnet host. Postgres, Redis and ClickHouse stay on the
Compose network. Docker named volumes persist database, queue and object data.

## First install on devbox

Run `bin/fleet sync devbox` from the workstation. Then run on devbox:

```sh
cd ~/dev/fleet/stacks/langfuse
bash init-env.sh
sudo systemctl start stack@langfuse
```

Langfuse is on-demand: `setup-stacks.sh` leaves `stack@langfuse` disabled, so
it does not start at boot. Start and stop it from the portal at
`http://devbox.local` (devbox card → Details & controls → Langfuse) or with
`sudo systemctl start|stop stack@langfuse`. The portal drives Compose
directly (`up -d --wait` / `down`, volumes preserved) and Docker's
`unless-stopped` policy keeps the last chosen state across reboots: stopped
stays stopped, running comes back. While stopped the portal and Gatus treat
Langfuse as idle/optional and send no alerts. Do not `enable` the unit or
the stack will autostart at every boot again.

Run `bin/fleet apply devbox` from the Air to configure the two Tailscale HTTPS
routes from inventory. Use `bin/fleet check` to verify both the API and the
MinIO attachment route from the Air.

`init-env.sh` generates a mode-0600 `.env` and keeps an existing file.
On an empty database, Langfuse provisions the **Fleet Traces** project and
a **Fleet Admin** account. Retrieve the initial admin password directly
from the private file on devbox. The default account name is
`admin@example.test`. Create a separate project API key for each client
in the Langfuse UI. Set `LANGFUSE_HOST` (or the client's `LANGFUSE_BASE_URL`),
`LANGFUSE_PUBLIC_KEY` and `LANGFUSE_SECRET_KEY` in the client's private
configuration.

Verify that a test trace appears in Fleet Traces and that an attachment can
be uploaded and retrieved. The six containers have about 8 GiB of combined
memory limits. ClickHouse limits query and merge parallelism on devbox,
uses vertical merges (one column at a time) and
disables high-volume diagnostic logging while retaining query, part and error
logs. With horizontal merges and a 2 GiB limit, `events_full` merges hit
`MEMORY_LIMIT_EXCEEDED` and retried endlessly, pinning a core (December 2026).
The old `system.trace_log` and `system.text_log` tables left over from before
those logs were disabled were dropped then. The old `system.metric_log` repeatedly failed merges with
`MEMORY_LIMIT_EXCEEDED`, even after metric logging was disabled. On devbox it
was detached with `DETACH TABLE system.metric_log PERMANENTLY` so it stays
offline across restarts. The archived data remains in the ClickHouse volume
and can be recovered with `ATTACH TABLE system.metric_log`. The retained query,
part, error and background-schedule logs keep 7 days and flush every 30 s.
Before that they had no TTL and flushed every 7.5 s, which kept ClickHouse at
about 15% CPU while idle. When the TTL was added, ClickHouse renamed the old
tables to `*_0`, and they were dropped together with the leftover
`query_metric_log` and `query_views_log` (December 2026). Apply Compose
changes with `bin/fleet stacks devbox up langfuse` after syncing.

See the [Langfuse Compose guide](https://langfuse.com/self-hosting/deployment/docker-compose)
for details on the runtime dependencies.

MinIO has 1 GiB to avoid the memory ceiling it repeatedly hit at 512 MiB; Web and Worker each have 1.5 GiB, PostgreSQL 512 MiB and Redis 256 MiB (192 MiB maxmemory). The [30 December headroom report](../../docs/reports/2026-12-30.md) records the measurements and reasons. Dependency checks run every 20 seconds (30 for MinIO), with five-second startup checks. Keep the ClickHouse 3 GiB limit and merge settings when adjusting media capacity.
