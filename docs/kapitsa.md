# Kapitsa (local LLM server), removed

[Kapitsa](https://github.com/nace-ai/kapitsa) serves local models (Qwen and others) on Apple silicon, with OpenAI- and Anthropic-compatible APIs. It ran on the mini from 2026-12-05 to 2026-12-13 and was removed when it was no longer needed. This page records the old setup so it can be rebuilt.

## What the mini ran

| Piece | Value |
|---|---|
| Binary | kapitsa 0.2.45 from the GitHub releases: `/opt/homebrew/bin/kapitsa`, plus its helpers `kapitsa-drex-pointer` and `kapitsa-systemone` |
| Model | `qwen3.5-4b:4bit` (`nace-ai/Qwen3.5-4B-MLX`, 4.3 GB on disk); the model loaded in about 4.3 GB of GPU memory and its DFlash drafter added about 0.9 GB |
| Listen | `127.0.0.1:18080` (loopback only; it was never added to `inventory.json`, Caddy or Tailscale) |
| Start at login | launchd agent `local.kapitsa.serve` |
| Data | `~/.cache/kapitsa` (models, SSD prefix cache, compiled plans, `serve.json`) |
| Log | `~/Library/Logs/kapitsa.log` |
| Rex | a `kapitsa` action in `hosts/mini/rex/init.lua` |

When idle for 10 minutes under memory pressure, Kapitsa unloads the model from the GPU and leaves about 0.4 GB resident. The next request reloads it in under a second. The prefix cache (`--disk-cache`) grows to its cap, so keep it small.

## Set it up again

1. **Install:** download the latest macOS arm64 release from <https://github.com/nace-ai/kapitsa/releases>, then put `kapitsa` and its `kapitsa-*` helpers in `/opt/homebrew/bin` (`chmod +x`, and clear quarantine with `xattr -d com.apple.quarantine <file>` if macOS blocks it). It updates itself afterwards (`kapitsa update`).
2. **Check the Mac and pick a model:** run `kapitsa doctor`, then pull the model with `kapitsa pull 4b` (`kapitsa --help` lists models and sizes; on the 24 GB mini, models up to about 20 GB fit).
3. **Flags:** a bare `kapitsa serve` reads `~/.cache/kapitsa/serve.json`. The old flags were:

   ```json
   ["--model", "nace-ai/Qwen3.5-4B-MLX", "--context", "49152", "--slots", "2", "--dflash", "auto", "--private", "--port", "18080", "--disk-cache", "2G", "--profile", "fast"]
   ```

   The old setup used `--disk-cache 8G`, which filled to 7.8 GB. Use `2G`, or `0` to turn the cache off.
4. **Start at login:** save this as `~/Library/LaunchAgents/local.kapitsa.serve.plist`, replacing `HOME` with the real home directory (`/Users/aravind-mac-mini`):

   ```xml
   <?xml version="1.0" encoding="UTF-8"?>
   <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
   <plist version="1.0"><dict>
     <key>Label</key><string>local.kapitsa.serve</string>
     <key>ProgramArguments</key><array>
       <string>/opt/homebrew/bin/kapitsa</string><string>serve</string>
     </array>
     <key>EnvironmentVariables</key><dict>
       <key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
     </dict>
     <key>WorkingDirectory</key><string>HOME</string>
     <key>RunAtLoad</key><true/>
     <key>KeepAlive</key><true/>
     <key>ThrottleInterval</key><integer>10</integer>
     <key>ProcessType</key><string>Interactive</string>
     <key>StandardOutPath</key><string>HOME/Library/Logs/kapitsa.log</string>
     <key>StandardErrorPath</key><string>HOME/Library/Logs/kapitsa.log</string>
   </dict></plist>
   ```

   Then load it and check it:

   ```bash
   launchctl bootstrap "gui/$(id -u)" ~/Library/LaunchAgents/local.kapitsa.serve.plist
   curl -sf http://127.0.0.1:18080/health && tail ~/Library/Logs/kapitsa.log
   ```

   After changing `serve.json`, restart it with `launchctl kickstart -k "gui/$(id -u)/local.kapitsa.serve"`.
5. **Use it:** from the Air, `ssh -L 18080:127.0.0.1:18080 macmini`, then open <http://127.0.0.1:18080> for the chat page, or point a client at `http://127.0.0.1:18080/v1` with model `qwen3.5-4b`. On the mini, `kapitsa claude` (or `codex`, `opencode`, …) starts a coding agent on the running server.
6. **Rex action (optional):** add this to `hosts/mini/rex/init.lua`, push, run `bin/fleet sync mini`, then `rex config reload` on the mini. `rex do kapitsa` starts the agent if `/health` fails, and `rex do kapitsa restart=true` restarts it.

   ```lua
   local KAPITSA_JOB   = "local.kapitsa.serve"
   local KAPITSA_PLIST = os.getenv("HOME") .. "/Library/LaunchAgents/" .. KAPITSA_JOB .. ".plist"
   local KAPITSA_URL   = "http://127.0.0.1:18080"

   local function kapitsa_healthy()
     local r = rex.exec({ "curl", "-sf", "-m", "2", KAPITSA_URL .. "/health" }, { timeout = 5 })
     return r ~= nil and r.ok
   end

   rex.action{
     name        = "kapitsa",
     title       = "Start Kapitsa Server",
     description = "Start or restart the kapitsa launchd agent",
     args        = { restart = "boolean?" },
     run = function(ctx, args)
       if not args.restart and kapitsa_healthy() then
         return { status = "running", url = KAPITSA_URL }
       end
       local r = rex.exec({ "sh", "-c",
         'd="gui/$(id -u)"; launchctl print "$d/' .. KAPITSA_JOB .. '" >/dev/null 2>&1 ' ..
         '|| launchctl bootstrap "$d" "' .. KAPITSA_PLIST .. '"; ' ..
         'launchctl kickstart ' .. (args.restart and "-k " or "") .. '"$d/' .. KAPITSA_JOB .. '"' },
         { timeout = 20 })
       if r == nil or not r.ok then
         error("launchctl failed: " .. (r and r.stderr or "?"), 0)
       end
       return { status = args.restart and "restarted" or "started", url = KAPITSA_URL,
                log = "~/Library/Logs/kapitsa.log" }
     end,
   }
   ```

7. **Fleet docs:** list the agent in `hosts/mini/README.md` (Runs line and the launchd agents row). To reach it through the edge proxy or show it on the portal, add it to `inventory.json` and expose the port on the tailnet the way 9108 is.

## Remove it

```bash
launchctl bootout "gui/$(id -u)/local.kapitsa.serve"
rm -f ~/Library/LaunchAgents/local.kapitsa.serve.plist ~/Library/Logs/kapitsa.log
rm -f /opt/homebrew/bin/kapitsa /opt/homebrew/bin/kapitsa-*
rm -rf ~/.cache/kapitsa
```

Then take the `kapitsa` action out of `hosts/mini/rex/init.lua`, deploy it and run `rex config reload`.
