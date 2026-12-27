#!/usr/bin/env bash
set -euo pipefail
image=${1:-senketsu-storefront}
prefix="senketsu-smoke-$$-$RANDOM"
pg=$prefix-pg
redis=$prefix-redis
app=$prefix-app
volume=$prefix-data
docker network create "$prefix" >/dev/null
cleanup() {
    docker rm -fv "$app" "$pg" "$redis" >/dev/null 2>&1 || true
    docker volume rm "$volume" >/dev/null 2>&1 || true
    docker network rm "$prefix" >/dev/null
}
trap cleanup EXIT
POSTGRES_PASSWORD=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
export POSTGRES_PASSWORD
docker run -d --network "$prefix" --name "$pg" -e POSTGRES_PASSWORD -e POSTGRES_DB=orders postgres:17-alpine >/dev/null
docker run -d --network "$prefix" --name "$redis" redis:7-alpine >/dev/null
deadline=$((SECONDS+45))
until docker exec "$pg" pg_isready -qh 127.0.0.1 -U postgres; do
    (( SECONDS < deadline )) || exit 1
    sleep .25
done
export SENKETSU_DB_ORDERS="postgres://postgres:$POSTGRES_PASSWORD@$pg/orders?sslmode=disable"
export SENKETSU_CACHE_SESSIONS="redis://$redis:6379/0"
docker run -d --network "$prefix" --name "$app" --read-only --cap-drop=ALL \
    --security-opt=no-new-privileges --volume "$volume:/data" --publish 127.0.0.1::9400 \
    -e SENKETSU_DB_ORDERS -e SENKETSU_CACHE_SESSIONS "$image" >/dev/null

api() { curl -q --noproxy '*' --max-time 8 -fsS "$base$1" "${@:2}"; }
ready() {
    local deadline=$((SECONDS+30))
    base="http://$(docker port "$app" 9400/tcp)"
    until api /readyz >/dev/null 2>&1; do
        [[ $(docker inspect -f '{{.State.Running}}' "$app") == true ]] || exit 1
        (( SECONDS < deadline )) || exit 1
        sleep .25
    done
}
ready
[[ $(docker exec "$app" id -u) != 0 ]]
[[ $(curl -qs -o /dev/null -w '%{http_code}' "$base/") == 404 ]]
[[ $(curl -qs -o /dev/null -w '%{http_code}' "$base/dev/catalog") == 404 ]]
api /orders --json '{"shopper":"fixture","total":49000,"currency":"IDR"}' | jq -e '.id == 1' >/dev/null
for _ in {1..50}; do
    if api /receipts/1 >/dev/null 2>&1; then break; fi
    sleep .1
done
api /receipts/1 | jq -e '.total == 49000' >/dev/null
docker stop "$app" >/dev/null
[[ $(docker inspect -f '{{.State.ExitCode}}' "$app") == 0 ]]
docker start "$app" >/dev/null
ready
api /orders/1 | jq -e '.id == 1' >/dev/null
api /receipts/1 | jq -e '.shopper == "fixture"' >/dev/null
if [[ ${SENKETSU_BENCH:-0} == 1 ]]; then
    for route in /orders/1 /orders; do
        wrk -t2 -c16 -d10s --latency "$base$route"
    done
fi
printf 'Nonroot storefront: probes, API-only routing, delivery, graceful shutdown and restart passed\n'
