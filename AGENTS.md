# AGENTS.md — Jambu (Rumman infra orchestrator · compose + native prod scripts)

Sumber kebenaran jambu. Infra ekosistem Rumman: PostgreSQL, Minio, NATS
JetStream, Loki, Alloy, Grafana, Vector. Jambu tidak tahu apa-apa tentang
service Rumman itu sendiri — itu pekerjaan `lemon`/pomace.

## 1. Bentuk repo

- **Dev** = Podman/Docker Compose (`compose.yaml`). Semua service satu bridge
  network `rumman-dev`. Satu-shot init container (minio-init, nats-init)
  mengikuti pola `depends_on: service_healthy` → provision → exit 0.
- **Prod** = script native `scripts/prod/<service>.sh`: source `lib/detect.sh`,
  download binary dari GitHub release, deploy config dari `configs/`, systemd
  unit, verifikasi endpoint di akhir script. Tidak ada docker di prod.
- **Definisi JetStream stream** cuma ada di satu tempat:
  `configs/nats/streams.sh` (di-source oleh compose nats-init DAN
  `scripts/prod/nats-streams.sh`). Jangan duplikat definisi stream.

## 2. Kontrak infra untuk service Rumman

- **Event bus** — NATS JetStream `:4222` (monitor `:8222`). Env untuk service:
  `NATS_URL=nats://localhost:4222` (di dalam compose: `nats://nats:4222`).
  Topik + envelope = kontrak event v0 di `pomace/AGENTS.md` §3:
  `rumman.<domain>.<event>`, envelope `{event_id, occurred_at, producer, data}`.
  Producer wajib set header `Nats-Msg-Id: <event_id>` (dedupe 2 menit).
- **Stream per domain** — `RUMMAN_INVENTORY`, `RUMMAN_SALES`, `RUMMAN_FINANCE`,
  `RUMMAN_CATALOG`; subjects `rumman.<domain>.*`. Policy: retention `limits`,
  discard `old`, storage `file`, max-age 168h, backstop 1M msgs / 256MB per
  stream. Alasan pilihan policy terdokumentasi di `configs/nats/streams.sh`.
- **Log first-party** — pola sanca: **file → Alloy → Loki**, bukan langsung
  Loki. Service menulis file log harian `/var/log/rumman/<service>-YYYYMMDD.log`
  (volume compose `rumman_logs`, path yang sama di prod). Alloy ekstrak label
  `service` dari nama file, kirim ke Loki. Env: `LOKI_URL=http://localhost:3100`.
  Retensi di paksa Loki: 7 hari (`configs/loki/config.yaml`).
- **Postgres** — `:5433`, 4 DB auto (salak, orange, lime, granate) dari
  `configs/postgres/init/`. DB baru ditambah di file init itu, guarded.

## 3. Port (host)

| Port  | Service     | Keterangan                    |
|-------|-------------|-------------------------------|
| 5433  | PostgreSQL  | klien                          |
| 9000/9001 | Minio   | S3 API / console               |
| 4222  | NATS        | klien                          |
| 8222  | NATS        | monitor HTTP (`/healthz`)      |
| 3100  | Loki        | push + query (`/ready`)        |
| 12345 | Alloy       | HTTP internal (`/-/ready`)     |
| 3000  | Grafana     | dashboard                      |

## 4. Healthcheck & provisioning

- Compose healthcheck: postgres `pg_isready`, minio `mc ready local`, nats
  `/healthz?js-enabled-only=true`, loki `/ready`, alloy `/-/ready`.
- Prod script verifikasi endpoint yang sama sebelum exit.
- Provisioning idempotent: `nats-init` dan `scripts/prod/nats-streams.sh`
  aman dijalankan ulang (stream sudah ada = skip, tanpa mutasi policy).

## 5. Batas

- Jangan taruh business logic, konsumsi event, atau client code di jambu.
- Jangan ubah nama stream/subjects tanpa sinkronisasi dengan `pomace/AGENTS.md`
  — kontrak topik dipakai semua service Rumman.
- Jangan tambah alat observability baru sebelum Vector/Alloy/loki stack ini
  dipakai nyata; ganti config yang ada, jangan tumpuk.
- Perubahan kontrak (port, env, stream policy) wajib lewat PR.
