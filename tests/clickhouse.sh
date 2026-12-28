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
SENKETSU_CLICKHOUSE_TEST="${address##*:}:$host:install" python3 tests/clickhouse.py "$blood"
deadline=$((SECONDS + 5))
while [[ $(docker exec "$container" clickhouse-client --query \
    "SELECT count() FROM system.processes WHERE startsWith(query_id, 'senketsu-')") != 0 ]]; do
    (( SECONDS < deadline )) || { echo 'ClickHouse read still running after stream release' >&2; exit 1; }
    sleep .1
done
docker exec "$container" clickhouse-client --query 'SYSTEM FLUSH LOGS'
reads=$(docker exec "$container" clickhouse-client --query "
    SELECT query_id, countIf(type='QueryStart'), countIf(type='QueryFinish'),
        countIf(type='ExceptionWhileProcessing' AND exception_code=394), count()
    FROM system.query_log WHERE startsWith(query_id, 'senketsu-')
    GROUP BY query_id ORDER BY query_id")
printf '%s\n' "$reads"
[[ $reads == $'senketsu-cancel\t1\t0\t1\t2\nsenketsu-complete\t1\t1\t0\t2\nsenketsu-decode\t1\t0\t1\t2\nsenketsu-drop\t1\t0\t1\t2\nsenketsu-first\t1\t0\t1\t2\nsenketsu-many\t1\t0\t1\t2' ]]
echo 'ClickHouse streaming, read cancellation and single execution passed'
writes=$(docker exec "$container" clickhouse-client --query "
    SELECT query_id, countIf(type='QueryStart'), countIf(type='QueryFinish'), count()
    FROM system.query_log
    WHERE query_id IN ('ch-typed-stream','ch-statement','ch-batch','ch-unused-exec','ch-unused-insert','lost-exec','lost-insert')
    GROUP BY query_id ORDER BY query_id")
printf '%s\n' "$writes"
[[ $writes == $'ch-batch\t1\t1\t2\nch-statement\t1\t1\t2\nch-typed-stream\t1\t1\t2\nlost-exec\t1\t1\t2\nlost-insert\t1\t1\t2' ]]
echo 'ClickHouse typed requests, lazy writes, server counters and lost-reply non-replay passed'
docker restart "$container" >/dev/null
ready
SENKETSU_CLICKHOUSE_TEST="${address##*:}:$host:recover" "$blood" --frozen test -k 'clickhouse disposable' --timeout 60
actual=$(docker exec "$container" clickhouse-client --database "$database" \
    --query 'SELECT seq, version, dirty FROM schema_migrations ORDER BY seq')
[[ $actual == $'1\t2\t1\n2\t2\t0\n3\t10\t1\n4\t10\t0\n5\t11\t1\n6\t11\t0\n7\t12\t1\n8\t12\t0' ]]
echo 'ClickHouse migration lifecycle passed'
