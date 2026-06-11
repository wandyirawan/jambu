#!/usr/bin/env bash
# =============================================================================
# Jambu — Production Vector installer
# Downloads Vector binary from Timber.io, copies config, creates systemd.
#
# Usage: sudo ./scripts/prod/vector.sh
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-${0}}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

. "$ROOT_DIR/lib/detect.sh"
detect_os

VECTOR_VERSION="0.48.0"
VECTOR_BIN="/usr/bin/vector"
VECTOR_CONF_DIR="/etc/vector"
VECTOR_DATA_DIR="/var/lib/vector"

echo "=== Installing Vector ${VECTOR_VERSION} on $ID ==="

# ---------------------------------------------------------------------------
# Step 1 — Download Vector binary
# ---------------------------------------------------------------------------
echo "[1/5] Downloading Vector v${VECTOR_VERSION}..."

if command -v vector &>/dev/null; then
    echo "  Vector already installed: $(vector --version 2>&1 || true)"
else
    # Use Timber's install script (official method)
    curl --proto '=https' --tlsv1.2 -sSf https://sh.vector.dev | bash -s -- -y \
        --version "${VECTOR_VERSION}" 2>/dev/null || {
        # Fallback: manual download
        DEB="vector_${VECTOR_VERSION}-1_amd64.deb"
        URL="https://packages.timber.io/vector/${VECTOR_VERSION}/${DEB}"
        TMPDIR="$(mktemp -d)"
        curl -sSL -o "$TMPDIR/$DEB" "$URL"
        case "$ID" in
            arch)
                # Extract from .deb manually
                mkdir -p "$TMPDIR/extracted"
                bsdtar -xf "$TMPDIR/$DEB" -C "$TMPDIR/extracted" 2>/dev/null || \
                    ar x "$TMPDIR/$DEB" && tar -xf data.tar.xz -C /
                ;;
            ubuntu|debian)
                dpkg -i "$TMPDIR/$DEB" || apt-get install -f -y
                ;;
            *)
                ar x "$TMPDIR/$DEB"
                tar -xf data.tar.xz -C /
                ;;
        esac
        rm -rf "$TMPDIR"
    }
    echo "  Installed."
fi

# ---------------------------------------------------------------------------
# Step 2 — Deploy config
# ---------------------------------------------------------------------------
echo "[2/5] Deploying Vector config..."
mkdir -p "$VECTOR_CONF_DIR"

# For single-node production, use vector-local.toml (journald → Loki directly).
# For multi-VPS, replace with vector-agent.toml or vector-shipper.toml.
cp "$ROOT_DIR/configs/vector-local.toml" "$VECTOR_CONF_DIR/vector.toml"

# Also copy agent/shipper configs for reference
cp "$ROOT_DIR/configs/vector-agent.toml" "$VECTOR_CONF_DIR/vector-agent.toml.example"
cp "$ROOT_DIR/configs/vector-shipper.toml" "$VECTOR_CONF_DIR/vector-shipper.toml.example"

# ---------------------------------------------------------------------------
# Step 3 — Create data directory
# ---------------------------------------------------------------------------
echo "[3/5] Creating data directory..."
mkdir -p "$VECTOR_DATA_DIR"
chown -R vector:vector "$VECTOR_DATA_DIR" 2>/dev/null || chown -R 1000:1000 "$VECTOR_DATA_DIR"

# ---------------------------------------------------------------------------
# Step 4 — Create systemd service
# ---------------------------------------------------------------------------
echo "[4/5] Creating systemd service..."
cat > /etc/systemd/system/vector.service <<'UNIT'
[Unit]
Description=Vector Log Pipeline
Documentation=https://vector.dev/docs/
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=vector
Group=vector
ExecStart=/usr/bin/vector -c /etc/vector/vector.toml
Restart=always
RestartSec=5
LimitNOFILE=65536
Environment=VECTOR_REQUIRE_HEALTHY=true

[Install]
WantedBy=multi-user.target
UNIT

# Create vector user if it doesn't exist
id -u vector &>/dev/null || useradd -r -s /sbin/nologin vector

# ---------------------------------------------------------------------------
# Step 5 — Start and enable
# ---------------------------------------------------------------------------
echo "[5/5] Starting Vector service..."
systemctl daemon-reload
systemctl enable vector
systemctl start vector

sleep 2
echo ""
if systemctl is-active --quiet vector; then
    echo "=== Vector installed successfully ==="
    echo "  Config:   /etc/vector/vector.toml"
    echo "  Service:  systemctl status vector"
    echo "  Logs:     journalctl -u vector -f"
else
    echo "=== Vector installed, but service failed to start ==="
    echo "Check: systemctl status vector"
    echo "Note:  journald source requires systemd-journald on host."
fi
