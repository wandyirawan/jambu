# DONE.md — Jambu Implementation Status

> Refreshed **2026-12-11** on branch `infra/procurement-stream`.
> Supersedes the SPEC_JAMBU_001 completion note, which still described Minio +
> Vector. Source of truth: `compose.yaml`, `configs/`, `AGENTS.md`.

**Dev tier: COMPLETE** — 33 tracked files, 9 active compose services.
**Prod tier: PARTIAL** — 8 native scripts in `scripts/prod/`; Garage and Caddy
have no prod script yet (tracked as ROADMAP I1-3b, separate ticket).

---

## Repo inventory (33 tracked files)

### Root (8)
- `compose.yaml` — Podman Compose v2, 9 active services + 2 one-shot init containers, bridge network `rumman-dev`
- `.env.example` — All environment variables documented (Postgres, Garage, NATS, Loki, Alloy, Grafana, Caddy)
- `.env` — Local dev values (gitignored in normal use; present in this checkout)
- `README.md` — Quick start, architecture, Garage/NATS/Loki contracts, reverse proxy route map, dev/prod tiers
- `AGENTS.md` — Infra contract for Rumman services (event bus, logs, S3, proxy, ports)
- `SPEC_JAMBU_001.md` — Original spec (historical; status now lives here)
- `DONE.md` — This file
- `LICENSE`

### Configs (15)
- `configs/postgres/init/01-create-databases.sql` — Guarded CREATE DATABASE for salak, orange, lime, granate
- `configs/nats-server.conf` — NATS on :4222, HTTP on :8222, JetStream (256MB mem, 1GB file)
- `configs/nats/streams.sh` — 5 JetStream domain streams, shared by compose `nats-init` and prod (idempotent)
- `configs/garage/garage.toml` — Single-node Garage (S3 :3900, admin :3903, `replication_factor = 1`)
- `configs/garage/provision.sh` — Layout assign/apply + bucket + key import (dev+prod, idempotent)
- `configs/alloy/config.alloy` — `/var/log/rumman/*.log` → Loki, label `service` from filename
- `configs/alloy/healthcheck.sh` — `/-/ready` probe without curl/wget (bash `/dev/tcp`)
- `configs/caddy/Caddyfile` — Subdomain routing (`*.localhost` → service:port), internal TLS
- `configs/caddy/healthcheck.sh` — `caddy validate` + admin API probe on `127.0.0.1:2019`
- `configs/loki/config.yaml` — Filesystem storage, TSDB schema v13, 7-day retention (168h)
- `configs/grafana/datasources.yaml` — Auto-provision Loki as default datasource
- `configs/grafana/dashboard.yaml` — Dashboard provider pointing to `/var/lib/grafana/dashboards`
- `configs/vector-local.toml` — Legacy dev pipeline (journald → Loki); Vector service disabled
- `configs/vector-agent.toml` — Legacy prod agent (journald → NATS)
- `configs/vector-shipper.toml` — Legacy prod shipper (NATS → Loki)

### Lib (1)
- `lib/detect.sh` — Source-able OS detection: arch, ubuntu, debian, fedora, alpine

### Scripts (9)
- `scripts/dev/start.sh` — Detects podman/docker, copies `.env` if missing, starts compose
- `scripts/prod/postgresql.sh` — Native install + `rumman` user + 4 databases + port 5433
- `scripts/prod/nats.sh` — GitHub binary download, deploy `nats-server.conf`, systemd
- `scripts/prod/nats-streams.sh` — Provisions the 5 domain streams via nats CLI (idempotent)
- `scripts/prod/loki.sh` — GitHub binary download, deploy `config.yaml`, systemd
- `scripts/prod/grafana.sh` — Package manager install, copy provisioning, systemd
- `scripts/prod/alloy.sh` — GitHub binary download, deploy `config.alloy`, systemd
- `scripts/prod/minio.sh` — **Legacy** Minio prod installer (dev uses Garage; no `garage.sh` yet)
- `scripts/prod/vector.sh` — **Legacy** Vector prod installer (dev pipeline is Alloy now)

---

## Compose services (9 active)

| Service      | Image                            | Host port(s)      | Purpose |
|--------------|----------------------------------|-------------------|---------|
| `postgres`   | `postgres:17-alpine`             | 5433              | Primary datastore; 4 DB auto-created |
| `garage`     | `dxflrs/garage:v2.6.0`           | 3900, 3903        | S3-compatible object storage, single node |
| `garage-init`| `curlimages/curl:8.23.0`         | —                 | One-shot: layout + bucket `granate-media` + key import |
| `nats`       | `nats:2.10-alpine`               | 4222, 8222        | Event bus, JetStream enabled |
| `nats-init`  | `natsio/nats-box`                | —                 | One-shot: provisions 5 domain streams |
| `loki`       | `grafana/loki:3.4`               | 3100              | Log aggregation, 7-day retention |
| `alloy`      | `grafana/alloy:v1.22.0`          | 12345             | Log pipeline `file → Loki` (pola sanca) |
| `grafana`    | `grafana/grafana:11.6`           | 3000              | Dashboards, Loki datasource auto-provisioned |
| `caddy`      | `caddy:2.11.9-alpine`            | 80, 443           | Reverse proxy, subdomain routing + TLS |

`vector` is **commented out** in `compose.yaml` — the `timberio/vector` image is
not accessible from this network. Alloy replaced it as the log pipeline; its
config files stay in `configs/` for reference.

### JetStream streams (5)

| Stream               | Subjects                | Producer(s) |
|----------------------|-------------------------|-------------|
| `RUMMAN_INVENTORY`   | `rumman.inventory.*`    | pome, granate |
| `RUMMAN_SALES`       | `rumman.sales.*`        | salak, duku |
| `RUMMAN_FINANCE`     | `rumman.finance.*`      | lime, salak |
| `RUMMAN_CATALOG`     | `rumman.catalog.*`      | granate, pome |
| `RUMMAN_PROCUREMENT` | `rumman.procurement.*`  | belimbing |

Policy: `limits` retention, `discard old`, file storage, max age 168h,
backstop 1M msgs / 256MB per stream. Definitions live only in
`configs/nats/streams.sh`.

---

## Port mapping (host)

| Port  | Service       | Purpose |
|-------|---------------|---------|
| 5433  | PostgreSQL    | Client connections |
| 3900  | Garage        | S3 API |
| 3903  | Garage        | Admin API (`/health` no token, `/v2/*` Bearer) |
| 4222  | NATS          | Client connections |
| 8222  | NATS          | HTTP monitoring (`/healthz`) |
| 3100  | Loki          | Push + query (`/ready`) |
| 12345 | Alloy         | Internal HTTP (`/-/ready`) |
| 3000  | Grafana       | Dashboard UI |
| 80    | Caddy         | HTTP entry (redirect → HTTPS) |
| 443   | Caddy         | HTTPS entry (subdomain routing) |
| 2019  | Caddy         | Admin API — internal only (healthcheck probe) |

All host ports are configurable via `.env`.

---

## How to verify each service

### PostgreSQL
```bash
podman exec jambu-postgres psql -U postgres -l | grep -E "salak|orange|lime|granate"
podman exec -it jambu-postgres psql -U postgres -d salak
```

### Garage (S3)
```bash
curl -s http://localhost:3903/health              # 200 OK
podman exec jambu-garage /garage status           # single-node layout applied
podman exec jambu-garage /garage bucket list      # granate-media
podman logs jambu-garage-init                     # ends with "Garage single-node layout + bucket + key ready"
```
Any S3 client works against `http://localhost:3900`, region `garage`.

### NATS
```bash
curl -s http://localhost:8222/varz | jq .jetstream
podman logs jambu-nats-init                       # ends with "Rumman JetStream streams ready"
```

### Loki
```bash
curl http://localhost:3100/ready                  # ready
curl -H "Content-Type: application/json" \
  -X POST http://localhost:3100/loki/api/v1/push \
  -d '{"streams":[{"stream":{"service":"test"},"values":[["'$(date +%s)000000000'","test log"]]}]}'
```

### Alloy
```bash
curl http://localhost:12345/-/ready               # Alloy is ready.
podman logs jambu-alloy                           # tails /var/log/rumman, ships to loki:3100
```

### Grafana
```bash
curl http://localhost:3000/api/health             # {"database":"ok",...}
# Login: http://localhost:3000 (admin/admin, override via .env)
# Gear → Data Sources → Loki provisioned as default
```

### Caddy
```bash
curl -s -o /dev/null -w '%{http_code}\n' http://grafana.localhost/   # 308 → https
curl -sk https://grafana.localhost/api/health                        # {"database":"ok",...}
curl -sk https://salak.localhost/                                    # 502 until salak joins rumman-dev
```

---

## Acceptance criteria coverage

- [x] `podman compose up -d` di root jambu — 9 service aktif healthy (postgres, garage, garage-init, nats, nats-init, loki, alloy, grafana, caddy)
- [x] PostgreSQL port 5433, databases: salak, orange, lime, granate terbuat otomatis
- [x] Garage port 3900 + admin 3903, bucket `granate-media`, S3 key dari `.env` di-import (bukan key random)
- [x] NATS port 4222 + monitoring 8222, JetStream enabled
- [x] 5 JetStream stream domain termasuk `RUMMAN_PROCUREMENT`, provisioning idempotent (dev + prod)
- [x] Loki port 3100, retensi 7 hari, menerima push dari Alloy
- [x] Grafana port 3000, Loki datasource auto-provisioned
- [x] Alloy membaca file `/var/log/rumman/*.log` dan mengirim ke Loki (dev mode)
- [x] Caddy port 80/443 — routing subdomain `<service>.localhost`, TLS internal CA untuk `*.localhost`
- [x] `./scripts/dev/start.sh` — detect OS, jalankan podman/docker compose
- [x] `./scripts/prod/postgresql.sh` — install native PostgreSQL (Arch/Ubuntu/Debian)
- [x] Prod native scripts aktif untuk PostgreSQL, NATS, NATS streams, Loki, Grafana, Alloy
- [x] Semua prod scripts pakai OS detection dari `lib/detect.sh`
- [x] `.env.example` jelas, documented
- [x] `README.md` — quick start, architecture diagram, prerequisites, port + route reference
- [ ] **Prod native Garage + Caddy** — `scripts/prod/garage.sh` dan `caddy.sh` belum ada (ROADMAP I1-3b, tiket terpisah). Prod tier belum setara dev.

---

## Known gaps / follow-ups

1. **I1-3b — prod Garage + Caddy.** Dev compose sudah Garage + Caddy, tapi
   `scripts/prod/` belum punya `garage.sh` / `caddy.sh`. Sampai itu ada, prod
   pakai Minio legacy atau Garage manual. Sudah ditandai ⬜ di `rumman/ROADMAP.md`.
2. **Legacy scripts.** `minio.sh` dan `vector.sh` masih ada (dipertahankan
   sebagai jalur legacy). Bukan blocker, tapi jangan dianggap setara Garage/Alloy.
3. **Vector disabled.** Service di-comment karena image tidak accessible; Alloy
   adalah pipeline aktif. Bagian "Two-VPS Setup" di `README.md` yang berbasis
   Vector jadi dorman.
4. **Header `nats-streams.sh`** masih menyebut "4 domain streams" padahal sudah
   5 (termasuk `RUMMAN_PROCUREMENT`) — komentar saja, tidak memengaruhi provisioning.
