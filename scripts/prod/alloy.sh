#!/usr/bin/env bash
# =============================================================================
# Jambu — Production Grafana Alloy installer
# Downloads the Alloy binary from GitHub, copies config, creates systemd.
# Pipeline (pola sanca): /var/log/rumman/*.log (daily files) → Alloy → Loki.
#
# Usage: sudo ./scripts/prod/alloy.sh
# Requires: scripts/prod/loki.sh already installed (Alloy ships logs to Loki).
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-${0}}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

. "$ROOT_DIR/lib/detect.sh"
detect_os

ALLOY_VERSION="1.22.0"
ALLOY_BIN="/usr/local/bin/alloy"
ALLOY_CONF_DIR="/etc/alloy"
ALLOY_DATA_DIR="/var/lib/alloy"
ALLOY_LOG_DIR="/var/log/rumman"
# Loki endpoint Alloy ships logs to (host-local Loki by default)
export LOKI_URL="${LOKI_URL:-http://localhost:3100/loki/api/v1/push}"

echo "=== Installing Grafana Alloy ${ALLOY_VERSION} on $ID ==="

# ---------------------------------------------------------------------------
# Step 1 — Download alloy binary
# ---------------------------------------------------------------------------
echo "[1/5] Downloading Alloy v${ALLOY_VERSION}..."
if command -v alloy &>/dev/null; then
    echo "  alloy already installed: $(alloy --version 2>&1 || true)"
else
    ARCHIVE="alloy-linux-amd64.zip"
    URL="https://github.com/grafana/alloy/releases/download/v${ALLOY_VERSION}/${ARCHIVE}"
    TMPDIR="$(mktemp -d)"
    curl -sSL -o "$TMPDIR/$ARCHIVE" "$URL"
    unzip -o "$TMPDIR/$ARCHIVE" -d "$TMPDIR"
    cp "$TMPDIR/alloy-linux-amd64" "$ALLOY_BIN"
    chmod +x "$ALLOY_BIN"
    rm -rf "$TMPDIR"
    echo "  Installed to $ALLOY_BIN"
fi

# ---------------------------------------------------------------------------
# Step 2 — Deploy config
# ---------------------------------------------------------------------------
echo "[2/5] Deploying Alloy config..."
mkdir -p "$ALLOY_CONF_DIR" "$ALLOY_DATA_DIR" "$ALLOY_LOG_DIR"
cp "$ROOT_DIR/configs/alloy/config.alloy" "$ALLOY_CONF_DIR/config.alloy"
# systemd unit exports LOKI_URL; env() in the config picks it up.

# ---------------------------------------------------------------------------
# Step 3 — Create data directories
# ---------------------------------------------------------------------------
echo "[3/5] Creating data directories..."
chown -R alloy:alloy "$ALLOY_DATA_DIR" 2>/dev/null || chown -R 1000:1000 "$ALLOY_DATA_DIR"
chmod 755 "$ALLOY_LOG_DIR" 2>/dev/null || true

# ---------------------------------------------------------------------------
# Step 4 — Create systemd service
# ---------------------------------------------------------------------------
echo "[4/5] Creating systemd service..."
cat > /etc/systemd/system/alloy.service <<'UNIT'
[Unit]
Description=Grafana Alloy — log files to Loki
Documentation=https://grafana.com/docs/alloy/latest/
After=network-online.target loki.service
Wants=network-online.target

[Service]
Type=simple
User=alloy
Group=alloy
Environment=LOKI_URL=http://localhost:3100/loki/api/v1/push
ExecStart=/usr/local/bin/alloy run --server.http.listen-addr=127.0.0.1:12345 --storage.path=/var/lib/alloy/data /etc/alloy/config.alloy
Restart=always
RestartSec=5
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
UNIT

# Create alloy user if it doesn't exist
id -u alloy &>/dev/null || useradd -r -s /sbin/nologin alloy

# ---------------------------------------------------------------------------
# Step 5 — Start and enable
# ---------------------------------------------------------------------------
echo "[5/5] Starting Alloy service..."
systemctl daemon-reload
systemctl enable alloy
systemctl restart alloy

# Wait and verify
echo "  Waiting for Alloy to be ready..."
for i in $(seq 1 15); do
    if curl -sf http://localhost:12345/-/ready &>/dev/null; then
        echo ""
        echo "=== Alloy installed successfully ==="
        echo "  Logs dir: /var/log/rumman/*.log (daily files: <service>-YYYYMMDD.log)"
        echo "  Sink:     ${LOKI_URL}"
        echo "  Ready:    http://localhost:12345/-/ready"
        echo "  Service:  systemctl status alloy"
        exit 0
    fi
    sleep 2
done

echo "WARNING: Alloy ready endpoint not responding. Check: systemctl status alloy"
