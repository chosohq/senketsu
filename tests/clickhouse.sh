#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"

export BLOOD_TOOLCHAIN=local BLOOD_NO_VERDICT_CACHE=1
blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=blood; fi
[[ $("$blood" --version) == 'blood 0.0.25 '* ]] || { echo 'Run bin/senketsu setup first' >&2; exit 1; }

network='' container=''
cleanup() {
    if [[ -n $container ]]; then docker rm -fv "$container" >/dev/null || true; fi
    if [[ -n $network ]]; then docker network rm "$network" >/dev/null; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

network=$(docker network create "senketsu-clickhouse-$$-$RANDOM")
container=$(docker run -d --network "$network" -p 127.0.0.1::8123 -e CLICKHOUSE_SKIP_USER_SETUP=1 \
    clickhouse/clickhouse-server:25.8-alpine@sha256:87e0a5b72f5465b18eacca7c76850e7ff551c9795c50e451f5646299e5e24146)
host=${container:0:12}
database="ch_test_$host"
ready() {
    local deadline=$((SECONDS + 45))
    address=$(docker port "$container" 8123/tcp)
    [[ $address =~ ^127\.0\.0\.1:[0-9]+$ ]]
    until [[ $(curl -qfs --noproxy '*' --max-time 2 --data-binary 'SELECT hostName()' "http://$address/") == "$host" ]]; do
        (( SECONDS < deadline )) || { echo 'ClickHouse did not become ready' >&2; exit 1; }
        sleep .5
    done
}
ready
docker exec "$container" clickhouse-client --query "CREATE DATABASE $database"
SENKETSU_CLICKHOUSE_TEST="${address##*:}:$host:install" "$blood" --frozen test -k clickhouse --timeout 60
docker restart "$container" >/dev/null
ready
SENKETSU_CLICKHOUSE_TEST="${address##*:}:$host:recover" "$blood" --frozen test -k 'clickhouse disposable' --timeout 60
actual=$(docker exec "$container" clickhouse-client --database "$database" \
    --query 'SELECT seq, version, dirty FROM schema_migrations ORDER BY seq')
[[ $actual == $'1\t2\t1\n2\t2\t0\n3\t10\t1\n4\t10\t0\n5\t11\t1\n6\t11\t0\n7\t12\t1\n8\t12\t0' ]]
echo 'ClickHouse migration lifecycle passed'
