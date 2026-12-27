#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"
export BLOOD_TOOLCHAIN=local BLOOD_NO_VERDICT_CACHE=1
blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=blood; fi
tmp=$(mktemp -d)
containers=()
owner=''
cleanup() {
    if [[ -n $owner ]]; then kill "$owner" 2>/dev/null || true; wait "$owner" || true; fi
    if (( ${#containers[@]} )); then docker rm -fv "${containers[@]}" >/dev/null; fi
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

"$blood" --frozen build --dev fixtures.main -o "$tmp/owner"
"$blood" --frozen build --dev fixtures.peer.main -o "$tmp/join"
unset SENKETSU_SECURITY_PROFILE SENKETSU_TARGET
export POSTGRES_PASSWORD
POSTGRES_PASSWORD=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
pg=$(docker run --rm -d -p 127.0.0.1::5432 -e POSTGRES_PASSWORD -e POSTGRES_DB=_sdk_test postgres:17-alpine)
containers+=("$pg")
redis=$(docker run --rm -d -p 127.0.0.1::6379 redis:7-alpine)
containers+=("$redis")
ch=$(docker run --rm -d -p 127.0.0.1::8123 -e CLICKHOUSE_SKIP_USER_SETUP=1 \
    clickhouse/clickhouse-server:25.8-alpine@sha256:87e0a5b72f5465b18eacca7c76850e7ff551c9795c50e451f5646299e5e24146)
containers+=("$ch")
deadline=$((SECONDS + 45))
until docker exec "$pg" pg_isready -q -h 127.0.0.1 -U postgres &&
    docker exec "$redis" redis-cli -e ping >/dev/null &&
    docker exec "$ch" clickhouse-client --query 'SELECT 1' >/dev/null 2>&1; do
    (( SECONDS < deadline )) || exit 1
    sleep .25
done
export SENKETSU_DB_SDK_TEST SENKETSU_CACHE_TEST_REDIS SENKETSU_CLICKHOUSE_TEST
SENKETSU_DB_SDK_TEST="postgres://postgres:$POSTGRES_PASSWORD@$(docker port "$pg" 5432/tcp)/_sdk_test?sslmode=disable"
SENKETSU_CACHE_TEST_REDIS="redis://$(docker port "$redis" 6379/tcp)/0"
address=$(docker port "$ch" 8123/tcp)
SENKETSU_CLICKHOUSE_TEST="${address##*:}:${ch:0:12}:fixtures"
"$blood" --frozen test sdk/testing/fixtures_tests.blood sdk/testing/fixture_system_tests.blood --timeout 60

mkdir "$tmp/cache" "$tmp/calls"
echo initial >"$tmp/source"
wait_for_owner() {
    deadline=$((SECONDS + 20))
    until [[ -f $tmp/$1 ]]; do
        kill -0 "$owner" && (( SECONDS < deadline )) || exit 1
        sleep .02
    done
}
exercise() {
    local expected=$1 mode=$2 wait_for=$3
    rm -f "$tmp"/{building,peer,done,token,first-written,peer-written}
    "$tmp/owner" "$tmp" "$mode" &
    owner=$!
    wait_for_owner "$wait_for"
    "$tmp/join" "$tmp"
    wait "$owner"
    owner=''
    [[ $(find "$tmp/calls" -type f | wc -l) == "$expected" ]]
    [[ $(grep -lFx first "$tmp/calls/"* | wc -l) == "$expected" ]]
    if [[ ! -e $tmp/fail ]]; then
        [[ -s $tmp/first-written && -s $tmp/peer-written ]]
        ! cmp -s "$tmp/first-written" "$tmp/peer-written" || exit 1
    fi
}
"$tmp/owner" "$tmp" keep &
owner=$!
wait_for_owner building
kill -KILL "$owner"
wait "$owner" 2>/dev/null || [[ $? == 137 ]]
owner=''
if "$tmp/join" "$tmp"; then exit 1; else [[ $? == 4 ]]; fi
touch "$tmp/fail"
exercise 2 keep building
rm "$tmp/fail"
exercise 3 keep building
exercise 3 keep token
echo edited >"$tmp/source"
exercise 4 purge building
[[ -z $(find "$tmp/cache/instances" -mindepth 1) ]]
[[ $(docker exec "$pg" psql -U postgres -Atc "SELECT count(*) FROM pg_database WHERE datname LIKE 'skf_%'") == 0 ]]
[[ $(docker exec "$ch" clickhouse-client --query "SELECT count() FROM system.databases WHERE startsWith(name, 'skf_')") == 0 ]]
[[ $(docker exec "$redis" redis-cli DBSIZE) == 0 ]]
echo 'Fixture snapshots, concurrent test binaries, failure recovery, cache invalidation and teardown passed'
