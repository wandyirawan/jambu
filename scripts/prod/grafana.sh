#!/usr/bin/env bash
# =============================================================================
# Jambu — Production Grafana installer
# Installs Grafana via package manager, copies provisioning configs,
# starts and enables the service.
#
# Usage: sudo ./scripts/prod/grafana.sh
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

GF_USER="${GRAFANA_ADMIN_USER:-admin}"
GF_PASS="${GRAFANA_ADMIN_PASSWORD:-admin}"

echo "=== Installing Grafana on $ID ==="

# ---------------------------------------------------------------------------
# Step 1 — Install package
# ---------------------------------------------------------------------------
echo "[1/5] Installing Grafana package..."
case "$ID" in
    arch)
        $PKG_UPDATE
        $PKG_MANAGER grafana
        ;;
    ubuntu|debian)
        $PKG_UPDATE
        # Add Grafana APT repo
        apt-get install -y software-properties-common wget 2>/dev/null || true
        mkdir -p /etc/apt/keyrings
        wget -q -O /etc/apt/keyrings/grafana.gpg https://apt.grafana.com/gpg.key 2>/dev/null || true
        echo "deb [signed-by=/etc/apt/keyrings/grafana.gpg] https://apt.grafana.com stable main" \
            > /etc/apt/sources.list.d/grafana.list 2>/dev/null || true
        apt-get update
        $PKG_MANAGER grafana
        ;;
    fedora)
        $PKG_UPDATE
        # Add Grafana YUM repo
        cat > /etc/yum.repos.d/grafana.repo <<'REPO'
[grafana]
name=grafana
baseurl=https://rpm.grafana.com
repo_gpgcheck=1
enabled=1
gpgcheck=1
gpgkey=https://rpm.grafana.com/gpg.key
REPO
        $PKG_MANAGER grafana
        ;;
    *)
        echo "ERROR: Grafana package install not supported for $ID"
        echo "  Download from: https://grafana.com/grafana/download"
        exit 1
        ;;
esac

# ---------------------------------------------------------------------------
# Step 2 — Deploy provisioning configs
# ---------------------------------------------------------------------------
echo "[2/5] Deploying Grafana provisioning configs..."
mkdir -p /etc/grafana/provisioning/datasources
mkdir -p /etc/grafana/provisioning/dashboards
mkdir -p /var/lib/grafana/dashboards

cp "$ROOT_DIR/configs/grafana/datasources.yaml" \
   /etc/grafana/provisioning/datasources/datasources.yaml
cp "$ROOT_DIR/configs/grafana/dashboard.yaml" \
   /etc/grafana/provisioning/dashboards/dashboard.yaml

chown -R grafana:grafana /etc/grafana/provisioning 2>/dev/null || true

# ---------------------------------------------------------------------------
# Step 3 — Configure admin credentials
# ---------------------------------------------------------------------------
echo "[3/5] Configuring Grafana admin credentials..."
GF_CONF="/etc/grafana/grafana.ini"
if [ -f "$GF_CONF" ]; then
    # Set admin user/password via grafana-cli or grafana.ini
    grafana-cli admin reset-admin-password "$GF_PASS" 2>/dev/null || true
fi

# Also set via environment override
mkdir -p /etc/default
cat > /etc/default/grafana-server <<EOF
GF_SECURITY_ADMIN_USER=${GF_USER}
GF_SECURITY_ADMIN_PASSWORD=${GF_PASS}
GF_AUTH_ANONYMOUS_ENABLED=false
EOF

# ---------------------------------------------------------------------------
# Step 4 — Start and enable
# ---------------------------------------------------------------------------
echo "[4/5] Starting Grafana service..."
case "$ID" in
    alpine)
        rc-update add grafana default
        rc-service grafana start
        ;;
    *)
        systemctl daemon-reload
        systemctl enable grafana-server
        systemctl start grafana-server
        ;;
esac

# ---------------------------------------------------------------------------
# Step 5 — Verify
# ---------------------------------------------------------------------------
echo "[5/5] Verifying Grafana..."
for i in $(seq 1 15); do
    if curl -sf http://localhost:3000/api/health &>/dev/null; then
        echo ""
        echo "=== Grafana installed successfully ==="
        echo "  URL:      http://localhost:3000"
        echo "  User:     ${GF_USER}"
        echo "  Password: ${GF_PASS}"
        echo "  Service:  systemctl status grafana-server"
        exit 0
    fi
    sleep 2
done

echo "WARNING: Grafana health check not responding. Check service status."
