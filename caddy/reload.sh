#!/usr/bin/env bash
# Validate and hot-reload Caddy with zero downtime.
#
# Usage:
#   ./reload.sh           # validates and reloads
#   ./reload.sh --check   # validates only (no reload)
#
# Exits non-zero if validation fails so you don't push a broken config.

set -euo pipefail

CADDY_BIN="/usr/local/opt/caddy/bin/caddy"
CADDYFILE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/Caddyfile"

# Match the env vars Homebrew uses for the service so PKI/data paths align.
export XDG_DATA_HOME="/usr/local/var/lib"
export HOME_BACKUP="${HOME}"
export HOME="/usr/local/var/lib"

echo "==> Validating $CADDYFILE"
"$CADDY_BIN" validate --config "$CADDYFILE" --adapter caddyfile

if [[ "${1:-}" == "--check" ]]; then
    echo "==> Valid. (--check, skipping reload)"
    exit 0
fi

echo "==> Reloading Caddy via admin API"
# `caddy reload` talks to the running instance on localhost:2019 — zero downtime.
"$CADDY_BIN" reload --config "$CADDYFILE" --adapter caddyfile

export HOME="${HOME_BACKUP}"
echo "==> Done. Active sites:"
ls -1 "$(dirname "$CADDYFILE")/sites/" | sed 's/^/    - /'
