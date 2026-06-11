# Jambu — Rumman Infrastructure Orchestrator

**Jambu** is the infrastructure provisioning layer for the Rumman ecosystem.
It provides PostgreSQL, Minio, NATS, Loki, Grafana, and Vector — everything the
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
│  │PostgreSQL│  │  Minio   │  │   NATS   │               │
│  │  :5433   │  │  :9000   │  │  :4222   │               │
│  │ salak    │  │ console  │  │ JetStream│               │
│  │ orange   │  │  :9001   │  │ monitor  │               │
│  │ lime     │  │rumman bkt│  │  :8222   │               │
│  │ granate  │  └──────────┘  └──────────┘               │
│  └──────────┘                                           │
│                                                          │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐               │
│  │   Loki   │  │ Grafana  │  │  Vector  │               │
│  │  :3100   │  │  :3000   │  │  (dev)   │               │
│  │ 7d ret.  │  │ dashboard│  │journald→ │               │
│  └──────────┘  └──────────┘  │  Loki    │               │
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
| Minio API  | `http://localhost:9000`       |
| Minio Console | `http://localhost:9001`    |
| NATS       | `nats://localhost:4222`       |
| NATS Monitor | `http://localhost:8222`     |
| Loki       | `http://localhost:3100`       |
| Grafana    | `http://localhost:3000`       |
| Vector     | journald → Loki (internal)    |

Grafana credentials: `admin` / `admin` (changable via `.env`).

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
│   ├── nats-server.conf               # NATS + JetStream config
│   ├── vector-local.toml              # Dev: journald → Loki
│   ├── vector-agent.toml              # Prod: journald → NATS
│   ├── vector-shipper.toml            # Prod: NATS → Loki
│   ├── loki/
│   │   └── config.yaml                # Loki 7-day retention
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
        ├── minio.sh           # Install Minio native
        ├── nats.sh            # Install NATS native
        ├── loki.sh            # Install Loki native
        ├── grafana.sh         # Install Grafana native
        └── vector.sh          # Install Vector native
```

---

## Port Reference

| Port  | Service       | Purpose                      |
|-------|---------------|------------------------------|
| 5433  | PostgreSQL    | Client connections           |
| 9000  | Minio         | S3 API                       |
| 9001  | Minio         | Web console                  |
| 4222  | NATS          | Client connections           |
| 8222  | NATS          | HTTP monitoring              |
| 3100  | Loki          | Log push API + query         |
| 3000  | Grafana       | Dashboard UI                 |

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
sudo ./scripts/prod/minio.sh         # Install Minio
sudo ./scripts/prod/nats.sh          # Install NATS (binary from GitHub)
sudo ./scripts/prod/loki.sh          # Install Loki (binary from GitHub)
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
- `MINIO_ROOT_USER` / `MINIO_ROOT_PASSWORD` — Minio admin credentials
- `MINIO_DEFAULT_BUCKET` — Bucket created on startup (default: rumman)
- `GRAFANA_ADMIN_USER` / `GRAFANA_ADMIN_PASSWORD` — Grafana login

---

## Notes

- All services use **Alpine-based images** where possible for minimal footprint
- NATS, Loki, and Vector in production are installed via **GitHub binary download** (not package manager) for reliability
- Bridge network `rumman-dev` ensures all compose services can resolve each other by service name
- No `network_mode: host` — proper container isolation
- All paths are relative to the project root — no hardcoded absolute paths
