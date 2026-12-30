#!/usr/bin/env bash
# Writes deploy/.env with fresh random secrets. Refuses to overwrite an existing file, because
# a new ACTIVE_RECORD_ENCRYPTION key would make stored endpoint secrets unreadable.
# Usage: RELAY_HOST=relay.example.duckdns.org ./generate-env.sh
set -euo pipefail
cd "$(dirname "$0")"

[[ -e .env ]] && { echo "deploy/.env already exists; not touching it."; exit 1; }
: "${RELAY_HOST:?set RELAY_HOST, e.g. RELAY_HOST=relay.example.duckdns.org ./generate-env.sh}"

hex() { openssl rand -hex "$1"; }
umask 077
cat > .env <<ENV
RELAY_HOST=$RELAY_HOST
RELAY_ADMIN_USER=${RELAY_ADMIN_USER:-admin}
RELAY_ADMIN_PASSWORD=$(hex 16)
POSTGRES_PASSWORD=$(hex 24)
SECRET_KEY_BASE=$(hex 64)
ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY=$(hex 16)
ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY=$(hex 16)
ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT=$(hex 16)
METRICS_TOKEN=$(hex 32)
GRAFANA_ADMIN_PASSWORD=$(hex 16)
ENV
echo "Wrote deploy/.env (mode 600). Dashboard login: user ${RELAY_ADMIN_USER:-admin}, password in deploy/.env."
echo "Back it up: losing the encryption keys makes stored endpoint secrets unreadable."
