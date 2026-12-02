#!/bin/sh
# =============================================================================
# Jambu — Garage provisioner (single source of truth, mirrors configs/nats/streams.sh)
#
# Sourced by compose one-shot `garage-init` (curlimages/curl) after the garage
# container is started. Talks to the Garage **admin API v2** (:3903, Bearer
# GARAGE_ADMIN_TOKEN) — the dxflrs/garage image has no shell/HTTP client, so
# provisioning runs from a sidecar, and the same script can later be reused by
# a prod script against a local admin endpoint.
#
# What it does (idempotent — safe to re-run, every step is checked before mutate):
#   1. wait for the admin API to answer /v2/GetClusterStatus
#   2. discover the node id (auto-generated on first boot, persisted on the
#      garage_data volume)
#   3. layout assign + apply for the node (MANDATORY on Garage: without a
#      storage role in the layout, no bucket can be created or served)
#   4. bucket S3_BUCKET (default granate-media) — created only if missing
#   5. S3 key S3_ACCESS_KEY — imported with S3_SECRET_KEY only if missing.
#      Credentials are deterministic (ImportKey), they live in .env, so the
#      secret never needs to be read back from Garage (Garage never shows the
#      secret of an existing key — ImportKey avoids that trap entirely).
#   6. map key → bucket with read+write (AllowBucketKey is idempotent)
#   7. wait until admin GET /health returns 200, print the connection summary
#
# Requires (exported by compose / .env):
#   GARAGE_ADMIN_TOKEN     Bearer token for the admin API (required)
#   S3_ACCESS_KEY / S3_SECRET_KEY  S3 key pair to import (required; the key
#                          id must be Garage-format: "GK" + 20 hex chars,
#                          secret 40 hex chars)
#   GARAGE_ADMIN_API_URL   default http://garage:3903
#   GARAGE_NODE_ZONE       default dc1
#   GARAGE_NODE_CAPACITY   default 10737418240 (10 GiB)
#   S3_BUCKET              default granate-media
#
# Not meant to be executed directly:
#   sh configs/garage/provision.sh   # would fail — source it instead
# =============================================================================

GARAGE_ADMIN_API_URL="${GARAGE_ADMIN_API_URL:-http://garage:3903}"
GARAGE_NODE_ZONE="${GARAGE_NODE_ZONE:-dc1}"
GARAGE_NODE_CAPACITY="${GARAGE_NODE_CAPACITY:-10737418240}"
S3_BUCKET="${S3_BUCKET:-granate-media}"

# _gapi METHOD PATH [BODY] — call the admin API, print the response body
_gapi() {
    _method="$1"; _path="$2"; _body="${3:-}"
    if [ -n "$_body" ]; then
        curl -sS -X "$_method" -H "Authorization: Bearer $GARAGE_ADMIN_TOKEN" \
            -d "$_body" "$GARAGE_ADMIN_API_URL$_path"
    else
        curl -sS -H "Authorization: Bearer $GARAGE_ADMIN_TOKEN" \
            "$GARAGE_ADMIN_API_URL$_path"
    fi
}

# _gapi_code METHOD PATH [BODY] — call the admin API, print only the status code
_gapi_code() {
    _method="$1"; _path="$2"; _body="${3:-}"
    if [ -n "$_body" ]; then
        curl -sS -o /dev/null -w '%{http_code}' -X "$_method" \
            -H "Authorization: Bearer $GARAGE_ADMIN_TOKEN" \
            -d "$_body" "$GARAGE_ADMIN_API_URL$_path"
    else
        curl -sS -o /dev/null -w '%{http_code}' \
            -H "Authorization: Bearer $GARAGE_ADMIN_TOKEN" \
            "$GARAGE_ADMIN_API_URL$_path"
    fi
}

# _gapi_wait CODE PATH RETRIES — poll until the endpoint returns CODE
_gapi_wait() {
    _code="$1"; _path="$2"; _retries="${3:-60}"; _i=0
    while [ "$(_gapi_code GET "$_path")" != "$_code" ]; do
        _i=$((_i + 1))
        if [ "$_i" -ge "$_retries" ]; then
            echo "garage-init: $_path not returning $_code after $((_retries * 2))s" >&2
            return 1
        fi
        sleep 2
    done
}

# provision_garage — idempotent. Re-running skips already-provisioned state.
provision_garage() {
    : "${GARAGE_ADMIN_TOKEN:?garage-init: GARAGE_ADMIN_TOKEN must be set}"
    : "${S3_ACCESS_KEY:?garage-init: S3_ACCESS_KEY must be set}"
    : "${S3_SECRET_KEY:?garage-init: S3_SECRET_KEY must be set}"

    # 1. wait for the admin API (up as soon as garage listens; layout may not
    #    be applied yet — /health would stay 503 until step 3 runs)
    _gapi_wait 200 "/v2/GetClusterStatus" || return 1
    echo "  garage: admin API up"

    # 2. node id (single node → the only entry in GetClusterStatus)
    NODE_ID=$(_gapi GET "/v2/GetClusterStatus" |
        sed -nE 's/.*"id": ?"([0-9a-f]{64})".*/\1/p' | head -n1)
    if [ -z "$NODE_ID" ]; then
        echo "garage-init: could not discover node id" >&2
        return 1
    fi

    # 3. layout: single node MUST have a storage role or buckets don't work
    if _gapi GET "/v2/GetClusterLayout" | grep -Eq "\"id\": ?\"$NODE_ID\""; then
        echo "  garage: layout already applied (node $NODE_ID)"
    else
        LAYOUT_VERSION=$(_gapi GET "/v2/GetClusterLayout" |
            sed -nE 's/.*"version": ?([0-9]+).*/\1/p' | head -n1)
        [ -n "$LAYOUT_VERSION" ] || { echo "garage-init: no layout version" >&2; return 1; }
        _gapi POST "/v2/UpdateClusterLayout" \
            "{\"roles\":[{\"id\":\"$NODE_ID\",\"zone\":\"$GARAGE_NODE_ZONE\",\"capacity\":$GARAGE_NODE_CAPACITY,\"tags\":[\"rumman\"]}]}" \
            >/dev/null || return 1
        _gapi POST "/v2/ApplyClusterLayout" \
            "{\"version\":$((LAYOUT_VERSION + 1))}" >/dev/null || return 1
        echo "  garage: layout v$((LAYOUT_VERSION + 1)) applied (zone $GARAGE_NODE_ZONE, capacity $GARAGE_NODE_CAPACITY bytes)"
    fi

    # 4. bucket (409 = already exists — treated as skip)
    case "$(_gapi_code GET "/v2/GetBucketInfo?globalAlias=$S3_BUCKET")" in
        200) echo "  garage: bucket $S3_BUCKET already exists" ;;
        404)
            _gapi POST "/v2/CreateBucket" "{\"globalAlias\":\"$S3_BUCKET\"}" >/dev/null || return 1
            echo "  garage: bucket $S3_BUCKET created" ;;
        *) echo "garage-init: unexpected status checking bucket" >&2; return 1 ;;
    esac
    BUCKET_ID=$(_gapi GET "/v2/GetBucketInfo?globalAlias=$S3_BUCKET" |
        sed -nE 's/.*"id": ?"([0-9a-f]{64})".*/\1/p' | head -n1)
    [ -n "$BUCKET_ID" ] || { echo "garage-init: bucket id not found" >&2; return 1; }

    # 5. S3 key — deterministic ImportKey; .env is the single source for creds
    case "$(_gapi_code GET "/v2/GetKeyInfo?id=$S3_ACCESS_KEY")" in
        200) echo "  garage: key ${S3_ACCESS_KEY} already imported" ;;
        404)
            _gapi POST "/v2/ImportKey" \
                "{\"accessKeyId\":\"$S3_ACCESS_KEY\",\"secretAccessKey\":\"$S3_SECRET_KEY\",\"name\":\"granate\"}" \
                >/dev/null || return 1
            echo "  garage: key ${S3_ACCESS_KEY} imported" ;;
        *) echo "garage-init: unexpected status checking key" >&2; return 1 ;;
    esac

    # 6. map key → bucket read/write (AllowBucketKey is a set, re-run = no-op)
    ALLOW_CODE=$(_gapi_code POST "/v2/AllowBucketKey" \
        "{\"bucketId\":\"$BUCKET_ID\",\"accessKeyId\":\"$S3_ACCESS_KEY\",\"permissions\":{\"read\":true,\"write\":true,\"owner\":false}}")
    if [ "$ALLOW_CODE" != "200" ]; then
        echo "garage-init: AllowBucketKey returned $ALLOW_CODE" >&2
        return 1
    fi
    echo "  garage: key ${S3_ACCESS_KEY} has read+write on $S3_BUCKET"

    # 7. quorum (single node) must be healthy before we call it done
    _gapi_wait 200 "/health" 15 || return 1
    echo "  garage: /health 200 — cluster ready"
    echo "Garage ready:"
    echo "  S3_ENDPOINT  (compose) : http://garage:3900"
    echo "  S3_ENDPOINT  (host)    : http://localhost:${GARAGE_S3_PORT:-3900}"
    echo "  S3_REGION              : ${S3_REGION:-garage}"
    echo "  S3_BUCKET              : $S3_BUCKET"
    echo "  S3_ACCESS_KEY          : $S3_ACCESS_KEY"
    echo "  S3_SECRET_KEY          : ****** (from .env)"
}
