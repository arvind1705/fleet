# LFM3 on the mini

Use [LFM3 Metal](https://github.com/Liquid4All/lfm3-metal) for low-latency local development and tests. [Kapitsa](kapitsa.md) remains available on port 8000. Each server has its own key and launch agent. Neither starts at login or appears in the portal, proxy or monitoring inventory.

## Run from the Air

```sh
ssh macmini lfm-start
ssh macmini lfm-status
ssh macmini lfm-stop
```

[Mini apply](../hosts/mini/apply.sh) links the three [commands](../hosts/mini/lfm/control.sh) into `~/.local/bin`. Start waits for HTTP health. The first generation loads the Metal worker. Keep the server running during a development session for warm requests. After ten idle minutes the worker releases the weights and the HTTP server stays available. Stop unloads the launchd job.

## Connect

- Model `lfm3-1.7b`, base URL `http://127.0.0.1:8001/v1` on the mini. From the Air run `ssh -N -L 8001:127.0.0.1:8001 macmini` and use the same URL.
- The server listens on `0.0.0.0:8001`. Use loopback, an SSH tunnel or the tailnet to protect the bearer token. Only `GET /health` is public. Clients read the token from the mini's mode-600 `~/.local/share/lfm3-server/api-key`. Never print or commit it.
- The [adapter](../hosts/mini/lfm/server.py) supports OpenAI-compatible model listing and chat completions, including named function calls and buffered SSE. It runs one generation at a time with 32,768 tokens shared by input and output. Greedy decoding and thinking off are the defaults. Streaming clients receive the completed answer in a chunk.
- The [worker](../hosts/mini/lfm/worker.cpp) uses LFM3-1.7B Q4_0 and a 15-node DFlash2 draft tree. Use this endpoint for local testing. Verify output quality separately with the intended deployment model.

## Install or update

Requires a logged-in Apple silicon mini with Metal 4 neural accelerators, Xcode Command Line Tools and uv. From the Air, after publishing the Fleet change, run the following. Skip apply if the commands are already linked and only the server files changed, using `bin/fleet sync mini` instead.

```sh
bin/fleet apply mini
ssh macmini 'lfm-stop && ~/dev/fleet/hosts/mini/lfm/setup.sh'
ssh macmini 'lfm-start && lfm-status'
```

The [optional installer](../hosts/mini/lfm/setup.sh) checks out the pinned upstream revision in `~/dev/lfm3-metal` on a fresh machine, prepares the model files and builds the adapter in `~/.local/share/lfm3-server`. It preserves the key on reinstall and writes `~/Library/LaunchAgents/local.lfm3.metal.plist` with automatic startup disabled. Routine apply only links commands. Run the installer again after adapter changes.

For startup failures check the installed plist, available port and `~/Library/Logs/lfm3-metal.log` locally. For a missing model check the files under `~/dev/lfm3-metal/models`. To switch back, stop LFM3 and use the Kapitsa endpoint with its own key.
