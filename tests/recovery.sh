#!/usr/bin/env bash
set -euo pipefail
umask 077

die() { printf 'Recovery: %s\n' "$1" >&2; exit 1; }
(( $# <= 2 )) || die 'usage: bash tests/recovery.sh [candidate-image [previous-image]]'
seconds=${SENKETSU_SOAK_SECONDS-10}
[[ $seconds =~ ^[1-9][0-9]{0,2}$ && $seconds -le 300 ]] || die 'SENKETSU_SOAK_SECONDS must be 1..300'
[[ ${DOCKER_HOST:-$(docker context inspect -f '{{.Endpoints.docker.Host}}')} == unix://* ]] ||
    die 'use a local Linux Docker daemon'
image() { docker image inspect -f '{{.Id}}' -- "$1"; }
candidate=$(image "${1-senketsu-storefront}")
net=sk-recovery-$(openssl rand -hex 10)
app=$net-app
redis=$net-cache
pg=$net-source
volume=$net-invoices
scratch=$(mktemp -d)
cleanup() {
    trap '' INT TERM HUP
    docker rm -fv "$app" "$redis" "$net-source" "$net-restored" >/dev/null 2>&1 || true
    docker volume rm "$net-invoices" "$net-restored" >/dev/null 2>&1 || true
    docker network rm "$net" >/dev/null 2>&1 || true
    docker image rm "$net:previous" "$net:source" >/dev/null 2>&1 || true
    rm -rf -- "$scratch"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
trap 'printf "Recovery failed at line %s\n" "$LINENO" >&2' ERR

if (( $# == 2 )); then
    previous=$(image "$2")
    [[ $candidate != "$previous" ]] || die 'supply distinct images for rollback'
else
    docker image tag "$candidate" "$net:source"
    printf '{"max_total":10000,"currencies":["IDR"]}\n' >"$scratch/checkout.json"
    docker build --network none -q -t "$net:previous" -f - "$scratch" >/dev/null <<EOF
FROM $net:source
COPY --chmod=0444 checkout.json /app/examples/storefront/checkout.json
EOF
    previous=$(image "$net:previous")
fi
printf 'Recovery: previous %s, candidate %s\n' "$previous" "$candidate"
docker network create --internal "$net" >/dev/null
POSTGRES_PASSWORD=$(openssl rand -hex 24)
export POSTGRES_PASSWORD
export SENKETSU_CACHE_SESSIONS="redis://$redis:6379/0"
isolated=(--read-only --cap-drop=ALL --security-opt=no-new-privileges)

postgres() {
    docker run -d --name "$pg" --network "$net" -e POSTGRES_PASSWORD -e POSTGRES_DB=orders \
        postgres:17-alpine >/dev/null
    local deadline=$((SECONDS+45))
    until docker exec "$pg" pg_isready -qh 127.0.0.1 -U postgres -d orders; do
        (( SECONDS < deadline )) || die 'database not ready'
        sleep .25
    done
    export SENKETSU_DB_ORDERS="postgres://postgres:$POSTGRES_PASSWORD@$pg/orders?sslmode=disable"
}
sql() { docker exec "$pg" psql -X -v ON_ERROR_STOP=1 -U postgres -d orders -Atqc "$1"; }
restore() {
    docker exec -i "$pg" pg_restore --single-transaction --exit-on-error -U postgres -d orders "$@" \
        <"$scratch/orders.dump"
}
cache() {
    docker run -d --network "$net" --name "$redis" redis:7-alpine \
        redis-server --save '' --appendonly no >/dev/null
}
api() { curl -q --noproxy '*' --max-time 6 -fsS "$base$1" "${@:2}"; }
status() { curl -q --noproxy '*' --max-time 6 -sS -o /dev/null -w '%{http_code}' "$base$1" "${@:2}"; }
ready() {
    local deadline=$((SECONDS+30)) address
    address=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$app")
    [[ $address =~ ^[0-9.]+$ ]] || die 'no local bridge address'
    base="http://$address:9400"
    until [[ $(api /readyz 2>/dev/null) == ready ]]; do
        [[ $(docker inspect -f '{{.State.Running}}' "$app") == true ]] || die 'storefront exited'
        (( SECONDS < deadline )) || die 'storefront not ready'
        sleep .25
    done
}
start() {
    docker run -d --name "$app" --network "$net" "${isolated[@]}" -v "$volume:/data:${2-rw}" \
        -e SENKETSU_DB_ORDERS -e SENKETSU_CACHE_SESSIONS "$1" >/dev/null
    [[ $(docker inspect -f '{{.Image}}' "$app") == "$1" ]] || die 'wrong image'
    ready
}
drain() {
    docker stop --time 12 "$app" >/dev/null
    [[ $(docker inspect -f '{{.State.ExitCode}}' "$app") == 0 ]] || die 'shutdown did not drain'
}
stop() {
    drain
    docker rm "$app" >/dev/null
}
storage() {
    docker run --rm -i --network none "${isolated[@]}" -v "$volume:/data:$1" \
        --entrypoint "$2" "$candidate" "${@:3}"
}
manifest() { storage ro sh -ec 'sha256sum /data/invoices.*.obj'; }
create() {
    local body code
    body=$(jq -cn --argjson id "$1" --argjson total "$2" '{shopper:"drill-\($id)",total:$total,currency:"IDR"}')
    code=$(curl -q --noproxy '*' -sS --max-time 6 "$base/orders" --json "$body" \
        -o "$scratch/$1" -w '%{http_code}')
    [[ $code == 201 ]] || die 'order creation failed'
    jq -e --argjson id "$1" --argjson body "$body" '. == $body + {id:$id,status:"placed"}' "$scratch/$1" >/dev/null
}
verify() {
    local deadline=$((SECONDS+20))
    api "/orders/$1" | cmp "$scratch/$1" -
    until api "/receipts/$1" >"$scratch/receipt" 2>/dev/null; do
        (( SECONDS < deadline )) || die 'receipt not delivered'
        sleep .2
    done
    cmp "$scratch/$1" "$scratch/receipt"
}
wait_queue() {
    local deadline=$((SECONDS+20))
    until [[ $(sql "SELECT count(*) FROM senketsu_deliveries $1") == "$2" ]]; do
        (( SECONDS < deadline )) || die 'delivery state not reached'
        sleep .2
    done
}
policy() {
    if (( fixture )); then
        [[ $(status /orders --json '{"shopper":"limit","total":41000,"currency":"IDR"}') == 422 ]] ||
            die 'previous checkout policy missing'
    fi
}
cached() {
    docker exec "$redis" redis-cli -e --raw GET senketsu:sessions:orders:1 |
        jq -es --slurpfile order "$scratch/1" '. == $order' >/dev/null
}

fixture=$(( $# < 2 ))
postgres
cache
start "$previous"
policy
create 1 7000
verify 1
wait_queue '' 0
stop

start "$candidate"
verify 1
cached
docker stop "$redis" >/dev/null
[[ $(status /readyz) == 503 && $(api /healthz) == alive ]] || die 'wrong cache outage probes'
verify 1
docker start "$redis" >/dev/null
ready
[[ $(docker exec "$redis" redis-cli -e EXISTS senketsu:sessions:orders:1 orders:1) == 0 ]] || die 'cache was not cold'
verify 1
cached
stop
printf 'Verified Redis outage, SQL fallback and cold-cache recovery\n'

start "$candidate" ro
create 2 41000
retry="WHERE topic='order-placed' AND subscription='issue-receipt' AND payload->>'id'='2'
    AND reason='storage' AND attempt>0 AND dead_at IS NULL AND lease_token IS NULL"
wait_queue "$retry" 1
stop
[[ $(sql 'SELECT count(*) FROM orders') == 2 ]] || die 'missing committed order'
manifest >"$scratch/objects"
[[ $(wc -l <"$scratch/objects") == 1 ]] || die 'expected exactly one receipt at backup'
docker exec "$pg" pg_dump -Fc -U postgres orders >"$scratch/orders.dump"
storage ro tar -C /data -cf - . >"$scratch/invoices.tar"
(cd "$scratch" && sha256sum orders.dump invoices.tar >SHA256SUMS)
docker rm -fv "$pg" "$redis" >/dev/null
docker volume rm "$volume" >/dev/null

pg=$net-restored
volume=$net-restored
postgres
cache
[[ $(sql "SELECT to_regclass('orders') IS NULL") == t ]] || die 'restore database not empty'
(cd "$scratch" && sha256sum --check SHA256SUMS)
restore
storage rw tar -C /data -xf - <"$scratch/invoices.tar"
manifest | cmp "$scratch/objects" -
wait_queue "$retry" 1
start "$candidate"
verify 1
verify 2
wait_queue '' 0
stop
manifest >"$scratch/objects"
[[ $(wc -l <"$scratch/objects") == 2 ]] || die 'missing recovered receipt'
printf 'Verified fresh PostgreSQL and volume restores, including a pending retry\n'

restore --data-only --table=senketsu_deliveries
wait_queue "$retry" 1
start "$previous"
policy
wait_queue '' 0
manifest | cmp "$scratch/objects" -
verify 1
verify 2
create 3 8300
verify 3
stop
printf 'Verified image rollback, duplicate delivery without replacement and a new order\n'

start "$candidate"
create 4 41000
verify 4
drain
docker start "$app" >/dev/null
ready
for id in 1 2 3 4; do verify "$id"; done
wait_queue '' 0
timeout -k 3 "$((seconds+10))" python3 -I - "$base" "$seconds" "$scratch" <<'PY'
import concurrent.futures
import http.client
import json
import pathlib
import sys
import time

host, seconds, directory = sys.argv[1:]
orders = [json.loads((pathlib.Path(directory) / str(i)).read_bytes()) for i in range(1, 5)]
routes = [(f"/{kind}/{o['id']}", o) for o in orders for kind in ("orders", "receipts")]
routes.append(("/orders", orders[::-1]))
start = time.monotonic()
deadline = start + int(seconds)

def exercise(offset):
    client = http.client.HTTPConnection(host.removeprefix("http://"), timeout=5)
    count = 0
    worst = 0
    try:
        while time.monotonic() < deadline:
            path, expected = routes[(count + offset) % len(routes)]
            sent = time.monotonic()
            client.request("GET", path)
            response = client.getresponse()
            if response.status != 200 or json.loads(response.read()) != expected:
                raise SystemExit("wrong response during recovery soak")
            worst = max(worst, time.monotonic() - sent)
            count += 1
        if count < len(routes):
            raise SystemExit("incomplete route coverage")
        return count, worst
    finally:
        client.close()

with concurrent.futures.ThreadPoolExecutor(4) as pool:
    results = list(pool.map(exercise, range(4)))
duration = time.monotonic() - start
total = sum(n for n, _ in results)
worst = max(t for _, t in results)
print(f"Soak: {total} checked responses, 4 clients, {duration:.2f}s, {total/duration:.0f}/s, max {worst*1000:.1f}ms")
PY
[[ $(sql 'SELECT count(*) FROM orders') == 4 ]] || die 'unexpected order count'
[[ $(sql 'SELECT count(*) FROM senketsu_deliveries') == 0 ]] || die 'unsettled deliveries'
stop
