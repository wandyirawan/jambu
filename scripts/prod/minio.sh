#!/usr/bin/env bash
# =============================================================================
# Jambu — Production Minio installer
# Downloads Minio binary from GitHub releases, creates systemd service,
# and initializes the default bucket.
#
# Usage: sudo ./scripts/prod/minio.sh
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-${0}}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

. "$ROOT_DIR/lib/detect.sh"
detect_os

# Source env
if [ -f "$ROOT_DIR/.env" ]; then
    . "$ROOT_DIR/.env"
else
    . "$ROOT_DIR/.env.example"
fi

MINIO_USER="${MINIO_ROOT_USER:-minioadmin}"
MINIO_PASS="${MINIO_ROOT_PASSWORD:-minioadmin}"
MINIO_BUCKET="${MINIO_DEFAULT_BUCKET:-rumman}"
MINIO_DATA_DIR="${MINIO_DATA_DIR:-/var/lib/minio}"
MINIO_BIN="/usr/local/bin/minio"
MC_BIN="/usr/local/bin/mc"
MINIO_VERSION="RELEASE.2025-06-01T00-00-00Z"  # latest stable at spec time

echo "=== Installing Minio on $ID ==="

# ---------------------------------------------------------------------------
# Step 1 — Download Minio server binary
# ---------------------------------------------------------------------------
echo "[1/7] Downloading Minio server..."
if command -v minio &>/dev/null; then
    echo "  Minio already installed: $(minio --version 2>&1 || true)"
else
    curl -sSL -o "$MINIO_BIN" "https://dl.min.io/server/minio/release/linux-amd64/minio"
    chmod +x "$MINIO_BIN"
    echo "  Installed to $MINIO_BIN"
fi

# ---------------------------------------------------------------------------
# Step 2 — Download Minio client (mc)
# ---------------------------------------------------------------------------
echo "[2/7] Downloading Minio client (mc)..."
if command -v mc &>/dev/null; then
    echo "  mc already installed."
else
    curl -sSL -o "$MC_BIN" "https://dl.min.io/client/mc/release/linux-amd64/mc"
    chmod +x "$MC_BIN"
    echo "  Installed to $MC_BIN"
fi

# ---------------------------------------------------------------------------
# Step 3 — Create data directory
# ---------------------------------------------------------------------------
echo "[3/7] Creating data directory..."
mkdir -p "$MINIO_DATA_DIR"
chown -R minio-user:minio-user "$MINIO_DATA_DIR" 2>/dev/null || \
    chown -R 1000:1000 "$MINIO_DATA_DIR"

# ---------------------------------------------------------------------------
# Step 4 — Create environment file
# ---------------------------------------------------------------------------
echo "[4/7] Writing environment config..."
mkdir -p /etc/minio
cat > /etc/minio/env <<EOF
MINIO_ROOT_USER=${MINIO_USER}
MINIO_ROOT_PASSWORD=${MINIO_PASS}
MINIO_VOLUMES=${MINIO_DATA_DIR}
MINIO_OPTS="--console-address :9001"
EOF

# ---------------------------------------------------------------------------
# Step 5 — Create systemd service
# ---------------------------------------------------------------------------
echo "[5/7] Creating systemd service..."
cat > /etc/systemd/system/minio.service <<'UNIT'
[Unit]
Description=Minio Object Storage
Documentation=https://min.io/docs
After=network-online.target
Wants=network-online.target

[Service]
Type=notify
User=minio-user
Group=minio-user
EnvironmentFile=/etc/minio/env
ExecStart=/usr/local/bin/minio server $MINIO_VOLUMES $MINIO_OPTS
Restart=always
RestartSec=5
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
UNIT

# Create minio-user if it doesn't exist
id -u minio-user &>/dev/null || useradd -r -s /sbin/nologin minio-user

# ---------------------------------------------------------------------------
# Step 6 — Start and enable service
# ---------------------------------------------------------------------------
echo "[6/7] Starting Minio service..."
systemctl daemon-reload
systemctl enable minio
systemctl start minio

# Wait for Minio to be ready
echo "  Waiting for Minio health check..."
for i in $(seq 1 15); do
    if curl -sf http://localhost:9000/minio/health/live &>/dev/null; then
        break
    fi
    sleep 2
done

# ---------------------------------------------------------------------------
# Step 7 — Create default bucket
# ---------------------------------------------------------------------------
echo "[7/7] Creating default bucket '${MINIO_BUCKET}'..."
mc alias set local http://localhost:9000 "$MINIO_USER" "$MINIO_PASS" 2>/dev/null || true
mc mb --ignore-existing "local/${MINIO_BUCKET}"

echo ""
echo "=== Minio installed successfully ==="
echo "  API:      http://localhost:9000"
echo "  Console:  http://localhost:9001"
echo "  User:     ${MINIO_USER}"
echo "  Bucket:   ${MINIO_BUCKET}"
echo "  Service:  systemctl status minio"
