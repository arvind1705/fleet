#!/usr/bin/env bash
# Host-local setup for the mini, called by `bin/fleet apply mini`.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$HOME/.local/bin"

for cmd in kapitsa-start kapitsa-stop kapitsa-status; do
  ln -sfn "$DIR/bin/$cmd" "$HOME/.local/bin/$cmd"
done

echo "==> Kapitsa on-demand commands linked in ~/.local/bin (kapitsa-start, kapitsa-stop, kapitsa-status)"
