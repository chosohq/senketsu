#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"

[[ ${DOCKER_CONTEXT-default} == default && ${DOCKER_HOST-unix:///var/run/docker.sock} == unix:///* ]] ||
    { printf 'Local Docker required\n' >&2; exit 1; }
unset DOCKER_CONTEXT "${!SENKETSU_@}"
export DOCKER_HOST=${DOCKER_HOST:-unix:///var/run/docker.sock}
export PATH="${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25:$PATH"
[[ $(BLOOD_TOOLCHAIN=local blood --version) == 'blood 0.0.25 '* ]] || { printf 'Run bin/senketsu setup first\n' >&2; exit 1; }
tmp=$(realpath "$(mktemp -d)")
export XDG_DATA_HOME=$tmp/state SENKETSU_DASHBOARD=$tmp/public PORT=$((20000 + RANDOM % 10000))
home=$XDG_DATA_HOME/senketsu
a="$tmp/default tree"
b=$tmp/fork-b
c=$tmp/fork-c
projects=()
attached=''

cleanup() {
    trap '' INT TERM HUP
    local checkout project
    if [[ -n $attached ]]; then docker rm -fv "$attached" >/dev/null; fi
    for checkout in "$a" "$b" "$c"; do
        if [[ -f $checkout/bin/senketsu ]] && "$checkout/bin/senketsu" session status | jq -e .active >/dev/null; then
            "$checkout/bin/senketsu" session stop
        fi
    done
    for project in "${projects[@]}"; do
        docker volume ls -q --filter "name=^$project-(pg|redis-sessions)$" | xargs -r docker volume rm >/dev/null
    done
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 1' INT HUP TERM
trap 'printf "Namespace test failed at line %s\n" "$LINENO" >&2' ERR

mkdir -p "$SENKETSU_DASHBOARD" "$home"
printf '<!doctype html><title>fixture</title>\n' >"$SENKETSU_DASHBOARD/index.html"
for checkout in "$a" "$b" "$c"; do
    mkdir "$checkout"
    cp -R bin sdk examples workspace.blood package.lock "$checkout/"
    key=$(printf '%s\0' "$checkout" storefront.main storefront | sha256sum)
    project=senketsu-${key:0:16}
    existing=$(docker volume ls -q --filter "name=^$project-")
    [[ -z $existing ]]
    projects+=("$project")
done
pa=${projects[0]} pb=${projects[1]} pc=${projects[2]}

reject() {
    if "$@" >"$tmp/refused" 2>&1; then printf 'Expected rejection\n' >&2; exit 1; fi
    if grep -q 'namespace-private' "$tmp/refused"; then printf 'Private value leaked\n' >&2; exit 1; fi
}
fork() { "$1/bin/senketsu" namespace fork "$a"; }
start() { "$1/bin/senketsu" session start | jq -er 'select(.state=="running").url'; }
stop() { "$1/bin/senketsu" session stop; }
api() { curl -q --noproxy '*' -fsS --max-time 5 "$@"; }
sql() { docker exec "$1-pg" psql -v ON_ERROR_STOP=1 -U postgres -d orders -XAtqc "$2"; }
redis() { docker exec "$1-redis-sessions" redis-cli -e --raw "${@:2}"; }
order() {
    local url=$1 shopper=$2 id=$3 deadline=$((SECONDS+15))
    api "$url/orders" --json "{\"shopper\":\"$shopper\",\"total\":3100,\"currency\":\"IDR\"}" >"$tmp/$shopper"
    jq -e --argjson id "$id" '.id==$id and .status=="placed"' "$tmp/$shopper" >/dev/null
    until api "$url/receipts/$id" >"$tmp/receipt" 2>/dev/null; do
        (( SECONDS < deadline )) || exit 1
        sleep .2
    done
    cmp "$tmp/receipt" "$tmp/$shopper"
}

for setting in DOCKER_CONTEXT=remote DOCKER_HOST=tcp://example.invalid SENKETSU_SECURITY_PROFILE=external \
    SENKETSU_TARGET=gcp SENKETSU_DATA_MODE=managed SENKETSU_STORAGE=/tmp/other SENKETSU_DB_ORDERS=namespace-private \
    SENKETSU_CACHE_SESSIONS=namespace-private SENKETSU_SERVICE_PEER=namespace-private SENKETSU_ENTRY=../bad; do
    reject env "$setting" bash "$b/bin/namespace" fork "$a"
    reject env "$setting" bash "$b/bin/namespace" smoke
done
reject bash "$b/bin/namespace" smoke //example.invalid
reject bash "$b/bin/namespace" fork "$b"
reject bash "$b/bin/namespace" fork postgres://namespace-private@example.invalid/orders
reject fork "$b"
printf 'changed\n' >>"$b/examples/storefront/migrations/1_orders.up.sql"
reject fork "$b"
grep -q 'migrations differ' "$tmp/refused"
cp "$a/examples/storefront/migrations/1_orders.up.sql" "$b/examples/storefront/migrations/"

url_a=$(start "$a")
reject fork "$b"
grep -q 'busy' "$tmp/refused"
order "$url_a" initial 1
redis "$pa" SET senketsu:sessions:fork-probe original EX 3600 >/dev/null
sql "$pa" "INSERT INTO senketsu_deliveries(topic,subscription,message_id,position,ordering_key,payload,available_at,dead_at)
    VALUES ('order-placed','issue-receipt',100,100,'','{}',now()+interval '1 day',NULL),
           ('order-placed','issue-receipt',101,101,'','{}',now(),now());
    INSERT INTO senketsu_confirmed_acks(topic,subscription,message_id,lease_token) VALUES ('orders','sub',123,987);
    CREATE TABLE senketsu_outbox (payload text); INSERT INTO senketsu_outbox VALUES ('pending')"
stop "$a"
storage=$home/$pa/storage
mkdir "$home/$pa/fork.pending"
reject fork "$b"
grep -q 'incomplete source' "$tmp/refused"
rmdir "$home/$pa/fork.pending"
for checkout in "$a" "$b"; do printf '\n' >>"$checkout/examples/storefront/migrations/1_orders.up.sql"; done
reject fork "$b"
grep -q 'matching applied migrations' "$tmp/refused"
for checkout in "$a" "$b"; do
    cp "$c/examples/storefront/migrations/1_orders.up.sql" "$checkout/examples/storefront/migrations/"
done
ln -s "$home/$pa/postgres-password" "$storage/unsafe"
reject fork "$b"
grep -q 'unsafe object' "$tmp/refused"
rm "$storage/unsafe"
mkdir -p "$home/$pb"
for path in "$home/$pa/run.lock" "$home/$pb/run.lock"; do
    exec 8>>"$path"
    flock -n 8
    reject fork "$b"
    grep -q 'busy' "$tmp/refused"
    exec 8>&-
done
attached=$(docker create --network none -v "$pa-pg:/data:ro" redis:7-alpine true)
reject fork "$b"
grep -q 'attached' "$tmp/refused"
docker rm -v "$attached" >/dev/null
attached=''
docker volume create "$pb-pg" >/dev/null
reject fork "$b"
docker volume rm "$pb-pg" >/dev/null
docker run --rm --network none -v "$pa-redis-sessions:/data" redis:7-alpine \
    mv appendonlydir hold
reject fork "$b"
grep -q 'rolling back' "$tmp/refused"
grep -q 'redis-cli' "$tmp/refused"
[[ -z $(docker volume ls -q --filter "name=^$pb-") && ! -e $home/$pb/storage &&
   ! -e $home/$pb/postgres-password && ! -e $home/$pb/fork.pending ]]
docker run --rm --network none -v "$pa-redis-sessions:/data" redis:7-alpine \
    mv hold appendonlydir

fork "$b"
fork "$c"
reject fork "$b"
grep -q 'not empty' "$tmp/refused"
[[ $(sha256sum "$home"/*/postgres-password | cut -d' ' -f1 | sort -u | wc -l) == 3 ]]
[[ -z $(find "$home" -perm /077 -print -quit) ]]
"$b/bin/senketsu" namespace smoke /orders | jq -e 'length==1 and .[0].shopper=="initial"' >/dev/null
reject bash "$b/bin/namespace" smoke /orders/999
url_b=$(start "$b")
url_c=$(start "$c")
[[ $url_b != "$url_c" ]]
reject fork "$b"
grep -q 'busy' "$tmp/refused"
for project in "$pb" "$pc"; do
    [[ $(sql "$project" 'SELECT count(*) FROM senketsu_deliveries') == 0 ]]
    [[ $(sql "$project" 'SELECT count(*) FROM senketsu_outbox') == 0 ]]
    [[ $(sql "$project" 'SELECT count(*) FROM senketsu_confirmed_acks') == 0 ]]
    [[ $(sql "$project" 'SELECT count(*) FROM senketsu_delivery_history') == 0 ]]
    [[ $(redis "$project" GET senketsu:sessions:fork-probe) == original ]]
    (( $(redis "$project" TTL senketsu:sessions:fork-probe) > 0 ))
done
api "$url_b/receipts/1" | cmp "$tmp/initial" -
api "$url_c/receipts/1" | cmp "$tmp/initial" -
order "$url_b" branch-b 2
order "$url_c" branch-c 2
redis "$pb" SET senketsu:sessions:fork-probe changed >/dev/null
[[ $(redis "$pc" GET senketsu:sessions:fork-probe) == original ]]
api "$url_b/receipts/2" | cmp "$tmp/branch-b" -
api "$url_c/receipts/2" | cmp "$tmp/branch-c" -
stop "$b"
stop "$c"
url_a=$(start "$a")
[[ $(sql "$pa" 'SELECT count(*) FROM senketsu_deliveries') == 2 ]]
[[ $(sql "$pa" 'SELECT count(*) FROM senketsu_outbox') == 1 ]]
[[ $(sql "$pa" 'SELECT count(*) FROM senketsu_confirmed_acks') == 1 ]]
[[ $(redis "$pa" GET senketsu:sessions:fork-probe) == original ]]
api "$url_a/orders" | jq -e 'length==1 and .[0].shopper=="initial"' >/dev/null
stop "$a"
printf 'Namespaces: stopped forks, rollback, isolated SQL/Redis/objects, empty queues and checkout smoke passed\n'
