# OpenBMB MiniCPM on the mini

The on-demand [MiniCPM5-2B MLX model](https://huggingface.co/openbmb/MiniCPM5-2B-MLX) serves local development requests on port 8026. [Kapitsa](kapitsa.md) stays on 8025. The two servers share the bearer key in the mini’s private `~/.config/kapitsa/api-key`. Keep it out of Git and logs.

## Run from the Air

```sh
ssh macmini minicpm-start
ssh macmini minicpm-status
ssh macmini minicpm-stop
```

Use model `openbmb/MiniCPM5-2B-MLX` and base URL `http://127.0.0.1:8026/v1` on the mini. From the Air, use `ssh -N -L 8026:127.0.0.1:8026 macmini` with that same URL. The server listens on all interfaces. Use loopback, SSH or the tailnet to keep credentials private. The [MLX handler](../hosts/mini/minicpm/server.py) requires bearer authentication for model listing and completions. Health at `/health` is public. Thinking is disabled by default.

## Install and update

Run `bin/fleet apply mini` on the Air to link the [commands](../hosts/mini/minicpm/control.sh). On the mini, install uv and configure the shared key before running the [installer](../hosts/mini/minicpm/setup.sh).

```sh
ssh macmini 'minicpm-stop && ~/dev/fleet/hosts/mini/minicpm/setup.sh && minicpm-start'
```

The installer uses `~/minicpm5-mlx/.venv` and the Hugging Face cache. It creates `~/Library/LaunchAgents/local.openbmb.minicpm5.plist` with login startup disabled. Use the Fleet commands to manage the server. Stop it to release memory. Restart after key changes. Logs are in `~/Library/Logs/minicpm5-mlx.log`. Like Kapitsa, this manual service is outside proxy and monitoring inventories.
