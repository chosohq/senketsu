#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
export SENKETSU_IMAGE=${1:-senketsu-storefront}
export SENKETSU_NETWORK="sk-provider-$$-$RANDOM"
export SENKETSU_HTTPS_PORT=0
SENKETSU_PKI=$(mktemp -d)
export SENKETSU_PKI
pg=$SENKETSU_NETWORK-pg
redis=$SENKETSU_NETWORK-cache
compose=(docker compose -p "$SENKETSU_NETWORK" -f deploy/secure/compose.yaml --profile migrate)
cleanup() {
    "${compose[@]}" down -v --remove-orphans >/dev/null 2>&1 || true
    docker rm -fv "$pg" "$redis" >/dev/null 2>&1 || true
    docker network rm "$SENKETSU_NETWORK" >/dev/null 2>&1 || true
    rm -rf -- "$SENKETSU_PKI"
}
trap cleanup EXIT
docker network create "$SENKETSU_NETWORK" >/dev/null
"${compose[@]}" build --quiet postgres-provider

ca() {
    openssl req -new -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 \
        -subj "/CN=$1" -keyout "$1.key" -out "$1.crt" \
        -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign'
}
issue() {
    local path=$1 name=$2 ca=$3 usage=$4
    openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
        -subj "/CN=$name" -keyout "$path.key" -out "$path.csr"
    openssl x509 -req -days 1 -in "$path.csr" -CA "$ca.crt" -CAkey "$ca.key" -CAcreateserial \
        -extfile <(printf 'basicConstraints=critical,CA:FALSE\nextendedKeyUsage=%s\nsubjectAltName=DNS:%s\n' "$usage" "$name") \
        -out "$path.crt"
    rm "$path.csr"
}
(
    cd "$SENKETSU_PKI"
    mkdir -m 711 edge owner runtime pg redis
    for root in server callers pg-clients redis-clients; do ca "$root"; done
    issue ingress api.internal server serverAuth
    issue caller smoke callers clientAuth
    issue pg/server postgres.internal server serverAuth
    issue redis/server redis.internal server serverAuth
    issue cache storefront redis-clients clientAuth
    issue runtime/client senketsu_app pg-clients clientAuth
    issue owner/client senketsu_owner pg-clients clientAuth
    for name in ingress cache; do
        cp "$name.crt" "edge/$name.pem"
        openssl pkey -in "$name.key" >>"edge/$name.pem"
    done
    cp callers.crt edge/
    cp server.crt edge/redis-ca.crt
    cp server.crt runtime/ca.crt
    cp server.crt owner/ca.crt
    cp pg-clients.crt pg/ca.crt
    cp redis-clients.crt redis/ca.crt
    printf '%s\n' 'local all postgres trust' 'hostssl orders senketsu_app,senketsu_owner all cert' >pg/pg_hba.conf
    docker run --rm -v "$SENKETSU_PKI:/pki" -w /pki alpine:3.23 sh -ec '
        chown 65531:65531 edge/*
        chown 65532:65532 owner/* runtime/*
        chown 70:70 pg/*
        chown 999:1000 redis/*
    '
)

docker run -d --name "$pg" --network "$SENKETSU_NETWORK" --network-alias postgres.internal \
    -v "$SENKETSU_PKI/pg:/pki:ro" -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine \
    -c ssl=on -c ssl_min_protocol_version=TLSv1.2 -c ssl_cert_file=/pki/server.crt \
    -c ssl_key_file=/pki/server.key -c ssl_ca_file=/pki/ca.crt -c hba_file=/pki/pg_hba.conf >/dev/null
docker run -d --name "$redis" --network "$SENKETSU_NETWORK" --network-alias redis.internal \
    -v "$SENKETSU_PKI/redis:/pki:ro" redis:7-alpine redis-server --port 0 --tls-port 6379 \
    --tls-cert-file /pki/server.crt --tls-key-file /pki/server.key --tls-ca-cert-file /pki/ca.crt \
    --tls-auth-clients yes >/dev/null

admin() { docker exec -i "$pg" psql -X -v ON_ERROR_STOP=1 -U postgres "$@"; }
deadline=$((SECONDS+45))
until admin -Atqc 'SHOW listen_addresses' 2>/dev/null | grep -q .; do
    (( SECONDS < deadline )) || { docker logs "$pg"; exit 1; }
    sleep .25
done
admin <deploy/secure/bootstrap.sql >/dev/null
"${compose[@]}" up --no-build -d --wait --wait-timeout 40 migration-provider
"${compose[@]}" run --no-deps --rm migrate
"${compose[@]}" run --no-deps --rm migrate
"${compose[@]}" rm -sf migration-provider
admin -d orders -Atqc "SELECT NOT paused AND to_regclass('senketsu_delivery_history') IS NULL
    FROM senketsu_subscriptions WHERE topic='order-placed' AND name='issue-receipt'" | grep -qx t
admin -d orders <deploy/secure/grants.sql >/dev/null
checksum=$(sha256sum examples/storefront/migrations/1_orders.up.sql | cut -d' ' -f1)
admin -d orders -Atqc "SELECT checksum FROM senketsu_internal.migrations WHERE resource='orders' AND version=1" |
    grep -Fxq "$checksum"
"${compose[@]}" up --no-build -d --wait --wait-timeout 40 storefront
port=$("${compose[@]}" port edge 8443)
port=${port##*:}
client=(curl -q -sS --max-time 10 --noproxy '*' --resolve "api.internal:$port:127.0.0.1" --cacert "$SENKETSU_PKI/server.crt")
api() {
    "${client[@]}" --cert "$SENKETSU_PKI/caller.crt" --key "$SENKETSU_PKI/caller.key" \
        "https://api.internal:$port$1" "${@:2}"
}
deadline=$((SECONDS+30))
until api /readyz -f >/dev/null 2>&1; do
    (( SECONDS < deadline )) || { "${compose[@]}" logs --tail 10; exit 1; }
    sleep .25
done
if "${client[@]}" -o /dev/null "https://api.internal:$port/readyz" 2>/dev/null; then
    echo "Ingress accepted a client without a certificate" >&2
    exit 1
fi
if "${client[@]}" --cert "$SENKETSU_PKI/cache.crt" --key "$SENKETSU_PKI/cache.key" \
    "https://api.internal:$port/readyz" -o /dev/null 2>/dev/null; then
    echo "Ingress accepted a certificate from the cache trust domain" >&2
    exit 1
fi
[[ $(api /dev/catalog -o /dev/null -w '%{http_code}') == 404 ]]
api /orders -f --json '{"shopper":"fixture","total":4100,"currency":"IDR"}' | jq -e '.id == 1' >/dev/null
api /orders/1 -f | jq -e '.total == 4100' >/dev/null
api /orders/1 -f | jq -e '.total == 4100' >/dev/null
docker run --rm --network "$SENKETSU_NETWORK" \
    -v "$SENKETSU_PKI/server.crt:/ca.crt:ro" -v "$SENKETSU_PKI/cache.crt:/client.crt:ro" \
    -v "$SENKETSU_PKI/cache.key:/client.key:ro" redis:7-alpine \
    redis-cli --tls -h redis.internal --cacert /ca.crt --cert /client.crt --key /client.key \
    -e --json MGET senketsu:sessions:orders:1 orders:1 |
    jq -e 'length == 2 and .[1] == null and (.[0] | fromjson | .total == 4100)' >/dev/null
for _ in {1..50}; do
    if api /receipts/1 -f >/dev/null 2>&1; then break; fi
    sleep .1
done
api /receipts/1 -f | jq -e '.id == 1' >/dev/null
receipt=$(printf '1.json' | sha256sum | cut -d' ' -f1)
"${compose[@]}" exec -T storefront test -f "/data/sha256/invoices.$receipt.obj"
admin -d orders -Atqc "
    SELECT count(*) > 0 AND bool_and(ssl AND client_dn = '/CN=senketsu_app')
    FROM pg_stat_ssl JOIN pg_stat_activity USING(pid) WHERE usename = 'senketsu_app'
" | grep -qx t
admin -d orders -Atqc "
    SELECT NOT has_schema_privilege('senketsu_app','public','CREATE')
       AND NOT has_schema_privilege('senketsu_app','senketsu_internal','USAGE')
       AND NOT has_table_privilege('senketsu_app','orders','DELETE')
       AND NOT EXISTS (SELECT FROM pg_stat_activity WHERE usename = 'senketsu_owner')
" | grep -qx t
printf 'External providers: mTLS ingress and backends, identity separation, schema replay, cache and receipt passed\n'
