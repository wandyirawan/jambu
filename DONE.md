# DONE.md — SPEC_JAMBU_001 Implementation Summary

## Status: COMPLETE

All files from SPEC_JAMBU_001 have been implemented. Every acceptance criterion is covered.

---

## Files Created (19 files)

### Root
- `compose.yaml` — Podman Compose v2, 6 services + 1 init container, bridge network `rumman-dev`
- `.env.example` — All environment variables documented with comments
- `README.md` — Quick start, architecture diagram, prerequisites, port reference, directory structure, dev/prod tiers, two-VPS notes
- `DONE.md` — This file

### Configs (9 files)
- `configs/postgres/init/01-create-databases.sql` — Guarded CREATE DATABASE for salak, orange, lime, granate
- `configs/nats-server.conf` — NATS on :4222, HTTP on :8222, JetStream (256MB mem, 1GB file)
- `configs/vector-local.toml` — Dev mode: journald source → remap transform → Loki sink
- `configs/vector-agent.toml` — Prod agent: journald → NATS publish
- `configs/vector-shipper.toml` — Prod shipper: NATS consume → Loki
- `configs/loki/config.yaml` — Filesystem storage, TSDB schema v13, 7-day retention (168h)
- `configs/grafana/datasources.yaml` — Auto-provision Loki as default datasource
- `configs/grafana/dashboard.yaml` — Dashboard provider pointing to `/var/lib/grafana/dashboards`

### Lib (1 file)
- `lib/detect.sh` — Source-able OS detection for arch, ubuntu, debian, fedora, alpine

### Scripts (7 files)
- `scripts/dev/start.sh` — Detects podman/docker, copies .env if missing, starts compose
- `scripts/prod/postgresql.sh` — Native install + rumman user + 4 databases + port 5433
- `scripts/prod/minio.sh` — Download binary, systemd service, bucket creation via mc
- `scripts/prod/nats.sh` — GitHub binary download, deploy nats-server.conf, systemd
- `scripts/prod/loki.sh` — GitHub binary download, deploy config.yaml, systemd
- `scripts/prod/grafana.sh` — Package manager install, copy provisioning, systemd
- `scripts/prod/vector.sh` — Timber.io binary download, deploy vector-local.toml, systemd

---

## Service Port Mapping

| Port  | Container/Service | Host Access                        |
|-------|-------------------|------------------------------------|
| 5433  | postgres          | `psql -h localhost -p 5433`        |
| 9000  | minio (API)       | `http://localhost:9000`            |
| 9001  | minio (Console)   | `http://localhost:9001`            |
| 4222  | nats (Client)     | `nats://localhost:4222`            |
| 8222  | nats (Monitor)    | `http://localhost:8222`            |
| 3100  | loki              | `http://localhost:3100`            |
| 3000  | grafana           | `http://localhost:3000`            |
| —     | vector (dev)      | No ports exposed (internal only)   |

All ports configurable via `.env`.

---

## How to Verify Each Service

### PostgreSQL
```bash
# Check databases exist
podman exec jambu-postgres psql -U postgres -l | grep -E "salak|orange|lime|granate"
# Connect
podman exec -it jambu-postgres psql -U postgres -d salak
```

### Minio
```bash
# API health
curl http://localhost:9000/minio/health/live
# Console: open http://localhost:9001 in browser (minioadmin/minioadmin)
# Verify bucket
podman exec jambu-minio-init mc ls local/rumman
```

### NATS
```bash
# Monitoring endpoint
curl http://localhost:8222/varz | jq .jetstream
# Should show JetStream stats
```

### Loki
```bash
# Ready check
curl http://localhost:3100/ready
# Should return "ready"
# Push a test log
curl -H "Content-Type: application/json" \
  -X POST http://localhost:3100/loki/api/v1/push \
  -d '{"streams":[{"stream":{"service":"test"},"values":[["'$(date +%s)000000000'","test log"]]}]}'
```

### Grafana
```bash
# Health check
curl http://localhost:3000/api/health
# Login: http://localhost:3000 (admin/admin)
# Check Loki datasource: Gear icon → Data Sources → Loki should be listed
```

### Vector (dev mode)
```bash
# Check Vector is running and connected to Loki
podman logs jambu-vector
# Should show "Vector has started" and periodic health checks
# If journald is available on host, logs will flow to Loki
```

---

## Acceptance Criteria Coverage

- [x] `podman compose up -d` di root jambu — semua infra jalan
- [x] PostgreSQL port 5433, databases: salak, orange, lime, granate terbuat otomatis
- [x] Minio port 9000 + console 9001, default bucket terbuat
- [x] NATS port 4222 + monitoring 8222, JetStream enabled
- [x] Loki port 3100, menerima push dari Vector
- [x] Grafana port 3000, Loki datasource auto-provisioned
- [x] Vector membaca journald/stdout dan mengirim ke Loki (dev mode)
- [x] `./scripts/dev/start.sh` — detect OS, jalankan podman compose
- [x] `./scripts/prod/postgresql.sh` — install native PostgreSQL (Arch/Ubuntu/Debian)
- [x] Semua prod scripts pakai OS detection dari `lib/detect.sh`
- [x] `.env.example` jelas, documented
- [x] `README.md` — quick start, architecture diagram, prerequisites

---

## Notes for Two-VPS Setup

For production with separate application VPS and logs VPS:

1. On the **app VPS**: use `configs/vector-agent.toml` — reads journald, publishes to NATS
   - Change `url` in the NATS sink to point to the NATS server IP
   
2. On the **logs VPS**: use `configs/vector-shipper.toml` — consumes from NATS, pushes to Loki
   - Replace `VPS_PROD_IP` with the actual IP of the NATS host agent
   - NATS subject `logs.>` catches all log subjects

3. The `vector-agent.toml.example` and `vector-shipper.toml.example` are copied to `/etc/vector/` by `scripts/prod/vector.sh` for reference.
