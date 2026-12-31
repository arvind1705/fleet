#!/usr/bin/env bash
set -euo pipefail
umask 077
dir="$(cd "$(dirname "$0")" && pwd)"
root="$HOME/minicpm5-mlx"
mkdir -p "$root" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
test -s "$HOME/.config/kapitsa/api-key" || { echo "Missing Kapitsa API key" >&2; exit 1; }
cd "$root"
[[ -x .venv/bin/python ]] || uv venv --python 3.14
uv pip install --python .venv/bin/python 'mlx-lm==0.32.2' 'gguf==0.19.0'
.venv/bin/python - "$dir/server.py" <<'PY'
import plistlib
import sys
from pathlib import Path

from huggingface_hub import snapshot_download

model = "openbmb/MiniCPM5-2B-MLX"
snapshot_download(model, allow_patterns=["*.json", "*.jinja", "*.safetensors"])
home = Path.home()
label = "local.openbmb.minicpm5"
log = str(home / "Library/Logs/minicpm5-mlx.log")
plist = home / f"Library/LaunchAgents/{label}.plist"
args = [sys.executable, sys.argv[1], "--model", model, "--host", "0.0.0.0",
        "--port", "8026", "--temp", "0.7", "--top-p", "0.95",
        "--chat-template-args", '{"enable_thinking": false}']
plist.write_bytes(plistlib.dumps(dict(
    Label=label, RunAtLoad=False, ProgramArguments=args,
    EnvironmentVariables={"HF_HUB_OFFLINE": "1"},
    StandardOutPath=log, StandardErrorPath=log,
)))
PY
