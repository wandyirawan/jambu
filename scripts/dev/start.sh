#!/usr/bin/env bash
# =============================================================================
# Jambu — Dev environment starter
# Detects podman/docker, prepares .env, and starts all infra services.
#
# Usage: ./scripts/dev/start.sh
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-${0}}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

# Source OS detection
. "$ROOT_DIR/lib/detect.sh"
detect_os

# Prefer Podman, fall back to Docker
if command -v podman &>/dev/null; then
    COMPOSE_CMD="podman compose"
    echo "Using: podman compose"
elif command -v docker &>/dev/null; then
    COMPOSE_CMD="docker compose"
    echo "Using: docker compose"
else
    echo "ERROR: Neither podman nor docker found."
    echo "Install on this OS ($ID): $PKG_MANAGER podman podman-compose"
    exit 1
fi

cd "$ROOT_DIR"

# Create .env from template if missing
if [ ! -f .env ]; then
    cp .env.example .env
    echo "Created .env from .env.example — edit if needed."
fi

echo ""
echo "============================================"
echo " Starting Rumman infrastructure (dev mode)"
echo "============================================"
$COMPOSE_CMD up -d

echo ""
echo "Infra ready:"
echo "  PostgreSQL :5433  (databases: salak, orange, lime, granate)"
echo "  Garage     :3900  (S3 API, bucket granate-media; admin :3903)"
echo "  NATS       :4222  (monitor :8222, JetStream enabled)"
echo "             streams: RUMMAN_INVENTORY/SALES/FINANCE/CATALOG/PROCUREMENT (rumman.<domain>.* )"
echo "  Loki       :3100  (7-day retention, filesystem backend)"
echo "  Alloy      :12345 (/var/log/rumman/*.log → Loki)"
echo "  Grafana    :3000  (admin/admin, Loki auto-provisioned)"
echo "  Vector     dev    (journald → Loki)"
echo ""
echo "App service env: NATS_URL=nats://localhost:4222  LOKI_URL=http://localhost:3100  S3_ENDPOINT=http://localhost:3900 (S3_REGION=garage, S3_BUCKET=granate-media)"
echo "Run 'lemon dev' to start Rumman services."
