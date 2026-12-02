#!/usr/bin/env bash
# =============================================================================
# Jambu — Production JetStream stream provisioner
# Downloads the nats CLI from GitHub and provisions the 4 Rumman domain
# streams on the local nats-server (installed by scripts/prod/nats.sh).
# Stream definitions live in configs/nats/streams.sh — single source of truth.
#
# Usage: sudo ./scripts/prod/nats-streams.sh
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-${0}}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

. "$ROOT_DIR/lib/detect.sh"
detect_os

NATSCLI_VERSION="0.5.2"
NATSCLI_BIN="/usr/local/bin/nats"
NATS_URL="${NATS_URL:-nats://localhost:4222}"
export NATS_URL

echo "=== Provisioning Rumman JetStream streams on $ID (NATS_URL=$NATS_URL) ==="

# ---------------------------------------------------------------------------
# Step 0 — Guard: nats-server must be reachable
# ---------------------------------------------------------------------------
echo "[0/4] Checking nats-server monitoring endpoint..."
for i in $(seq 1 10); do
    if curl -sf "http://localhost:8222/healthz?js-enabled-only=true" &>/dev/null; then
        echo "  nats-server healthy (JetStream enabled)"
        break
    fi
    [ "$i" -lt 10 ] || { echo "ERROR: nats-server not healthy. Run scripts/prod/nats.sh first."; exit 1; }
    sleep 2
done

# ---------------------------------------------------------------------------
# Step 1 — Download nats CLI
# ---------------------------------------------------------------------------
echo "[1/4] Downloading nats CLI v${NATSCLI_VERSION}..."
if command -v nats &>/dev/null; then
    echo "  nats already installed: $(nats --version 2>&1 || true)"
else
    ARCHIVE="nats-${NATSCLI_VERSION}-linux-amd64.zip"
    URL="https://github.com/nats-io/natscli/releases/download/v${NATSCLI_VERSION}/${ARCHIVE}"
    TMPDIR="$(mktemp -d)"
    curl -sSL -o "$TMPDIR/$ARCHIVE" "$URL"
    unzip -o "$TMPDIR/$ARCHIVE" -d "$TMPDIR"
    cp "$TMPDIR/nats-${NATSCLI_VERSION}-linux-amd64/nats" "$NATSCLI_BIN"
    chmod +x "$NATSCLI_BIN"
    rm -rf "$TMPDIR"
    echo "  Installed to $NATSCLI_BIN"
fi

# ---------------------------------------------------------------------------
# Step 2 — Provision streams (shared definitions, idempotent)
# ---------------------------------------------------------------------------
echo "[2/4] Provisioning domain streams..."
. "$ROOT_DIR/configs/nats/streams.sh"
provision_rumman_streams

# ---------------------------------------------------------------------------
# Step 3 — Verify
# ---------------------------------------------------------------------------
echo "[3/4] Verifying streams..."
verify_rumman_streams

# ---------------------------------------------------------------------------
# Step 4 — Summary
# ---------------------------------------------------------------------------
echo "[4/4] Done."
echo ""
echo "=== Rumman JetStream streams ready ==="
echo "  Subjects per stream: see configs/nats/streams.sh"
echo "  Inspect:             nats stream ls (on the host)"
echo "  Monitoring:          http://localhost:8222/jsz"
