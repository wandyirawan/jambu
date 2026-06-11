#!/usr/bin/env bash
# =============================================================================
# Jambu — Production Loki installer
# Downloads Loki binary from GitHub, copies config, creates systemd service.
#
# Usage: sudo ./scripts/prod/loki.sh
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-${0}}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

. "$ROOT_DIR/lib/detect.sh"
detect_os

LOKI_VERSION="3.4.3"
LOKI_BIN="/usr/local/bin/loki"
LOKI_CONF_DIR="/etc/loki"
LOKI_DATA_DIR="/var/lib/loki"

echo "=== Installing Loki ${LOKI_VERSION} on $ID ==="

# ---------------------------------------------------------------------------
# Step 1 — Download Loki binary
# ---------------------------------------------------------------------------
echo "[1/5] Downloading Loki v${LOKI_VERSION}..."
if command -v loki &>/dev/null; then
    echo "  loki already installed."
else
    ARCHIVE="loki-linux-amd64.zip"
    URL="https://github.com/grafana/loki/releases/download/v${LOKI_VERSION}/${ARCHIVE}"
    TMPDIR="$(mktemp -d)"
    curl -sSL -o "$TMPDIR/$ARCHIVE" "$URL"
    unzip -o "$TMPDIR/$ARCHIVE" -d "$TMPDIR"
    cp "$TMPDIR/loki-linux-amd64" "$LOKI_BIN"
    chmod +x "$LOKI_BIN"
    rm -rf "$TMPDIR"
    echo "  Installed to $LOKI_BIN"

    # logcli is also useful
    if [ -f "$TMPDIR/logcli-linux-amd64" ] 2>/dev/null; then
        cp "$TMPDIR/logcli-linux-amd64" /usr/local/bin/logcli
        chmod +x /usr/local/bin/logcli
    fi
fi

# ---------------------------------------------------------------------------
# Step 2 — Deploy config
# ---------------------------------------------------------------------------
echo "[2/5] Deploying Loki config..."
mkdir -p "$LOKI_CONF_DIR"
cp "$ROOT_DIR/configs/loki/config.yaml" "$LOKI_CONF_DIR/config.yaml"

# ---------------------------------------------------------------------------
# Step 3 — Create data directories
# ---------------------------------------------------------------------------
echo "[3/5] Creating data directories..."
mkdir -p "$LOKI_DATA_DIR"/{tsdb-index,tsdb-cache,chunks,compactor}
chown -R loki:loki "$LOKI_DATA_DIR" 2>/dev/null || chown -R 1000:1000 "$LOKI_DATA_DIR"

# ---------------------------------------------------------------------------
# Step 4 — Create systemd service
# ---------------------------------------------------------------------------
echo "[4/5] Creating systemd service..."
cat > /etc/systemd/system/loki.service <<'UNIT'
[Unit]
Description=Loki Log Aggregation
Documentation=https://grafana.com/docs/loki/latest/
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=loki
Group=loki
ExecStart=/usr/local/bin/loki -config.file=/etc/loki/config.yaml
Restart=always
RestartSec=5
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
UNIT

# Create loki user if it doesn't exist
id -u loki &>/dev/null || useradd -r -s /sbin/nologin loki

# ---------------------------------------------------------------------------
# Step 5 — Start and enable
# ---------------------------------------------------------------------------
echo "[5/5] Starting Loki service..."
systemctl daemon-reload
systemctl enable loki
systemctl start loki

# Wait and verify
echo "  Waiting for Loki to be ready..."
for i in $(seq 1 15); do
    if curl -sf http://localhost:3100/ready &>/dev/null; then
        echo ""
        echo "=== Loki installed successfully ==="
        echo "  API:      http://localhost:3100"
        echo "  Ready:    http://localhost:3100/ready"
        echo "  Service:  systemctl status loki"
        exit 0
    fi
    sleep 2
done

echo "WARNING: Loki ready endpoint not responding. Check: systemctl status loki"
