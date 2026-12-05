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
sudo systemctl enable --now stack@langfuse
sudo tailscale serve --bg --https=8443 http://127.0.0.1:3005
sudo tailscale serve --bg --https=10000 http://127.0.0.1:9090
```

`init-env.sh` generates a mode-0600 `.env` and keeps an existing file.
On an empty database, Langfuse provisions the **Fleet Traces** project and
a **Fleet Admin** account. Retrieve the initial admin password directly
from the private file on devbox. The default account name is
`admin@example.test`. Create a separate project API key for each client
in the Langfuse UI. Set `LANGFUSE_HOST` (or the client's `LANGFUSE_BASE_URL`),
`LANGFUSE_PUBLIC_KEY` and `LANGFUSE_SECRET_KEY` in the client's private
configuration.

Check `/api/public/health` from a tailnet client and verify that a test trace
appears in Fleet Traces. The six containers have just under 5 GiB of combined
memory limits. Check RAM, swap activity and disk latency during a real batch
run alongside media playback before switching all clients.

See the [Langfuse Compose guide](https://langfuse.com/self-hosting/deployment/docker-compose)
for details on the runtime dependencies.
