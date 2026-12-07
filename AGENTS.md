# AGENTS.md — Jambu (Rumman infra orchestrator · compose + native prod scripts)

Sumber kebenaran jambu. Infra ekosistem Rumman: PostgreSQL, Garage (S3,
single node), NATS
JetStream, Loki, Alloy, Grafana, Vector. Jambu tidak tahu apa-apa tentang
service Rumman itu sendiri — itu pekerjaan `lemon`/pomace.

## 1. Bentuk repo

- **Dev** = Podman/Docker Compose (`compose.yaml`). Semua service satu bridge
  network `rumman-dev`. Satu-shot init container (garage-init, nats-init)
  mengikuti pola `depends_on: service_healthy`/`service_started` → provision →
  exit 0.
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
  `RUMMAN_CATALOG`, `RUMMAN_PROCUREMENT`; subjects `rumman.<domain>.*`. Policy: retention `limits`,
  discard `old`, storage `file`, max-age 168h, backstop 1M msgs / 256MB per
  stream. Alasan pilihan policy terdokumentasi di `configs/nats/streams.sh`.
- **Log first-party** — pola sanca: **file → Alloy → Loki**, bukan langsung
  Loki. Service menulis file log harian `/var/log/rumman/<service>-YYYYMMDD.log`
  (volume compose `rumman_logs`, path yang sama di prod). Alloy ekstrak label
  `service` dari nama file, kirim ke Loki. Env: `LOKI_URL=http://localhost:3100`.
  Retensi di paksa Loki: 7 hari (`configs/loki/config.yaml`).
- **Postgres** — `:5433`, 4 DB auto (salak, orange, lime, granate) dari
  `configs/postgres/init/`. DB baru ditambah di file init itu, guarded.
- **Reverse proxy** — Caddy (`configs/caddy/Caddyfile`) = satu pintu masuk
  HTTP/HTTPS host `:80/:443`, routing per subdomain `<service>.localhost`
  → `<service>:<port>` (nama service compose + port internal, bukan port host).
  TLS untuk `*.localhost` = internal CA Caddy (dev); domain asli = blok site
  baru tanpa directive `tls` (Let's Encrypt otomatis). Route ke service yang
  belum join network `rumman-dev` menjawab 502 — normal, caddy tetap healthy.
  Port default listen tiap service Rumman: salak 4002, sanca 8080,
  granate 4004, pome 4021 (tabel lengkap di README "Reverse Proxy").
  Access log JSON ke stdout. **Rate limiting tidak ada di Caddy core** —
  kandidat gateway aplikasi (tiket decision di repo rumman).
- **Object storage** — Garage single-node (image `dxflrs/garage` di-pin),
  S3 API `:3900`. Minio dihapus dari compose: image `minio/minio` hilang dari
  Docker Hub (issue jambu#2). Kontrak env untuk service Rumman:
  - `S3_ENDPOINT`: `http://garage:3900` di dalam compose, `http://localhost:3900`
    dari host
  - `S3_REGION`: `garage` (harus sama dengan `s3_region` di `configs/garage/garage.toml`)
  - `S3_BUCKET`: `granate-media` (media granate)
  - `S3_ACCESS_KEY` / `S3_SECRET_KEY`: dari `.env` — sumber kebenaran kredensial.
    `garage-init` **import** key itu (ImportKey) kalau belum ada; jangan bikin
    key baru random, karena Garage tidak pernah menampilkan secret key lama.
- **Single node = tanpa replikasi.** `replication_factor = 1` di
  `configs/garage/garage.toml`; semua object hidup di volume `garage_data` saja
  (hapus volume = hilang data). Layout assign+apply single node wajib sebelum
  bucket bisa dipakai — itu tugas `garage-init`
  (`configs/garage/provision.sh`, idempotent, juga satu-satunya tempat
  provisioning layout/bucket/key — jangan duplikat di tempat lain).

## 3. Port (host)

| Port  | Service     | Keterangan                    |
|-------|-------------|-------------------------------|
| 5433  | PostgreSQL  | klien                          |
| 3900  | Garage      | S3 API                         |
| 3903  | Garage      | admin API (`/health` tanpa token, `/v2/*` Bearer) |
| 4222  | NATS        | klien                          |
| 8222  | NATS        | monitor HTTP (`/healthz`)      |
| 3100  | Loki        | push + query (`/ready`)        |
| 12345 | Alloy       | HTTP internal (`/-/ready`)     |
| 3000  | Grafana     | dashboard                      |
| 80    | Caddy       | HTTP entry (redirect → HTTPS)  |
| 443   | Caddy       | HTTPS entry (routing subdomain)|
| 2019  | Caddy       | admin API — internal saja (healthcheck probe) |

## 4. Healthcheck & provisioning

- Compose healthcheck: postgres `pg_isready`, garage `garage health` (CLI probe
  — image garage tidak punya shell/wget; sama artinya dengan admin
  `GET :3903/health` yang 200 saat quorum OK), nats
  `/healthz?js-enabled-only=true`, loki `/ready`, alloy `/-/ready`,
  caddy `caddy validate` + probe admin API `127.0.0.1:2019/config/`
  (busybox wget resolve `localhost` ke `::1` dan gagal — selalu pakai
  `127.0.0.1` eksplisit; lihat `configs/caddy/healthcheck.sh`).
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
