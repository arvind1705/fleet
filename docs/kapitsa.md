# Kapitsa (local LLM server)

[Kapitsa](https://github.com/nace-ai/kapitsa) serves local models (Qwen and others) on Apple silicon, with OpenAI- and Anthropic-compatible APIs. On the mini it runs **on demand**: stopped by default, never started at boot or login, and started or stopped with the commands below.

## What the mini runs

| Piece | Value |
|---|---|
| Binary | `kapitsa` 0.2.43 from Homebrew: `/opt/homebrew/bin/kapitsa` |
| Model | `qwen3.5-4b` (`nace-ai/Qwen3.5-4B-MLX`, about 4.3 GB); loaded into GPU memory on first request |
| Listen | `0.0.0.0:8000`, API key required; health at `http://127.0.0.1:8000/health`, API at `/v1` |
| Launchd job | `ai.nace.kapitsa.qwen35-4b` |
| Launchd plist | `~/Library/LaunchAgents/ai.nace.kapitsa.qwen35-4b.plist` (mode `600`; holds the `--api-key` argument) |
| Boot/login | **Off**: `RunAtLoad` is `false` and there is no `KeepAlive` |
| Log | `~/Library/Logs/kapitsa-qwen35-4b.log` |
| Data | `~/.cache/kapitsa` (models and SSD prefix cache) |

The server is not in `inventory.json`, Caddy, Tailscale Serve or Gatus. With `--host 0.0.0.0` it is reachable on port 8000 from the LAN and tailnet, protected by the API key; keep the plist private and never paste its `ProgramArguments` or the log if it contains the key.

## Start and stop

The commands live in `hosts/mini/bin/` and `bin/fleet apply mini` links them into `~/.local/bin` (which is on `PATH` for both interactive and non-interactive SSH sessions):

```sh
ssh macmini kapitsa-start     # load the job if needed, start it, wait for /health
ssh macmini kapitsa-stop      # stop the process and unload the job
ssh macmini kapitsa-status    # running, loaded but idle, or stopped
```

On the mini itself, run them without `ssh`:

```sh
kapitsa-start
kapitsa-stop
kapitsa-status
```

How they work:

- `kapitsa-start` uses `launchctl bootstrap` if the job is not loaded, then `launchctl kickstart` if `/health` is not answering. It waits up to 30 seconds for `http://127.0.0.1:8000/health`.
- `kapitsa-stop` runs `launchctl bootout`, which terminates the process and unloads the job, then waits until the health endpoint and job are both gone.
- macOS may register the LaunchAgent at login, but with `RunAtLoad` off and no `KeepAlive` it stays idle until `kapitsa-start`.

## Using it

From the Air:

```sh
ssh -L 8000:127.0.0.1:8000 macmini
```

Then open <http://127.0.0.1:8000> for the chat page, or point an API client at `http://127.0.0.1:8000/v1` with model `qwen3.5-4b` and the API key from the plist. On the mini, `kapitsa claude` (or `codex`, `opencode`, …) can use the running server.

## Setup and changes

1. Install Kapitsa (`brew install kapitsa`) and pull the model (`kapitsa pull 4b`).
2. Save the launch agent as `~/Library/LaunchAgents/ai.nace.kapitsa.qwen35-4b.plist` with mode `600`. Fill in the real home directory and API key; **keep `RunAtLoad` false and omit `KeepAlive`**:

   ```xml
   <?xml version="1.0" encoding="UTF-8"?>
   <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
   <plist version="1.0"><dict>
     <key>Label</key><string>ai.nace.kapitsa.qwen35-4b</string>
     <key>ProgramArguments</key><array>
       <string>/opt/homebrew/bin/kapitsa</string><string>serve</string>
       <string>--model</string><string>4b</string>
       <string>--host</string><string>0.0.0.0</string>
       <string>--port</string><string>8000</string>
       <string>--api-key</string><string>REPLACE_WITH_API_KEY</string>
     </array>
     <key>EnvironmentVariables</key><dict>
       <key>PATH</key><string>/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
     </dict>
     <key>RunAtLoad</key><false/>
     <key>StandardOutPath</key><string>/Users/aravind-mac-mini/Library/Logs/kapitsa-qwen35-4b.log</string>
     <key>StandardErrorPath</key><string>/Users/aravind-mac-mini/Library/Logs/kapitsa-qwen35-4b.log</string>
   </dict></plist>
   ```

   Set permissions with `chmod 600 ~/Library/LaunchAgents/ai.nace.kapitsa.qwen35-4b.plist`.
3. From the workstation, `bin/fleet apply mini` links the start, stop and status commands. Leave Kapitsa stopped by default (`kapitsa-stop`).
4. After editing the plist, run `kapitsa-stop` then `kapitsa-start` to apply the change. Do not print the plist: it contains the API key.
