#!/usr/bin/env bash
# =============================================================================
# Jambu — Production PostgreSQL installer
# Installs PostgreSQL natively, creates rumman user + databases on port 5433.
#
# Usage: sudo ./scripts/prod/postgresql.sh
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-${0}}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

. "$ROOT_DIR/lib/detect.sh"
detect_os

echo "=== Installing PostgreSQL on $ID ==="

# Source .env if available (fall back to .env.example)
if [ -f "$ROOT_DIR/.env" ]; then
    . "$ROOT_DIR/.env"
else
    . "$ROOT_DIR/.env.example"
fi

PG_PORT="${POSTGRES_PORT:-5433}"
PG_USER="${POSTGRES_USER:-postgres}"
PG_PASS="${POSTGRES_PASSWORD:-postgres}"

# ---------------------------------------------------------------------------
# Step 1 — Install package
# ---------------------------------------------------------------------------
echo "[1/6] Installing PostgreSQL package..."
$PKG_UPDATE
case "$ID" in
    arch)
        $PKG_MANAGER postgresql
        ;;
    ubuntu|debian)
        $PKG_MANAGER postgresql postgresql-client
        ;;
    fedora)
        $PKG_MANAGER postgresql-server postgresql
        ;;
    alpine)
        $PKG_MANAGER postgresql postgresql-client
        ;;
esac

# ---------------------------------------------------------------------------
# Step 2 — Init data directory (distro-specific)
# ---------------------------------------------------------------------------
echo "[2/6] Initializing database cluster..."
case "$ID" in
    arch)
        if [ ! -f /var/lib/postgres/data/PG_VERSION ]; then
            su - postgres -c "initdb -D /var/lib/postgres/data"
        else
            echo "  Cluster already initialized, skipping."
        fi
        ;;
    ubuntu|debian)
        # apt install auto-inits; ensure service knows about the cluster
        $SV_MANAGER daemon-reload || true
        ;;
    fedora)
        if [ ! -f /var/lib/pgsql/data/PG_VERSION ]; then
            su - postgres -c "initdb -D /var/lib/pgsql/data"
        else
            echo "  Cluster already initialized, skipping."
        fi
        ;;
    alpine)
        if [ ! -d /var/lib/postgresql/data ]; then
            mkdir -p /var/lib/postgresql/data
            chown postgres:postgres /var/lib/postgresql/data
            su - postgres -c "initdb -D /var/lib/postgresql/data"
        fi
        ;;
esac

# ---------------------------------------------------------------------------
# Step 3 — Configure listen_address + port
# ---------------------------------------------------------------------------
echo "[3/6] Configuring PostgreSQL (port ${PG_PORT})..."

# Find postgresql.conf
PG_CONF=""
for candidate in \
    /var/lib/postgres/data/postgresql.conf \
    /etc/postgresql/*/main/postgresql.conf \
    /var/lib/pgsql/data/postgresql.conf \
    /var/lib/postgresql/*/data/postgresql.conf \
    /var/lib/postgresql/data/postgresql.conf; do
    [ -f "$candidate" ] && { PG_CONF="$candidate"; break; }
done

if [ -z "$PG_CONF" ]; then
    echo "WARNING: Could not find postgresql.conf. Skipping config tweaks."
else
    # Set listen_addresses
    if grep -q "^listen_addresses" "$PG_CONF"; then
        sed -i "s/^listen_addresses.*/listen_addresses = 'localhost'/" "$PG_CONF"
    else
        echo "listen_addresses = 'localhost'" >> "$PG_CONF"
    fi
    # Set port
    if grep -q "^port" "$PG_CONF"; then
        sed -i "s/^port.*/port = ${PG_PORT}/" "$PG_CONF"
    else
        echo "port = ${PG_PORT}" >> "$PG_CONF"
    fi
    echo "  Updated $PG_CONF"
fi

# ---------------------------------------------------------------------------
# Step 4 — Start + enable service
# ---------------------------------------------------------------------------
echo "[4/6] Starting PostgreSQL service..."
case "$ID" in
    alpine)
        rc-update add postgresql default
        rc-service postgresql start
        ;;
    *)
        $SV_MANAGER enable postgresql
        $SV_MANAGER start postgresql
        ;;
esac

# ---------------------------------------------------------------------------
# Step 5 — Create rumman user and databases
# ---------------------------------------------------------------------------
echo "[5/6] Creating rumman user and databases..."

# Wait for PostgreSQL to be ready
for i in $(seq 1 15); do
    if su - postgres -c "psql -p ${PG_PORT} -c 'SELECT 1'" &>/dev/null; then
        break
    fi
    echo "  Waiting for PostgreSQL... ($i/15)"
    sleep 2
done

su - postgres -c "psql -p ${PG_PORT}" <<SQL
DO \$\$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'rumman') THEN
        CREATE USER rumman WITH PASSWORD '${PG_PASS}' CREATEDB;
    END IF;
END
\$\$;

SELECT 'CREATE DATABASE salak   OWNER rumman' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'salak')\gexec
SELECT 'CREATE DATABASE orange  OWNER rumman' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'orange')\gexec
SELECT 'CREATE DATABASE lime    OWNER rumman' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'lime')\gexec
SELECT 'CREATE DATABASE granate OWNER rumman' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'granate')\gexec
SQL

echo "  User 'rumman' and databases ready."

# ---------------------------------------------------------------------------
# Step 6 — Verify
# ---------------------------------------------------------------------------
echo "[6/6] Verifying installation..."
su - postgres -c "psql -p ${PG_PORT} -l" | grep -E "salak|orange|lime|granate" || {
    echo "ERROR: Databases not found!"
    exit 1
}
echo ""
echo "=== PostgreSQL installed successfully ==="
echo "  Port:      ${PG_PORT}"
echo "  User:      rumman"
echo "  Databases: salak, orange, lime, granate"
echo "  Service:   $SV_MANAGER status postgresql"
