#!/usr/bin/env bash
# Generate this host's Langfuse credentials on first install.
set -euo pipefail

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
env_file="$dir/.env"
[[ ! -e "$env_file" && ! -L "$env_file" ]] || exit 0

umask 077
tmp="$(mktemp "$dir/.env.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

write_secret() {
  local value
  value="$(openssl rand -hex 32)"
  printf '%s=%s%s\n' "$1" "${2:-}" "$value"
}

{
  printf 'LANGFUSE_URL=%s\n' "${LANGFUSE_URL:-https://dev-linux.tail6f092f.ts.net:8443}"
  printf 'LANGFUSE_MEDIA_URL=%s\n' "${LANGFUSE_MEDIA_URL:-https://dev-linux.tail6f092f.ts.net:10000}"
  printf 'LANGFUSE_INIT_USER_EMAIL=%s\n' "${LANGFUSE_INIT_USER_EMAIL:-admin@example.test}"
  for key in POSTGRES_PASSWORD SALT ENCRYPTION_KEY NEXTAUTH_SECRET CLICKHOUSE_PASSWORD \
      REDIS_AUTH MINIO_ROOT_PASSWORD LANGFUSE_INIT_USER_PASSWORD; do
    write_secret "$key"
  done
  write_secret LANGFUSE_INIT_PROJECT_PUBLIC_KEY pk-lf-
  write_secret LANGFUSE_INIT_PROJECT_SECRET_KEY sk-lf-
} > "$tmp"

# Publish the complete file atomically, without replacing another install.
ln "$tmp" "$env_file"
