#!/bin/sh
# Caddy healthcheck — dipanggil compose healthcheck tiap interval.
# 1. caddy validate : config yang di-load masih valid (adapter caddyfile)
# 2. wget probe     : admin API :2019/config/ jawab 2xx (proses hidup & serving)
# Catatan: admin API bind 127.0.0.1 saja; busybox wget resolve `localhost` ke
# ::1 (IPv6) dulu dan gagal — jadi pakai 127.0.0.1 eksplisit.
set -eu
caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1
wget -q --spider http://127.0.0.1:2019/config/
