# Jambu — Rumman Infrastructure Orchestrator

**Jambu** is the infrastructure provisioning layer for the Rumman ecosystem.
It provides PostgreSQL, Garage (S3 object storage), NATS, Loki, Grafana, and
Alloy — everything the
Rumman services (Mangosteen, Salak, Orange, Lime, Granate, Pome, etc.) need to run.

Jambu does **not** know about Rumman services. That's `lemon`'s job.

---

## Architecture

```
┌──────────────────────────────────────────────────────────┐
│  JAMBU (this project)                                    │
│                                                          │
│  Provision infrastructure:                               │
│                                                          │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐               │
│  │PostgreSQL│  │  Garage  │  │   NATS   │               │
│  │  :5433   │  │  :3900   │  │  :4222   │               │
│  │ salak    │  │ S3 API   │  │ JetStream│               │
│  │ orange   │  │ admin    │  │ monitor  │               │
│  │ lime     │  │  :3903   │  │  :8222   │               │
│  │ granate  │  │granate-  │  └──────────┘               │
│  └──────────┘  │ media bkt│                             │
│                └──────────┘                             │
│                                                          │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐               │
│  │   Loki   │  │ Grafana  │  │  Alloy   │               │
│  │  :3100   │  │  :3000   │  │  :12345  │               │
│  │ 7d ret.  │  │ dashboard│  │ rumman   │               │
│  └──────────┘  └──────────┘  │ log files│               │
│                              │  → Loki  │               │
│                              └──────────┘               │
│  All services on bridge network: rumman-dev             │
└──────────────────────────────────────────────────────────┘

┌──────────────────────────────────────────────────────────┐
│  LEMON (not this project)                                │
│                                                          │
│  Orchestrate Rumman services:                            │
│  Mangosteen, Salak, Orange, Lime, Granate, Pome,         │
│  Duwet, Duku, Kelapa                                     │
│                                                          │
│  Expects PostgreSQL ready on port 5433.                  │
│  Does NOT know how to install PostgreSQL.                │
└──────────────────────────────────────────────────────────┘
```

---

## Quick Start (Dev)

```bash
# 1. Clone and enter
cd jambu

# 2. Create env (first time only)
cp .env.example .env

# 3. Start everything
podman compose up -d
# or: ./scripts/dev/start.sh
```

Wait ~30 seconds for all health checks to pass, then:

| Service    | URL / Connection              |
|------------|-------------------------------|
| PostgreSQL | `postgres://localhost:5433`   |
| Garage S3 API | `http://localhost:3900`    |
| Garage admin  | `http://localhost:3903` (Bearer token, see `.env`) |
| NATS       | `nats://localhost:4222`       |
| NATS Monitor | `http://localhost:8222`     |
| Loki       | `http://localhost:3100`       |
| Alloy      | `http://localhost:12345`      |
| Grafana    | `http://localhost:3000`       |
| Caddy proxy| `https://<service>.localhost` (per subdomain — lihat [Reverse Proxy](#reverse-proxy-caddy--satu-pintu-masuk)) |
| Vector     | journald → Loki (internal)    |

Grafana credentials: `admin` / `admin` (changable via `.env`).

---

## Rumman Service Connections

How a Rumman service (salak, pome, granate, ...) plugs into Jambu infra:

| Env var     | Value (from outside compose)    | Purpose                                      |
|-------------|---------------------------------|----------------------------------------------|
| `NATS_URL`  | `nats://localhost:4222`         | JetStream bus (events, contract v0)          |
| `LOKI_URL`  | `http://localhost:3100`         | Log push API (usually via Alloy, not direct)  |
| `DATABASE_URL` | `postgres://localhost:5433/<db>` | Postgres (db name = your service slug)   |
| `S3_ENDPOINT` | `http://localhost:3900`       | Object storage (Garage, S3-compatible)       |
| `S3_REGION` | `garage`                        | SigV4 region — must match `s3_region` in [configs/garage/garage.toml](configs/garage/garage.toml) |
| `S3_BUCKET` | `granate-media`                 | Media bucket (auto-created by garage-init)   |
| `S3_ACCESS_KEY` / `S3_SECRET_KEY` | see `.env` | S3 key pair (imported by garage-init)     |

Inside the compose network, use the service names: `nats://nats:4222`,
`http://loki:3100`, and `S3_ENDPOINT=http://garage:3900`.

### Object storage (Garage, single node)

Garage replaces Minio (the `minio/minio` image vanished from Docker Hub).
Dev runs **one Garage node**: there is **no replication** — objects live on
the `garage_data` volume only, so wiping that volume wipes the data. This is
deliberate for dev; a multi-node (replication ≥ 2) setup is a separate
decision. The fact is also encoded in
[configs/garage/garage.toml](configs/garage/garage.toml)
(`replication_factor = 1`).

Provisioning is idempotent and automatic (`garage-init` one-shot, script in
[configs/garage/provision.sh](configs/garage/provision.sh)):

1. waits for the Garage admin API, discovers the node id (auto-generated,
   persisted on the volume)
2. **layout assign + apply** for the single node — mandatory before any bucket
   can be created or served
3. creates bucket `granate-media`, imports the S3 key from `.env`
   (`S3_ACCESS_KEY`/`S3_SECRET_KEY` are the source of truth — Garage never
   shows the secret of an existing key, so the key is imported deterministically)
4. maps the key to the bucket with **read + write** permissions

Any S3 client works, e.g. the AWS CLI:

```bash
aws --endpoint-url http://localhost:3900 s3 ls s3://granate-media
```

Health: admin API `GET :3903/health` (no token needed — 200 = quorum OK,
503 = not ready). The Docker healthcheck of the `garage` container runs the
built-in `garage health` CLI probe (the image has no shell/wget), which is the
same readiness semantics. The Garage admin API also lives on `:3903`
(`/v2/*` endpoints, Bearer `GARAGE_ADMIN_TOKEN` from `.env`).

### Events (NATS JetStream)

Subject contract: `rumman.<domain>.<event>` (pomace/AGENTS.md §3, event v0).
One stream per domain, provisioned automatically on compose start (nats-init
one-shot container) and via `sudo ./scripts/prod/nats-streams.sh` in prod:

| Stream            | Subjects             | Retention | Discard | Max age | Backstop          |
|-------------------|----------------------|-----------|---------|---------|-------------------|
| `RUMMAN_INVENTORY`| `rumman.inventory.*` | limits    | old     | 168h    | 1M msgs / 256 MB  |
| `RUMMAN_SALES`    | `rumman.sales.*`     | limits    | old     | 168h    | 1M msgs / 256 MB  |
| `RUMMAN_FINANCE`  | `rumman.finance.*`   | limits    | old     | 168h    | 1M msgs / 256 MB  |
| `RUMMAN_CATALOG`  | `rumman.catalog.*`   | limits    | old     | 168h    | 1M msgs / 256 MB  |
| `RUMMAN_PROCUREMENT` | `rumman.procurement.*` | limits | old   | 168h    | 1M msgs / 256 MB  |

Policy rationale (also documented in [configs/nats/streams.sh](configs/nats/streams.sh)):
`limits` retention keeps messages regardless of consumer state (a dead consumer
must not silently delete history; replay is possible within the age), `discard
old` prefers fresh data when a backstop is hit, and the 7d age matches Loki's
log retention so events and logs age out together. Producers should set the
`Nats-Msg-Id` header to the envelope's `event_id` — the server dedupes within
a 2-minute window.

### Logs (file → Alloy → Loki)

First-party services write **daily log files** to `/var/log/rumman/<service>-YYYYMMDD.log`.
Alloy tails the directory, labels each line with `service` (extracted from the
filename) and `job="rumman"`, and pushes to Loki. Retention is enforced by
Loki: **7 days** (`limits_config.retention_period: 168h` in
[configs/loki/config.yaml](configs/loki/config.yaml)).

In compose, mount your log directory against the shared `rumman_logs` volume
at `/var/log/rumman`. In prod, `sudo ./scripts/prod/alloy.sh` installs Alloy as
a systemd service watching `/var/log/rumman`.

Healthcheck endpoints: NATS `:8222/healthz`, Loki `:3100/ready`, Alloy
`:12345/-/ready` — all wired into the compose healthchecks and prod scripts.

---

## Reverse Proxy (Caddy — satu pintu masuk)

Caddy ([configs/caddy/Caddyfile](configs/caddy/Caddyfile)) menerima semua
HTTP/HTTPS di host port 80/443 dan routing per subdomain:
`<service>.localhost` → `<service>:<port>` di dalam network `rumman-dev`.
TLS otomatis: untuk `*.localhost` Caddy memakai **internal CA**-nya sendiri
(dev, self-signed — `curl -k` atau install root CA dari volume `caddy_data`,
`/data/caddy/pki/authorities/local/root.crt`). Semua request HTTP otomatis
di-redirect ke HTTPS, kompresi `zstd`/`gzip` aktif, dan access log JSON
terstruktur ke stdout (`podman compose logs caddy`).

### Route map (subdomain → upstream)

Upstream selalu **nama service compose + port internal** container — bukan
port host — jadi tetap benar walau port host di `.env` diganti.

| Subdomain             | Upstream       | Port internal | Sumber port                                  |
|-----------------------|----------------|---------------|----------------------------------------------|
| `grafana.localhost`   | `grafana`      | 3000          | compose (infra, jalan di sini)               |
| `loki.localhost`      | `loki`         | 3100          | compose (infra, jalan di sini)               |
| `nats.localhost`      | `nats`         | 8222          | compose (infra, jalan di sini)               |
| `salak.localhost`     | `salak`        | 4002          | salak repo (`SALAK_BIND` default `:4002`)    |
| `sanca.localhost`     | `sanca`        | 8080          | sanca repo (`IAM_BIND` default `:8080`)      |
| `granate.localhost`   | `granate`      | 4004          | granate repo (`PORT`)                        |
| `pome.localhost`      | `pome`         | 4021          | pome repo (`PORT`)                           |

Service Rumman (salak/sanca/granate/pome) tidak jalan di compose jambu —
route-nya menjawab **502** sampai service-nya ikut network `rumman-dev`
dengan nama service yang cocok. Itu normal; caddy tetap healthy.

Verifikasi cepat:

```bash
curl -s -o /dev/null -w '%{http_code}\n' http://grafana.localhost/   # 308 → https
curl -sk https://grafana.localhost/api/health                        # {"database":"ok",...}
curl -sk https://nats.localhost/healthz                              # {"status":"ok"}
curl -sk https://salak.localhost/                                    # 502 sampai salak join network
```

### Menambah route baru

1. Buka [configs/caddy/Caddyfile](configs/caddy/Caddyfile), copy satu blok
   site (`<service>.localhost { import site_common; reverse_proxy <service>:<port> }`)
2. `podman compose up -d caddy` (recreate container, config divalidasi otomatis
   oleh healthcheck)
3. Selesai — TLS internal + redirect + log ikut default snippet

Konvensi: subdomain = nama service compose, port internal = default listen
service itu. Kalau port default sebuah service berubah, update bloknya di
Caddyfile dan tabel di atas.

### Switch ke domain asli + Let's Encrypt (prod)

Caddyfile default hanya pakai `*.localhost` (internal CA, tanpa internet).
Untuk domain asli, mis. `grafana.rumman.example.com`:

1. A record domain → IP server, dan port 80/443 reachable dari internet
   (ACME HTTP-01/TLS-ALPN challenge)
2. Ganti/tambah blok site: `grafana.rumman.example.com { import site_common
   reverse_proxy grafana:3000 }` — tanpa `tls` directive, Caddy otomatis
   pakai Let's Encrypt; untuk eksplisit: `tls admin@rumman.example.com`
3. `podman compose up -d caddy` — sertifikat di-issue dan di-renew otomatis

Note: **rate limiting tidak ada di Caddy core** — kalau butuh, itu kandidat
gateway aplikasi (lihat tiket decision di repo rumman), bukan middleware
caddy. Deploy Caddy native di prod (systemd) adalah tiket terpisah; saat ini
caddy hanya di tier dev compose.

---

## Prerequisites

### Dev (Podman Compose)
- **Podman** + **podman-compose**, or **Docker** + **Docker Compose v2**
- On Arch: `pacman -S podman podman-compose` (or `podman-docker`)
- On Ubuntu/Debian: `apt install podman podman-compose`
- On Fedora: `dnf install podman podman-compose`

### Prod (Native Scripts)
- Linux host (Arch, Ubuntu, Debian, Fedora, Alpine supported)
- `curl`, `tar`, `unzip`, `systemd` (or OpenRC for Alpine)
- Run each script as root: `sudo ./scripts/prod/<service>.sh`

---

## Directory Structure

```
jambu/
├── compose.yaml               # Dev: Podman Compose v2
├── .env.example               # Environment template (copy to .env)
├── README.md                  # This file
├── DONE.md                    # Implementation summary
│
├── configs/
│   ├── postgres/init/
│   │   └── 01-create-databases.sql   # Auto-creates 4 DBs
│   ├── nats/
│   │   └── streams.sh                # JetStream stream defs (dev+prod, idempotent)
│   ├── nats-server.conf               # NATS + JetStream config
│   ├── garage/
│   │   ├── garage.toml                # Garage single-node config (S3 :3900, admin :3903)
│   │   └── provision.sh               # layout + bucket + key provisioning (dev+prod, idempotent)
│   ├── alloy/
│   │   └── config.alloy              # Log files → Loki pipeline
│   ├── vector-local.toml              # Dev: journald → Loki
│   ├── vector-agent.toml              # Prod: journald → NATS
│   ├── vector-shipper.toml            # Prod: NATS → Loki
│   ├── loki/
│   │   └── config.yaml                # Loki 7-day retention
│   ├── caddy/
│   │   ├── Caddyfile                   # Reverse proxy: subdomain routing + TLS
│   │   └── healthcheck.sh              # caddy validate + admin API probe
│   └── grafana/
│       ├── datasources.yaml           # Auto-provision Loki
│       └── dashboard.yaml             # Dashboard provider
│
├── lib/
│   └── detect.sh              # OS detection (source-able)
│
└── scripts/
    ├── dev/
    │   └── start.sh           # Dev launcher
    └── prod/
        ├── postgresql.sh      # Install PostgreSQL native
        ├── minio.sh           # Install Minio native (legacy prod; dev uses Garage)
        ├── nats.sh            # Install NATS native
        ├── nats-streams.sh    # Provision 4 Rumman domain streams
        ├── loki.sh            # Install Loki native
        ├── alloy.sh           # Install Alloy native (files → Loki)
        ├── grafana.sh         # Install Grafana native
        └── vector.sh          # Install Vector native
```

---

## Port Reference

| Port  | Service       | Purpose                      |
|-------|---------------|------------------------------|
| 5433  | PostgreSQL    | Client connections           |
| 3900  | Garage        | S3 API                       |
| 3903  | Garage        | Admin API (`/health` no token, `/v2/*` Bearer token) |
| 4222  | NATS          | Client connections           |
| 8222  | NATS          | HTTP monitoring              |
| 3100  | Loki          | Log push API + query         |
| 12345 | Alloy         | HTTP server (/-/ready)       |
| 3000  | Grafana       | Dashboard UI                 |
| 80    | Caddy         | HTTP entry (redirect → HTTPS)|
| 443   | Caddy         | HTTPS entry (subdomain routing, TLS internal untuk *.localhost) |

All ports are exposed to the host. Change them in `.env` if needed.

---

## Dev vs Prod

| Aspect   | Dev                              | Prod                              |
|----------|----------------------------------|-----------------------------------|
| Runtime  | Podman Compose (containers)      | Native systemd services           |
| Config   | compose.yaml                     | scripts/prod/*.sh                 |
| Start    | `./scripts/dev/start.sh`         | `sudo ./scripts/prod/*.sh`        |
| Logging  | `podman compose logs -f <svc>`   | `journalctl -u <service> -f`      |

---

## Development Flow

```bash
# 1. Spin infra
cd jambu && ./scripts/dev/start.sh

# 2. Start Rumman services (separate project)
cd ../lemon && lemon dev

# 3. Clean up when done
cd ../jambu && podman compose down
```

---

## Production Flow

Run on the target VPS as root:

```bash
sudo ./scripts/prod/postgresql.sh    # Install PostgreSQL
sudo ./scripts/prod/minio.sh         # Install Minio (legacy prod path; dev now uses Garage — a native Garage prod script is a separate ticket)
sudo ./scripts/prod/nats.sh          # Install NATS (binary from GitHub)
sudo ./scripts/prod/nats-streams.sh  # Provision the 4 Rumman domain streams
sudo ./scripts/prod/loki.sh          # Install Loki (binary from GitHub)
sudo ./scripts/prod/alloy.sh         # Install Alloy (log files → Loki)
sudo ./scripts/prod/grafana.sh       # Install Grafana
sudo ./scripts/prod/vector.sh        # Install Vector (config: journald → Loki)
```

Each script:
1. Sources `lib/detect.sh` to detect the OS
2. Installs the service via package manager or GitHub binary download
3. Copies the appropriate config from `configs/`
4. Creates a systemd service and enables it
5. Verifies the service is running

---

## Two-VPS Setup

For a production deployment with separate application and logs VPS:

**VPS 1 (app) — Agent**
```bash
# Use vector-agent.toml instead of vector-local.toml
sudo ./scripts/prod/vector.sh
# Then edit /etc/vector/vector.toml to match vector-agent.toml
# Config: journald → NATS (publish to VPS 2 IP)
```

**VPS 2 (logs) — Shipper**
```bash
# Use vector-shipper.toml
# Config: NATS consumer → Loki
# Replace VPS_PROD_IP with actual VPS 1 IP
```

---

## Databases

PostgreSQL init automatically creates four databases owned by the `rumman` role:

| Database | Purpose                               |
|----------|---------------------------------------|
| salak    | Service registry & configuration      |
| orange   | User management & auth                |
| lime     | Job queue & scheduling                |
| granate  | Media metadata & object references    |

---

## Environment Variables

See [.env.example](.env.example) for all configurable variables with documentation.

Key variables:

- `POSTGRES_USER` / `POSTGRES_PASSWORD` — PostgreSQL superuser
- `POSTGRES_PORT` — PostgreSQL host port (default: 5433)
- `S3_ENDPOINT` / `S3_REGION` / `S3_BUCKET` — object storage connection (inside compose: `http://garage:3900`, bucket `granate-media`)
- `S3_ACCESS_KEY` / `S3_SECRET_KEY` — S3 key pair, imported by garage-init (dev-only defaults; change in prod)
- `GARAGE_RPC_SECRET` / `GARAGE_ADMIN_TOKEN` — Garage cluster secret + admin API token (dev defaults)
- `GARAGE_NODE_CAPACITY` — bytes assigned to the single storage node (default 10 GiB)
- `GRAFANA_ADMIN_USER` / `GRAFANA_ADMIN_PASSWORD` — Grafana login
- `CADDY_HTTP_PORT` / `CADDY_HTTPS_PORT` — reverse proxy host ports (default: 80/443)

---

## Notes

- All services use **Alpine-based images** where possible for minimal footprint
- NATS, Loki, and Vector in production are installed via **GitHub binary download** (not package manager) for reliability
- Bridge network `rumman-dev` ensures all compose services can resolve each other by service name
- No `network_mode: host` — proper container isolation
- All paths are relative to the project root — no hardcoded absolute paths
