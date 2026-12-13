rex.bind("cmd+c", "pane.copy")
rex.bind("alt+cmd+left", "client.tab.previous")
rex.bind("alt+cmd+right", "client.tab.next")
rex.bind("cmd+left", "pane.focus_previous")
rex.bind("cmd+right", "pane.focus_next")

-- Kapitsa LLM server runs as a launchd agent (local.kapitsa.serve), not in a
-- Rex session. Flags live in ~/.cache/kapitsa/serve.json.
--   rex do kapitsa              start it (no-op if already healthy)
--   rex do kapitsa restart=true restart it (e.g. after editing serve.json)
--   rex run -- tail -f ~/Library/Logs/kapitsa.log   watch logs in a tab
local KAPITSA_PORT  = 18080
local KAPITSA_JOB   = "local.kapitsa.serve"
local KAPITSA_PLIST = os.getenv("HOME") .. "/Library/LaunchAgents/" .. KAPITSA_JOB .. ".plist"
local KAPITSA_URL   = "http://127.0.0.1:" .. KAPITSA_PORT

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
