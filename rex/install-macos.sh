#!/bin/zsh
# Make the Rex.app server reachable over this Mac's existing Tailscale
# (standalone Tailscale app), via a tailnet:// listener. Self-contained: copy just this file.
#
#   ./install-macos.sh            install and restart the Rex server now
#   ./install-macos.sh --no-start only write the files
#   PORT=7297 ./install-macos.sh  choose the tailnet port (default 7297)
#
# Restarting the server ends programs running in Rex sessions; the sessions
# themselves are restored.
set -euo pipefail

PORT=${PORT:-7297}
START=1; [[ ${1:-} == --no-start ]] && START=0

REX="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
SHARE="$HOME/.local/share/rex-tailnet"
STATE="$HOME/.local/state/rex-tailnet"
AGENTS="$HOME/Library/LaunchAgents"
TS_SOCK="$STATE/ts.sock"
UID_=$(id -u)

if (( START )); then
  if [[ -n ${REX_BLOCK:-} ]]; then
    echo "Note: running inside a Rex terminal. This window will close when the Rex server"
    echo "is replaced; the install still finishes. Check afterwards with:"
    echo "  rex --autostart=false server status | grep listener"
    echo
  fi
  [[ -x $REX ]] || { echo "Rex.app server not found at: $REX (open Rex.app once first)"; exit 1; }
  [[ -L /Library/Tailscale/ipnport ]] || {
    echo "Standalone Tailscale app not found (/Library/Tailscale/ipnport missing)."
    echo "If /var/run/tailscaled.socket exists (Homebrew/open-source tailscaled), skip the bridge"
    echo "and drop --tailscaled-socket from rex-server.sh. The App Store Tailscale isn't supported."
    exit 1
  }
fi

mkdir -p "$SHARE" "$STATE" "$AGENTS"
cat > "$SHARE/ts-localapi-bridge.py" <<'PYEOF'
#!/usr/bin/env python3
"""Expose the macOS standalone Tailscale LocalAPI (TCP port + sameuserproof token)
as a Unix socket, so tools that expect /var/run/tailscaled.socket can use it.

Usage: ts-localapi-bridge.py /path/to/tailscaled.sock
"""
import base64, os, socket, sys, threading

SOCK = sys.argv[1]
TSDIR = "/Library/Tailscale"


def upstream():
    port = os.readlink(os.path.join(TSDIR, "ipnport"))
    with open(os.path.join(TSDIR, f"sameuserproof-{port}")) as f:
        token = f.read().strip()
    auth = base64.b64encode(f":{token}".encode()).decode()
    s = socket.create_connection(("127.0.0.1", int(port)))
    return s, auth


def pipe(src, dst):
    try:
        while True:
            b = src.recv(65536)
            if not b:
                break
            dst.sendall(b)
    except OSError:
        pass
    finally:
        try:
            dst.shutdown(socket.SHUT_WR)
        except OSError:
            pass


def inject(client, up, auth):
    """Forward client->upstream, adding auth to every request head."""
    buf = b""
    try:
        while True:
            b = client.recv(65536)
            if not b:
                break
            buf += b
            out = b""
            # Inject into each complete request head; pass bodies through.
            while True:
                i = buf.find(b"\r\n\r\n")
                if i < 0 or not buf[:i].split(b"\r\n", 1)[0].endswith(b"HTTP/1.1"):
                    break
                head, rest = buf[:i], buf[i + 4:]
                lines = [l for l in head.split(b"\r\n")
                         if not l.lower().startswith((b"authorization:", b"sec-tailscale:"))]
                lines += [f"Authorization: Basic {auth}".encode(), b"Sec-Tailscale: localapi"]
                cl = 0
                for l in lines:
                    if l.lower().startswith(b"content-length:"):
                        cl = int(l.split(b":", 1)[1])
                if len(rest) < cl:
                    break
                out += b"\r\n".join(lines) + b"\r\n\r\n" + rest[:cl]
                buf = rest[cl:]
            if out:
                up.sendall(out)
            if buf and not buf.lstrip().startswith((b"GET", b"POST", b"PUT", b"PATCH", b"DELETE", b"HEAD")):
                up.sendall(buf)  # upgraded/streaming bytes
                buf = b""
    except OSError:
        pass
    finally:
        try:
            up.shutdown(socket.SHUT_WR)
        except OSError:
            pass


def handle(client):
    try:
        up, auth = upstream()
    except OSError:
        client.close()
        return
    t = threading.Thread(target=pipe, args=(up, client), daemon=True)
    t.start()
    inject(client, up, auth)
    t.join()
    client.close()
    up.close()


if os.path.exists(SOCK):
    os.unlink(SOCK)
srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(SOCK)
os.chmod(SOCK, 0o600)
srv.listen(16)
while True:
    c, _ = srv.accept()
    threading.Thread(target=handle, args=(c,), daemon=True).start()
PYEOF

cat > "$SHARE/rex-server.sh" <<EOF
#!/bin/zsh
# Start the personal Rex server with a tailnet:// listener on the system Tailscale.
# Run by $AGENTS/local.rex.server-tailnet.plist.
REX="$REX"
SOCK="\$HOME/Library/Application Support/rex/server.sock"
TS_SOCK="$TS_SOCK"

# Wait until Tailscale is up (through the bridge), since the listener binds to the tailnet IP.
for i in {1..120}; do
  /usr/bin/curl -s --max-time 2 --unix-socket "\$TS_SOCK" http://local-tailscaled.sock/localapi/v0/status \\
    | grep -q '"BackendState": "Running"' && break
  sleep 2
done

# If another Rex server holds the socket (Rex.app starts its own, without the tailnet
# listener), replace it. Its sessions are restored; programs running in them end.
# If it already has the tailnet listener, wait for it to exit rather than fight over the socket.
while STATUS=\$("\$REX" --autostart=false server status 2>/dev/null); do
  if [[ \$STATUS == *"tailnet://"* ]]; then
    sleep 30
  else
    echo "\$(date '+%F %T') replacing running Rex server that has no tailnet listener"
    "\$REX" --autostart=false server stop
    break
  fi
done

exec "\$REX" server run \\
  --listen "unix://\${SOCK// /%20}" \\
  --tailscaled-socket "\$TS_SOCK" \\
  --extra-listen tailnet://:$PORT \\
  --websocket-origin-pattern https://rex.superlogical.com \\
  --log-max-size 50MiB --max-sessions 64 --max-blocks 1024 \\
  --max-windows 64 --max-panes 64 --log-format text
EOF
chmod +x "$SHARE/rex-server.sh" "$SHARE/ts-localapi-bridge.py"

cat > "$AGENTS/local.rex.ts-bridge.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>local.rex.ts-bridge</string>
  <key>ProgramArguments</key><array>
    <string>/usr/bin/python3</string><string>-I</string>
    <string>$SHARE/ts-localapi-bridge.py</string>
    <string>$TS_SOCK</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardErrorPath</key><string>$STATE/bridge.log</string>
</dict></plist>
EOF

cat > "$AGENTS/local.rex.server-tailnet.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>local.rex.server-tailnet</string>
  <key>ProgramArguments</key><array><string>$SHARE/rex-server.sh</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>StandardOutPath</key><string>$STATE/server.log</string>
  <key>StandardErrorPath</key><string>$STATE/server.log</string>
</dict></plist>
EOF
plutil -lint -s "$AGENTS/local.rex.ts-bridge.plist" "$AGENTS/local.rex.server-tailnet.plist"
echo "Wrote $SHARE and $AGENTS/local.rex.{ts-bridge,server-tailnet}.plist"
(( START )) || exit 0

# bootout returns before the job is gone, and bootstrapping too early fails with error 5.
unload() {
  launchctl bootout "gui/$UID_/$1" 2>/dev/null || true
  for i in {1..20}; do launchctl print "gui/$UID_/$1" >/dev/null 2>&1 || return 0; sleep 0.5; done
}
load() {
  for i in {1..5}; do launchctl bootstrap "gui/$UID_" "$AGENTS/$1.plist" 2>/dev/null && return 0; sleep 1; done
  launchctl bootstrap "gui/$UID_" "$AGENTS/$1.plist"   # last try, showing the error
}
unload local.rex.server-tailnet
unload local.rex.ts-bridge
load local.rex.ts-bridge
DNS=""
for i in {1..15}; do
  DNS=$(curl -s --max-time 2 --unix-socket "$TS_SOCK" http://local-tailscaled.sock/localapi/v0/status \
    | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))' 2>/dev/null || true)
  [[ -n $DNS ]] && break; sleep 1
done
echo "From another tailnet device:  rex -S http://${DNS:-<this-mac>.<tailnet>.ts.net}:$PORT ls"

# launchd now owns the switch: the job replaces Rex.app's server itself, so it completes
# even if this script is killed (e.g. when run inside a Rex terminal).
load local.rex.server-tailnet
for i in {1..40}; do
  "$REX" --autostart=false server status 2>/dev/null | grep -q "tailnet://:$PORT" && break
  sleep 1
done
"$REX" --autostart=false server status | grep -E '^(listener|pid)'
