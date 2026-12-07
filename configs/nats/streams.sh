#!/usr/bin/env bash
# =============================================================================
# Jambu — JetStream stream definitions for the Rumman ecosystem
#
# Sourced by BOTH provisioning paths so dev and prod never drift:
#   - compose: one-shot `nats-init` container (natsio/nats-box) after nats is healthy
#   - prod:    scripts/prod/nats-streams.sh (native nats CLI on the host)
#
# Contract: pomace/AGENTS.md §3 (event v0)
#   Subject:  rumman.<domain>.<event>   (lowercase, snake_case event, singular domain)
#   Envelope: { event_id, occurred_at, producer, data }  — never changes shape
#
# One stream per domain, subject filter rumman.<domain>.*:
#   ┌───────────────────┬──────────────────────┬────────────────────────────┐
#   │ Stream            │ Subjects             │ Typical producers          │
#   ├───────────────────┼──────────────────────┼────────────────────────────┤
#   │ RUMMAN_INVENTORY  │ rumman.inventory.*   │ pome, granate              │
#   │ RUMMAN_SALES      │ rumman.sales.*       │ salak, duku                │
#   │ RUMMAN_FINANCE    │ rumman.finance.*     │ lime, salak                │
#   │ RUMMAN_CATALOG    │ rumman.catalog.*     │ granate, pome              │
#   │ RUMMAN_PROCUREMENT│ rumman.procurement.* │ belimbing                  │
#   └───────────────────┴──────────────────────┴────────────────────────────┘
#
# Retention policy (deliberate choices):
#   - storage:      file     — survive restarts; JetStream store is on a volume
#   - retention:    limits   — keep messages until a limit is hit, regardless of
#                              consumer state (a dead consumer must not silently
#                              delete history; replay is possible within the age)
#   - discard:      old      — when a backstop limit is hit, drop OLDEST data
#                              (new events keep flowing; prefer fresh over full)
#   - max_age:      168h (7d)— same horizon as Loki retention; logs and events
#                              age out together
#   - max_msgs:     1M       — backstop against a runaway producer
#   - max_bytes:    256M     — backstop per stream; 5 stream berbagi store
#                              (pantau pemakaian, turunkan kalau menipis)
#   - dupe_window:  2m       — producers set Nats-Msg-Id: <event_id>; duplicates
#                              within the window are deduped at the server
# Tunables via env (set by .env / compose / prod env):
#   NATS_STREAM_MAX_AGE (default 168h)
# =============================================================================
#
# Requires the `nats` CLI (NATS_URL env selects the server, e.g. nats://nats:4222)
# and the following exported tunables. Not meant to be executed directly:
#   sh configs/nats/streams.sh   # would fail — source it instead

NATS_STREAM_MAX_AGE="${NATS_STREAM_MAX_AGE:-168h}"

# provision_rumman_streams — idempotent. Re-running skips existing streams
# (does not mutate limits of existing streams; update manually if policy drifts).
provision_rumman_streams() {
    # stream <name> <subject-filter> <description>
    _jambu_stream() {
        local name="$1" subjects="$2" desc="$3"
        if nats stream info "$name" >/dev/null 2>&1; then
            echo "  stream $name: already provisioned (subjects: $subjects)"
        else
            echo "  stream $name: creating..."
            nats stream add "$name" \
                --subjects "$subjects" \
                --storage file \
                --retention limits \
                --discard old \
                --max-age "$NATS_STREAM_MAX_AGE" \
                --max-msgs 1000000 \
                --max-bytes 256M \
                --max-msg-size 1M \
                --dupe-window 2m \
                --replicas 1 \
                --description "$desc" \
                --defaults \
                --json >/dev/null
            echo "  stream $name: created"
        fi
    }

    echo "Provisioning Rumman JetStream streams (max-age: $NATS_STREAM_MAX_AGE)..."
    _jambu_stream RUMMAN_INVENTORY "rumman.inventory.*" "Rumman inventory domain events"
    _jambu_stream RUMMAN_SALES     "rumman.sales.*"     "Rumman sales domain events"
    _jambu_stream RUMMAN_FINANCE   "rumman.finance.*"   "Rumman finance domain events"
    _jambu_stream RUMMAN_CATALOG   "rumman.catalog.*"   "Rumman catalog domain events"
    _jambu_stream RUMMAN_PROCUREMENT "rumman.procurement.*" "Rumman procurement domain events"

    echo "Streams provisioned:"
    nats stream ls --json 2>/dev/null || nats stream ls
}

# verify_rumman_streams — exit non-zero if any expected stream is missing.
verify_rumman_streams() {
    local rc=0
    for name in RUMMAN_INVENTORY RUMMAN_SALES RUMMAN_FINANCE RUMMAN_CATALOG RUMMAN_PROCUREMENT; do
        if nats stream info "$name" >/dev/null 2>&1; then
            echo "  ok: $name"
        else
            echo "  MISSING: $name" >&2
            rc=1
        fi
    done
    return "$rc"
}
