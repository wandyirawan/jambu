#!/bin/bash
# =============================================================================
# Jambu — healthcheck for the Grafana Alloy container.
# The grafana/alloy image ships no curl/wget/busybox, so we speak HTTP with
# bash's /dev/tcp: expect "200 OK" from the /-/ready endpoint.
# =============================================================================
exec 3<>"/dev/tcp/127.0.0.1/12345" || exit 1
printf 'GET /-/ready HTTP/1.0\r\n\r\n' >&3
grep -q "200 OK" <&3
