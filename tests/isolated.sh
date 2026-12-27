#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
source tests/external.sh
export SENKETSU_PROJECT=$SENKETSU_NETWORK SENKETSU_LAYOUT=split SENKETSU_TARGET=self-hosted
layout=deploy/isolated
builds=()
finish() {
    cleanup
    if (( ${#builds[@]} )); then docker image rm "${builds[@]}" >/dev/null; fi
}
trap finish EXIT
trap 'printf "Isolated workload test failed at line %s\n" "$LINENO" >&2' ERR
scratch=$SENKETSU_PKI
pack() {
    local dest=$1
    shift
    bin/senketsu package build "$scratch/catalog.json" "$layout/topology.json" development "$dest" --entries "$layout/entries.json" "$@"
    mapfile -t -O "${#builds[@]}" builds <"$dest/images"
    images "$dest"
}
images() {
    SENKETSU_API_IMAGE=$(jq -er '.api.image' "$1/images.json")
    SENKETSU_WORKER_IMAGE=$(jq -er '.worker.image' "$1/images.json")
    export SENKETSU_API_IMAGE SENKETSU_WORKER_IMAGE
    [[ $SENKETSU_API_IMAGE != "$SENKETSU_WORKER_IMAGE" ]]
}
reject() {
    if "$@" >"$scratch/refusal" 2>&1; then printf 'Expected rejection: %s\n' "$1" >&2; exit 1; fi
}
db() {
    local service=$1
    shift
    "${compose[@]}" exec -T -e PGSSLMODE=disable "$service" psql -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p 6432 -d orders -Atqc "$1"
}
connect_api() {
    port=$("${compose[@]}" port edge 8443)
    port=${port##*:}
    client=(curl -q -sS --max-time 10 --noproxy '*' --resolve "api.internal:$port:127.0.0.1" --cacert "$scratch/server.crt")
    local deadline=$((SECONDS+35))
    until api /readyz -f >/dev/null 2>&1; do
        (( SECONDS < deadline )) || { "${compose[@]}" logs --tail 6 storefront; exit 1; }
        sleep .25
    done
}
submit() {
    api /orders -f --json '{"shopper":"split-fixture","total":7500,"currency":"GBP"}' >"$scratch/order"
    order=$(jq -er '.id' "$scratch/order")
}
receipt_ready() {
    local deadline=$((SECONDS+35))
    until api "/receipts/$order" -f 2>/dev/null | cmp -s "$scratch/order" -; do
        (( SECONDS < deadline )) || { "${compose[@]}" logs --tail 6 worker; exit 1; }
        sleep .25
    done
}
SENKETSU_ENTRY=storefront.api.main bin/senketsu plan >"$scratch/catalog.json"
"${compose[@]}" down
(
    cd "$scratch"
    mkdir -m 711 api worker
    for name in api worker; do
        issue "$name/client" "senketsu_$name" pg-clients clientAuth
        cp server.crt "$name/ca.crt"
    done
    docker run --rm -v "$scratch:/pki" -w /pki alpine:3.23 sh -ec '
        chown 65532:65532 api/* worker/*
        chmod 0400 api/* worker/*
        printf "%s\n" "hostssl orders senketsu_api,senketsu_worker all cert" >>pg/pg_hba.conf'
)
admin -d orders <"$layout/roles.sql" >/dev/null
admin -d orders <"$layout/grants.sql" >/dev/null
admin -d orders -Atqc 'SELECT pg_reload_conf()' | grep -qx t
if [[ -n ${SPLIT_TEST_IMAGES:-} ]]; then images "$SPLIT_TEST_IMAGES"; else pack "$scratch/hosted"; fi
compose+=(-f "$layout/compose.yaml")
reject env SENKETSU_DATA_MODE=managed bin/senketsu deploy self-hosted plan
reject env SENKETSU_WORKER_IMAGE="$SENKETSU_API_IMAGE" bin/senketsu deploy self-hosted plan
bin/senketsu deploy self-hosted up
connect_api
api /receipts/1 -f | jq -e '.id == 1' >/dev/null
db postgres-provider 'SELECT current_user' | grep -qx senketsu_api
db worker-postgres 'SELECT current_user' | grep -qx senketsu_worker
for sql in 'SELECT * FROM orders' 'SELECT * FROM reports' 'UPDATE senketsu_deliveries SET payload=NULL WHERE false' \
    'DELETE FROM senketsu_cron WHERE false' 'INSERT INTO senketsu_deliveries DEFAULT VALUES'; do
    reject db worker-postgres "$sql"
    grep -q 'permission denied' "$scratch/refusal"
done
for sql in 'SELECT * FROM senketsu_deliveries' 'DELETE FROM senketsu_deliveries WHERE false' \
    'UPDATE senketsu_deliveries SET attempt=0 WHERE false'; do
    reject db postgres-provider "$sql"
    grep -q 'permission denied' "$scratch/refusal"
done
api_id=$("${compose[@]}" ps -q storefront)
worker_id=$("${compose[@]}" ps -q worker)
docker exec "$worker_id" /app/app health
reject docker run --rm --network none --read-only -e SENKETSU_WORKER_CHECK=1 "$SENKETSU_WORKER_IMAGE" health
[[ $(docker inspect -f '{{.HostConfig.NetworkMode}}' "$api_id") != "$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$worker_id")" ]]
docker inspect "$worker_id" | jq -e '.[0] | all(.Config.Env[]; test("^(SENKETSU_CACHE_|SENKETSU_SECRET_)") | not)
    and any(.Mounts[]; .Destination=="/data" and .RW)' >/dev/null
docker inspect "$api_id" | jq -e '.[0] | any(.Mounts[]; .Destination=="/data" and (.RW|not))' >/dev/null
reject docker run --rm --volumes-from "$api_id" --user 65532:65532 alpine:3.23 touch /data/sha256/forbidden
grep -qi 'read-only' "$scratch/refusal"
reject docker run --rm --network "container:$worker_id" redis:7-alpine redis-cli -e -p 6380 PING
"${compose[@]}" stop worker
submit
[[ $(api "/receipts/$order" -o /dev/null -w '%{http_code}') == 404 ]]
admin -d orders -Atqc 'SELECT count(*) FROM senketsu_deliveries' | grep -qx 1
"${compose[@]}" stop storefront
"${compose[@]}" start worker
deadline=$((SECONDS+25))
until [[ $(admin -d orders -Atqc 'SELECT count(*) FROM senketsu_deliveries') == 0 ]]; do
    (( SECONDS < deadline )) || { "${compose[@]}" logs --tail 6 worker; exit 1; }
    sleep .2
done
"${compose[@]}" start storefront
connect_api
receipt_ready
submit
receipt_ready
"${compose[@]}" down --volumes
"${compose[@]}" up --no-build -d --wait --wait-timeout 60 storefront
connect_api
submit
[[ $(api "/receipts/$order" -o /dev/null -w '%{http_code}') == 404 ]]
SENKETSU_WORKERS=2 bin/senketsu deploy self-hosted up
[[ $("${compose[@]}" ps -q worker | wc -l) == 2 ]]
receipt_ready
printf 'Split self-hosting: separate mTLS identities, denied cross-role SQL, read-only receipts and independent restarts passed\n'
