# SPEC_JAMBU_001: Infra Orchestrator Foundation

## Description

Project `jambu` — Rumman infrastructure orchestrator. Menyediakan semua dependency
(PostgreSQL, Minio, NATS, Loki, Grafana, Vector) via Podman Compose untuk development
dan shell scripts native untuk production.

## Architecture Boundaries

```
jambu (THIS PROJECT)        lemon (not this project)
━━━━━━━━━━━━━━━━━━━━        ━━━━━━━━━━━━━━━━━━━━━━━
Provision infrastructure     Orchestrate Rumman services
  - PostgreSQL :5433          - Mangosteen, Salak, Orange, Lime, Granate, Pome
  - Minio :9000               - Expects postgres ready on :5433
  - NATS :4222
  - Loki :3100
  - Grafana :3000
  - Vector config
```

Jambu tidak tahu apa-apa tentang Rumman services. Lemon tidak tahu apa-apa
tentang cara install PostgreSQL.

## Acceptance Criteria

- [ ] `podman compose up -d` di root jambu — semua infra jalan
- [ ] PostgreSQL port 5433, databases: salak, orange, lime, granate terbuat otomatis
- [ ] Minio port 9000 + console 9001, default bucket terbuat
- [ ] NATS port 4222 + monitoring 8222, JetStream enabled
- [ ] Loki port 3100, menerima push dari Vector
- [ ] Grafana port 3000, Loki datasource auto-provisioned
- [ ] Vector membaca journald/stdout dan mengirim ke Loki (dev mode)
- [ ] `./scripts/dev/start.sh` — detect OS, jalankan podman compose
- [ ] `./scripts/prod/postgresql.sh` — install native PostgreSQL (Arch/Ubuntu/Debian)
- [ ] Semua prod scripts pakai OS detection dari `lib/detect.sh`
- [ ] `.env.example` jelas, documented
- [ ] README.md — quick start, architecture diagram, prerequisites

## Files to Create

### Root Files

#### `compose.yaml`
Podman Compose v2 format. Services:

```yaml
services:
  postgres:    postgres:17-alpine   ports: 5433  env: POSTGRES_USER/PASSWORD + init
  minio:       minio/minio:latest   ports: 9000,9001  cmd: server + console
  nats:        nats:2.10-alpine     ports: 4222,8222  config mount
  loki:        grafana/loki:3.x     ports: 3100  config mount
  grafana:     grafana/grafana:11.x ports: 3000  config/datasource mount
  vector:      timberio/vector:0.48-debian  config mount for dev mode
```

**Init PostgreSQL:** Mount `./configs/postgres/init/` ke `/docker-entrypoint-initdb.d/` —
berisi SQL untuk bikin 4 database (salak, orange, lime, granate).

**Healtchecks:** PostgreSQL ready sebelum dependent services jalan.

**Network:** Semua di satu bridge network `rumman-dev`, ports exposed ke host.

#### `.env.example`
```bash
# PostgreSQL
POSTGRES_USER=postgres
POSTGRES_PASSWORD=postgres
POSTGRES_PORT=5433

# Minio
MINIO_ROOT_USER=minioadmin
MINIO_ROOT_PASSWORD=minioadmin
MINIO_DEFAULT_BUCKET=rumman

# NATS
NATS_PORT=4222
NATS_MONITOR_PORT=8222

# Loki
LOKI_PORT=3100

# Grafana
GRAFANA_PORT=3000
GRAFANA_ADMIN_USER=admin
GRAFANA_ADMIN_PASSWORD=admin
```

#### `README.md`
- Quick start: `cp .env.example .env && podman compose up -d`
- Architecture diagram (mermaid/ascii)
- Prerequisites: Podman + podman-compose / Docker + Docker Compose
- Port reference table
- Tiers: Dev (compose) vs Prod (native scripts)
- Directory structure

### `configs/` Directory

#### `configs/postgres/init/01-create-databases.sql`
```sql
CREATE DATABASE salak;
CREATE DATABASE orange;
CREATE DATABASE lime;
CREATE DATABASE granate;
```

#### `configs/nats-server.conf`
```
port: 4222
http_port: 8222
jetstream {
  store_dir: /data/jetstream
  max_memory_store: 256MB
  max_file_store: 1GB
}
```

#### `configs/vector-local.toml` (dev mode)
Vector config untuk development single-machine. Source: journald (filter services).
Sink: Loki (localhost:3100). No NATS in dev mode.

```toml
[sources.journald]
type = "journald"
include_units = ["salak.service", "orange.service", "lime.service", "granate.service"]

[transforms.rumman_logs]
type = "remap"
inputs = ["journald"]
source = '''
. = {
  "timestamp": .timestamp,
  "service": ._SYSTEMD_UNIT,
  "message": .MESSAGE,
  "level": "info"
}
'''

[sinks.loki]
type = "loki"
inputs = ["rumman_logs"]
endpoint = "http://loki:3100"
encoding.codec = "json"
labels.service = "{{ service }}"
labels.level = "{{ level }}"
```

Note: Dev mode Vector cuma basic. Untuk full pipeline (Vector → NATS → Vector → Loki)
lihat configs terpisah (agent.toml, shipper.toml) untuk two-VPS.

#### `configs/vector-agent.toml` (VPS prod)
Source: journald/local file. Sink: NATS publish.

```toml
[sources.journald]
type = "journald"
# ...

[sinks.nats]
type = "nats"
inputs = ["journald"]
url = "nats://localhost:4222"
subject = "logs.{{ service }}.{{ level }}"
```

#### `configs/vector-shipper.toml` (VPS logs)
Source: NATS consumer. Sink: Loki.

```toml
[sources.nats]
type = "nats"
url = "nats://VPS_PROD_IP:4222"
subject = "logs.>"

[sinks.loki]
type = "loki"
inputs = ["nats"]
endpoint = "http://localhost:3100"
```

#### `configs/loki/config.yaml`
Minimal Loki config untuk local filesystem storage. 7 hari retention.

```yaml
auth_enabled: false
server:
  http_listen_port: 3100
ingester:
  lifecycler:
    ring:
      kvstore:
        store: inmemory
      replication_factor: 1
  chunk_idle_period: 5m
  chunk_retain_period: 30s
schema_config:
  configs:
    - from: 2025-01-01
      store: tsdb
      object_store: filesystem
      schema: v13
      index:
        prefix: loki_index_
        period: 24h
storage_config:
  tsdb_shipper:
    active_index_directory: /loki/tsdb-index
    cache_location: /loki/tsdb-cache
  filesystem:
    directory: /loki/chunks
compactor:
  working_directory: /loki/compactor
  retention_enabled: true
limits_config:
  retention_period: 168h  # 7 days
```

#### `configs/grafana/datasources.yaml`
Auto-provision Loki sebagai default datasource.

```yaml
apiVersion: 1
datasources:
  - name: Loki
    type: loki
    access: proxy
    url: http://loki:3100
    isDefault: true
```

#### `configs/grafana/dashboard.yaml` (optional, fase ini)
Basic dashboard provider config.

```yaml
apiVersion: 1
providers:
  - name: 'Rumman'
    folder: ''
    type: file
    options:
      path: /var/lib/grafana/dashboards
```

### `lib/` Directory

#### `lib/detect.sh`
Shared OS detection untuk semua scripts.

```bash
#!/usr/bin/env bash
detect_os() {
    . /etc/os-release
    case "$ID" in
        arch)
            PKG_MANAGER="pacman -S --noconfirm"
            PKG_UPDATE="pacman -Sy --noconfirm"
            SV_MANAGER="systemctl"
            ;;
        ubuntu|debian)
            PKG_MANAGER="apt-get install -y"
            PKG_UPDATE="apt-get update"
            SV_MANAGER="systemctl"
            ;;
        fedora)
            PKG_MANAGER="dnf install -y"
            PKG_UPDATE="dnf check-update || true"
            SV_MANAGER="systemctl"
            ;;
        alpine)
            PKG_MANAGER="apk add"
            PKG_UPDATE="apk update"
            SV_MANAGER="rc-service"
            ;;
        *)
            echo "Unsupported OS: $ID"
            exit 1
            ;;
    esac
}
```

### `scripts/dev/` Directory

#### `scripts/dev/start.sh`
```bash
#!/usr/bin/env bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE:-0:?}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

# Source OS detection (for checking podman availability)
. "$ROOT_DIR/lib/detect.sh"
detect_os

# Check Podman or Docker
if command -v podman &>/dev/null; then
    COMPOSE_CMD="podman compose"
elif command -v docker &>/dev/null; then
    COMPOSE_CMD="docker compose"
else
    echo "ERROR: Neither podman nor docker found."
    echo "Install podman: $PKG_MANAGER podman podman-compose"
    exit 1
fi

cd "$ROOT_DIR"

# Copy .env if not exists
if [ ! -f .env ]; then
    cp .env.example .env
    echo "Created .env from .env.example — edit if needed"
fi

echo "Starting Rumman infrastructure..."
$COMPOSE_CMD up -d

echo ""
echo "Infra ready:"
echo "  PostgreSQL :5433 (salak, orange, lime, granate)"
echo "  Minio      :9000 (console :9001)"
echo "  NATS       :4222 (monitor :8222)"
echo "  Loki       :3100"
echo "  Grafana    :3000 (admin/admin)"
echo ""
echo "Run 'lemon dev' to start Rumman services."
```

### `scripts/prod/` Directory

Setiap script mengikuti pattern:
1. Source `lib/detect.sh`
2. Detect OS
3. Install package (native, bukan container)
4. Configure (env vars, config files)
5. Enable + start systemd service (atau rc-service untuk Alpine)
6. Verify service running

#### `scripts/prod/postgresql.sh`
- Install postgresql package
- Init database cluster (Arch: `initdb`, Ubuntu: auto via apt)
- Start service, enable on boot
- Create user `rumman` + databases (salak, orange, lime, granate)
- Set listen_addresses, port 5433

#### `scripts/prod/minio.sh`
- Download Minio binary dari GitHub releases (static binary)
- Atau install via package manager kalo available
- Create systemd service for Minio
- Create default bucket via Minio client (mc)

#### `scripts/prod/nats.sh`
- Download nats-server binary dari GitHub releases
- Copy config dari `configs/nats-server.conf`
- Create systemd service
- NOTE: NATS tidak ada di official repo Arch/Ubuntu, always binary download

#### `scripts/prod/loki.sh`
- Download Loki binary dari GitHub releases
- Copy config dari `configs/loki/config.yaml`
- Create systemd service

#### `scripts/prod/grafana.sh`
- Install via package manager (tersedia di Arch, Ubuntu, Debian)
- Copy datasource + dashboard configs ke `/etc/grafana/provisioning/`
- Start + enable

#### `scripts/prod/vector.sh`
- Download Vector binary dari GitHub releases / packagecloud
- Copy config dari `configs/vector-local.toml` (single-node)
- Create systemd service

## Do

- Gunakan image berbasis Alpine untuk footprint kecil (postgres:17-alpine, nats:2.10-alpine)
- PostgreSQL init via SQL mount (docker-entrypoint-initdb.d), bukan manual command
- Semua config fully working — bisa langsung `podman compose up -d` tanpa edit
- lib/detect.sh harus source-able, bukan standalone script
- Gunakan COMPOSE_CMD variable untuk support podman compose + docker compose
- Podman-compose syntax harus compatible dengan docker compose v2
- Vector config untuk dev (local) terpisah dari prod (agent+shipper)

## Don't

- Jangan hardcode path di luar project directory
- Jangan asumsikan user = root (pakai systemctl --user kalo memungkinkan)
- Jangan install NATS/Loki/Vector via package manager di prod script — binary download lebih reliable
  (kecuali tersedia di official repo OS tersebut)
- Jangan bikin dependency ke lemon atau service Rumman lain
- Jangan hardcode IP — semua via localhost atau service name (compose DNS)
- Jangan gunakan network_mode: host (break container isolation)

## Context

Rumman ecosystem terdiri dari 10+ microservices (Mangosteen, Salak, Orange, Lime, Granate, Pome, Duwet, Duku, Kelapa).
Semua butuh PostgreSQL. Granate butuh Minio. Duku butuh NATS (optional) dan Loki (optional).

Jambu adalah satu-satunya tempat di mana containerization terjadi — dan itu hanya untuk development.
Production menggunakan shell scripts native install.

### Development Flow
1. `cd jambu && ./scripts/dev/start.sh` — spin infra
2. `cd ../lemon && lemon dev` — start Rumman services
3. `cd ../jambu && podman compose down` — cleanup

### Production Flow
1. `./scripts/prod/postgresql.sh` — install PostgreSQL
2. `./scripts/prod/minio.sh` — install Minio
3. `./scripts/prod/loki.sh` — install Loki (optional, single-node)
4. `./scripts/prod/grafana.sh` — install Grafana (optional)
5. Services dijalankan via systemd oleh lemon (future)

## Completion

Tulis DONE.md di root jambu dengan summary:
- Semua file yang dibuat
- Service port mapping
- Cara verify tiap service
- Catatan untuk two-VPS setup (NATS agent/shipper config beda)
