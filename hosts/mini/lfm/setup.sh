#!/usr/bin/env bash
# Optional install on the mini. Keep downloads and the API key outside Git.
set -euo pipefail
umask 077
here="$(cd "$(dirname "$0")" && pwd)"
root="$HOME/.local/share/lfm3-server"
src="$HOME/dev/lfm3-metal"
rev=2ac2333bb1f6509d193813f2d3620618c7a16dfc
if launchctl print "gui/$(id -u)/local.lfm3.metal" >/dev/null 2>&1; then
  echo "Run lfm-stop before installing." >&2
  exit 1
fi
mkdir -p "$root" "$HOME/dev" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
if [[ ! -e "$src" ]]; then
  git clone https://github.com/Liquid4All/lfm3-metal.git "$src"
  git -C "$src" checkout --detach "$rev"
fi
[[ "$(git -C "$src" rev-parse HEAD)" == "$rev" ]] || {
  echo "Expected $rev in $src. Check the existing checkout before changing it." >&2
  exit 1
}
(cd "$src" && uv run python -c 'import lfm; lfm.prepare("text")')
cd "$root"
[[ -x .venv/bin/python ]] || uv venv --python 3.14
uv pip install --python .venv/bin/python -r "$here/requirements.txt"
hash=9587f19b9e5a7bff8fb919556267f33fa886c7dce6818a68fe074175b616a094
if ! echo "$hash  lfm.jinja" | shasum -a 256 -c - >/dev/null 2>&1; then
  curl -fsSL https://huggingface.co/LiquidAI/LFM3-1.7B/resolve/main/chat_template.jinja -o lfm.jinja.tmp
  echo "$hash  lfm.jinja.tmp" | shasum -a 256 -c -
  mv lfm.jinja.tmp lfm.jinja
fi
clang++ -O2 -std=c++17 -DLFM_LIB -fobjc-arc -I"$src" "$src/lfm.mm" "$here/worker.cpp" \
  -framework Metal -framework Foundation -o worker.tmp
mv worker.tmp worker
install -m 600 "$src/lfm.metal" "$here/server.py" .
.venv/bin/python - <<'PY'
import plistlib
import secrets
from pathlib import Path

root = Path.cwd()
key = root / "api-key"
if not key.exists():
    with key.open("x") as f:
        f.write(secrets.token_hex(32) + "\n")
key.chmod(0o600)
label = "local.lfm3.metal"
log = str(Path.home() / "Library/Logs/lfm3-metal.log")
plist = Path.home() / f"Library/LaunchAgents/{label}.plist"
plist.write_bytes(plistlib.dumps(dict(
    Label=label, RunAtLoad=False, WorkingDirectory=str(root),
    ProgramArguments=[str(root / ".venv/bin/python"), str(root / "server.py")],
    EnvironmentVariables={"TOKENIZERS_PARALLELISM": "false"},
    StandardOutPath=log, StandardErrorPath=log,
)))
PY
echo "LFM3 is installed and stopped. Run lfm-start when needed."
