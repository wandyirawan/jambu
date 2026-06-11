#!/usr/bin/env bash
# =============================================================================
# Jambu — Production NATS installer
# Downloads nats-server binary from GitHub, configures, and creates systemd.
# NOTE: NATS is not in official Arch/Ubuntu repos — always use binary download.
#
# Usage: sudo ./scripts/prod/nats.sh
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-${0}}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

. "$ROOT_DIR/lib/detect.sh"
detect_os

NATS_VERSION="2.10.27"
NATS_BIN="/usr/local/bin/nats-server"
NATS_CONF_DIR="/etc/nats"
NATS_DATA_DIR="/var/lib/nats/jetstream"

echo "=== Installing NATS ${NATS_VERSION} on $ID ==="

# ---------------------------------------------------------------------------
# Step 1 — Download nats-server binary
# ---------------------------------------------------------------------------
echo "[1/5] Downloading nats-server v${NATS_VERSION}..."
if command -v nats-server &>/dev/null; then
    echo "  nats-server already installed: $(nats-server --version 2>&1 || true)"
else
    ARCHIVE="nats-server-v${NATS_VERSION}-linux-amd64.tar.gz"
    URL="https://github.com/nats-io/nats-server/releases/download/v${NATS_VERSION}/${ARCHIVE}"
    TMPDIR="$(mktemp -d)"
    curl -sSL -o "$TMPDIR/$ARCHIVE" "$URL"
    tar -xzf "$TMPDIR/$ARCHIVE" -C "$TMPDIR"
    cp "$TMPDIR/nats-server-v${NATS_VERSION}-linux-amd64/nats-server" "$NATS_BIN"
    chmod +x "$NATS_BIN"
    rm -rf "$TMPDIR"
    echo "  Installed to $NATS_BIN"
fi

# ---------------------------------------------------------------------------
# Step 2 — Deploy config
# ---------------------------------------------------------------------------
echo "[2/5] Deploying NATS config..."
mkdir -p "$NATS_CONF_DIR"
cp "$ROOT_DIR/configs/nats-server.conf" "$NATS_CONF_DIR/nats-server.conf"

# ---------------------------------------------------------------------------
# Step 3 — Create data directory
# ---------------------------------------------------------------------------
echo "[3/5] Creating data directory..."
mkdir -p "$NATS_DATA_DIR"
chown -R nats:nats "$NATS_DATA_DIR" 2>/dev/null || {
    chown -R 1000:1000 "$NATS_DATA_DIR"
}

# ---------------------------------------------------------------------------
# Step 4 — Create systemd service
# ---------------------------------------------------------------------------
echo "[4/5] Creating systemd service..."
cat > /etc/systemd/system/nats.service <<'UNIT'
[Unit]
Description=NATS Messaging Server
Documentation=https://docs.nats.io
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=nats
Group=nats
ExecStart=/usr/local/bin/nats-server -c /etc/nats/nats-server.conf
Restart=always
RestartSec=5
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
UNIT

# Create nats user if it doesn't exist
id -u nats &>/dev/null || useradd -r -s /sbin/nologin nats

# ---------------------------------------------------------------------------
# Step 5 — Start and enable
# ---------------------------------------------------------------------------
echo "[5/5] Starting NATS service..."
systemctl daemon-reload
systemctl enable nats
systemctl start nats

# Verify
sleep 2
if curl -sf http://localhost:8222/varz &>/dev/null; then
    echo ""
    echo "=== NATS installed successfully ==="
    echo "  Client:   nats://localhost:4222"
    echo "  Monitor:  http://localhost:8222"
    echo "  Service:  systemctl status nats"
else
    echo "WARNING: NATS monitoring endpoint not responding yet. Check: systemctl status nats"
fi
