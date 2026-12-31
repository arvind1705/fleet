#!/usr/bin/env bash
# Offline checks: shell/Python syntax, inventory consistency, edge render, Compose config.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

while IFS= read -r -d '' file; do
  [[ -f "$file" ]] || continue
  case "$file" in
    *.sh|bin/fleet) bash -n "$file" ;;
    *.py) python3 -c 'import ast,sys; ast.parse(open(sys.argv[1]).read(), sys.argv[1])' "$file" ;;
  esac
done < <(git ls-files -z --cached --others --exclude-standard)

python3 - <<'PY'
import json
inv = json.load(open("inventory.json"))
nodes = inv["nodes"]
assert sum(1 for n in nodes.values() if n.get("edge")) == 1, "exactly one edge node"
seen = set()
for s in inv["services"]:
    assert s["node"] in nodes, "%s: unknown node %s" % (s["id"], s["node"])
    name_host = s.get("name_host")
    if name_host:
        assert name_host not in seen, "duplicate name %s" % name_host
        seen.add(name_host)
    assert ":" in s["upstream"], "%s: upstream needs host:port" % s["id"]
    assert s.get("url", "https://").startswith(("https://", "http://")), "%s: url needs a scheme" % s["id"]
    icon = s.get("icon")
    if icon:
        import os
        assert icon.startswith("/icons/") and os.path.isfile("portal" + icon), "%s: icon %s not under portal/icons/" % (s["id"], icon)
for n, v in nodes.items():
    icon = v.get("icon")
    if icon:
        import os
        assert icon.startswith("/icons/") and os.path.isfile("portal" + icon), "%s: icon %s not under portal/icons/" % (n, icon)
    for st in v.get("stacks", []) + v.get("controls", []) + v.get("on_demand", []):
        import os
        assert os.path.isfile("stacks/%s/compose.yaml" % st), "%s: no stack %s" % (n, st)
if inv.get("monitoring"):
    for n, v in nodes.items():
        assert isinstance(v.get("cpu_threads"), int), "%s: monitoring needs cpu_threads" % n
        if v.get("ups"):
            lim = {**inv["monitoring"]["defaults"], **inv["monitoring"].get("nodes", {}).get(n, {})}
            assert isinstance(lim.get("ups_percent"), (int, float)), "%s: UPS monitoring needs ups_percent" % n
print("inventory ok")
PY

python3 scripts/docs.py
python3 agent/test_metrics.py
if command -v node >/dev/null 2>&1; then
  node --check portal/theme.js
  node scripts/test-status.js
  node scripts/test-overview.js
  sed -n '/^<script>$/,/^<\/script>$/p' portal/index.html | sed '1d;$d' | node --check
fi
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
python3 edge/render.py "$out/edge" >/dev/null
if command -v caddy >/dev/null 2>&1; then caddy validate --adapter caddyfile --config "$out/edge/Caddyfile" >/dev/null; echo "Caddyfile ok"; fi

if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  unset COMPOSE_ENV_FILES COMPOSE_FILE COMPOSE_PROFILES
  for stack in stacks/*/compose.yaml; do
    src="${stack%/*}"; dst="$out/stacks/${src##*/}"
    mkdir -p "$dst"; cp "$stack" "$dst/compose.yaml"
    if [[ -f "$src/.env.example" ]]; then cp "$src/.env.example" "$dst/.env"; fi
  done
  for stack in stacks/*/compose.yaml; do
    src="${stack%/*}"
    (cd "$out/stacks/${src##*/}" && docker compose config --quiet) && echo "compose ok: ${src##*/}"
  done
else
  echo "docker compose not found; skipped Compose validation"
fi
