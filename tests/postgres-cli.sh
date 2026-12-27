#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
cd "$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"
[[ ${DOCKER_CONTEXT-default} == default && ${DOCKER_HOST-unix:///var/run/docker.sock} == unix:///* ]] || exit 1
unset DOCKER_CONTEXT "${!SENKETSU_@}"
export DOCKER_HOST=${DOCKER_HOST:-unix:///var/run/docker.sock}
export PATH="${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25:$PATH"
tmp=$(realpath "$(mktemp -d)")
export XDG_DATA_HOME=$tmp/state SENKETSU_ENTRY=hello.main SENKETSU_DASHBOARD=$tmp/public PORT=$((30000 + RANDOM % 10000))
root="$tmp/checkout one"
other="$tmp/checkout two"
projects=()
runner=''
stop() {
    if [[ -n $runner ]]; then kill "$runner" 2>/dev/null || true; wait "$runner" || true; runner=''; fi
}
cleanup() {
    trap '' INT TERM HUP
    stop
    local project
    for project in "${projects[@]}"; do
        docker volume rm "$project-pg" >/dev/null 2>&1 || true
    done
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
trap 'printf "PostgreSQL CLI failed at line %s\n" "$LINENO" >&2; tail -20 "$tmp"/{run.log,cli.log} >&2' ERR
mkdir -p "$SENKETSU_DASHBOARD"
printf '<!doctype html><title>test</title>\n' >"$SENKETSU_DASHBOARD/index.html"
touch "$tmp"/{run.log,cli.log}
for tree in "$root" "$other"; do
    mkdir -p "$tree"/examples/hello/{orders,reports}
    cp -R bin sdk workspace.blood package.lock "$tree"
    cp examples/hello/package.blood "$tree/examples/hello/"
    cp tests/postgres-cli.blood "$tree/examples/hello/main.blood"
    key=$(printf '%s\0' "$tree" "$SENKETSU_ENTRY" migrations | sha256sum)
    project=senketsu-${key:0:16}
    [[ -z $(docker volume ls -q --filter "name=^$project-") ]]
    projects+=("$project")
done
cd "$root"
pg=${projects[0]}-pg
dir=examples/hello/orders
start() {
    bin/senketsu run --watch >>"$tmp/run.log" 2>&1 &
    runner=$!
    local until_ready=$((SECONDS + 150))
    until curl -q --noproxy '*' -fs --max-time 1 "http://127.0.0.1:$PORT/readyz" >/dev/null; do
        kill -0 "$runner" && (( SECONDS < until_ready )) || return 1
        sleep .25
    done
}
cli() { bin/senketsu postgres "$@" 2>>"$tmp/cli.log"; }
migrate() { cli migrate --database orders "$@"; }
sql() { docker exec "$pg" psql -XAtq -U postgres -d "${2-orders}" -v ON_ERROR_STOP=1 -c "$1"; }
reject() {
    local expected=$1
    shift
    if bin/senketsu postgres "$@" >"$tmp/rejected" 2>&1; then echo 'Expected rejection' >&2; return 1; fi
    grep -Fq -- "$expected" "$tmp/rejected" || { tail -8 "$tmp/rejected" >&2; return 1; }
}
refuse() { local reason=$1; shift; reject "$reason" migrate -d orders "$@"; }
step() {
    local version=$1 history=$2 rows=$3 actual
    shift 3
    actual=$(migrate "$@")
    [[ $actual == "version: $version" ]]
    [[ $(sql "SELECT string_agg(version::text,',' ORDER BY version) FROM senketsu_internal.migrations WHERE resource='orders'") == "$history" ]]
    if [[ -z $rows ]]; then
        [[ $(sql "SELECT to_regclass('public.markers') IS NULL") == t ]]
    else
        [[ $(sql "SELECT string_agg(v::text,',' ORDER BY seq) FROM markers") == "$rows" ]]
    fi
}
review() {
    local rc=0
    migrate --set "$1" >"$tmp/review" || rc=$?
    [[ $rc == 2 ]]
    token=$(jq -er '.token | select(test("^[a-f0-9]{64}$"))' "$tmp/review")
}

cli migrate --help | grep -q -- '--review'
reject 'expected a database name' migrate --up
refuse 'exactly one'
refuse 'exactly one' --up --up
refuse 'exactly one' --up --down
refuse 'exactly one' --set 1 --to 2
refuse 'Usage:' --up 2
refuse 'missing value' --down=
refuse 'unsigned' --up=-1
refuse 'unsigned' --to -1
refuse 'bigint' --to 9223372036854775808
refuse 'unsigned' --set -2
refuse 'review token' --down --review invalid
reject 'exactly one' version --database orders --up
reject 'duplicate database' status -d orders -d reports
refuse 'namespace checkout not found' --namespace /missing --up
reject 'expected a database name' migrate -d '../orders' --up
SENKETSU_TARGET=aws refuse 'requires local development' --up
SENKETSU_DB_ORDERS=invalid refuse 'requires local development' --up
DOCKER_HOST=tcp://localhost:1 refuse 'local Docker socket' --up
printf 'SELECT 1/0;\n' >"$dir/4_bad.sql"
start
reject 'database not declared by app' migrate -d undeclared --up
[[ $(cli version -d orders) == 'version: 0' ]]
printf 'CREATE TABLE markers (seq serial, v int UNIQUE); INSERT INTO markers(v) VALUES (1);\n' >"$dir/0001_first name.up.sql"
printf 'DROP TABLE markers;\n' >"$dir/1_other.down.sql"
printf 'INSERT INTO markers(v) VALUES (2);\n' >"$dir/2_second.up.sql"
printf 'DELETE FROM markers WHERE v=2;\n' >"$dir/002_undo.down.sql"
printf 'SELECT 1/0;\n' >"$dir/3.up.sql"
printf 'SELECT 1/0;\n' >"$dir/3x_invalid.up.sql"
cli status -d orders | jq -e '.pending==2 and .current.clean == -1 and .migrations[0].down=="1_other.down.sql"' >/dev/null
rm "$dir/3.up.sql" "$dir/3x_invalid.up.sql"
step 1 1 1 --up=1
step 2 1,2 1,2 --up
printf 'INSERT INTO markers(v) VALUES (10);\n' >"$dir/10_more.up.sql"
printf 'DELETE FROM markers WHERE v=10;\n' >"$dir/10_more.down.sql"
cli pending --database=orders | jq -e 'map(.version)==[10]' >/dev/null
[[ $(cli version -d orders) == 'version: 2' ]]
step 10 1,2,10 1,2,10 --up=50
step 10 1,2,10 1,2,10 --up
step 2 1,2 1,2 --down=1
step 10 1,2,10 1,2,10 --to 10
step 2 1,2 1,2 --to=5
step 1 1 1 --to 1
step 2 1,2 1,2 --to 7
step 0 '' '' --down
step 10 1,2,10 1,2,10 --up=0
step 0 '' '' --down=0
step 10 1,2,10 1,2,10 --up
[[ $(sql "SELECT to_regclass('public.markers') IS NULL" reports) == t ]]
[[ $(cli version -d reports) == 'version: 0' ]]
[[ $("$other/bin/senketsu" postgres migrate -d reports --up 2>>"$tmp/cli.log") == 'version: 0' ]]
[[ $(cli version -d orders -n "$other") == 'version: 0' ]]
[[ $(cli version -d orders --namespace "$root") == 'version: 10' ]]

review 37
step 37 1,2,10 1,2,10 --set 37 --review "$token"
refuse 'review changed' --set 37 --review "$token"
[[ $(cli version -d orders) == 'version: 37' ]]
step 37 1,2,10 1,2,10 --up
review 1
refuse 'review changed' --set 2 --review "$token"
reject 'review changed' migrate -d reports --set 1 --review "$token"
sql "ALTER TABLE senketsu_internal.migration_events ADD CONSTRAINT refuse_set CHECK (action <> 'set') NOT VALID"
refuse 'SQLSTATE 23514' --set 1 --review "$token"
[[ $(sql "SELECT count(*) FROM senketsu_internal.migrations WHERE resource='orders'") == 3 ]]
[[ $(cli version -d orders) == 'version: 37' ]]
sql "ALTER TABLE senketsu_internal.migration_events DROP CONSTRAINT refuse_set"
step 1 1 1,2,10 --set 1 --review "$token"
review 10
printf '\n' >>"$dir/2_second.up.sql"
refuse 'review changed' --set 10 --review "$token"
review 10
step 10 1,2,10 1,2,10 --set 10 --review "$token"
[[ $(sql "SELECT count(*) FROM senketsu_internal.migration_events WHERE action='set' AND resource='orders'") == 3 ]]
cp "$dir/2_second.up.sql" "$tmp/before"
printf 'SELECT 1;\n' >"$dir/2_second.up.sql"
refuse 'history changed' --up
refuse 'history changed' --set 0
refuse 'history changed' --down
[[ $(cli version -d orders) == 'version: 10' ]]
cp "$tmp/before" "$dir/2_second.up.sql"
printf 'SELECT 1/0;\n' >"$dir/3_backfill.up.sql"
refuse 'history changed' --up
rm "$dir/3_backfill.up.sql"
mv "$dir/10_more.down.sql" "$tmp/ten"
refuse 'Missing down' --down=1
[[ $(sql "SELECT count(*) FROM senketsu_internal.dirty_migrations") == 0 ]]
printf 'DELETE FROM markers WHERE v=10; SELECT 1/0;\n' >"$dir/10_more.down.sql"
refuse 'SQLSTATE 22012' --down
[[ $(cli version -d orders) == 'version: 2 (dirty)' ]]
[[ $(sql 'SELECT count(*) FROM markers') == 3 ]]
cli status -d orders | jq -e '.current.clean==10 and .current.dirty.filename=="10_more.down.sql"
    and [.migrations[]|select(.pending).version]==[2,10]' >/dev/null
refuse 'is dirty' --up
refuse 'is dirty' --down
review 10
mv "$tmp/ten" "$dir/10_more.down.sql"
refuse 'review changed' --set 10 --review "$token"
review 10
step 10 1,2,10 1,2,10 --set 10 --review "$token"
step 2 1,2 1,2 --down=1
printf 'INSERT INTO markers(v) VALUES (10); SELECT 1/0;\n' >"$dir/10_more.up.sql"
refuse 'SQLSTATE 22012' --up
[[ $(sql "SELECT version || ':' || filename FROM senketsu_internal.dirty_migrations") == '10:10_more.up.sql' ]]
[[ $(sql 'SELECT count(*) FROM markers') == 2 ]]
review 2
stale=$token
step 2 1,2 1,2 --set 2 --review "$token"
refuse 'SQLSTATE 22012' --up
refuse 'review changed' --set 2 --review "$stale"
stop
[[ $(cli version -d orders) == 'version: 10 (dirty)' ]]
refuse 'is dirty' --up
printf 'INSERT INTO markers(v) VALUES (10);\n' >"$dir/10_more.up.sql"
review 2
[[ $(migrate --set 2 --review "$token") == 'version: 2' ]]
[[ $(migrate --up) == 'version: 10' ]]
start
[[ $(sql 'SELECT count(*) FROM markers') == 3 ]]
printf 'SELECT pg_sleep(1); INSERT INTO markers(v) VALUES (11);\n' >"$dir/11_race.up.sql"
migrate --up >"$tmp/first" &
winner=$!
migrate --up >"$tmp/second"
wait "$winner"
[[ $(<"$tmp/first") == 'version: 11' && $(<"$tmp/second") == 'version: 11' ]]
[[ $(sql 'SELECT count(*) FROM markers WHERE v=11') == 1 ]]
printf 'INSERT INTO markers(v) VALUES (12);\n' >"$dir/12_agent.up.sql"
cli mcp -d orders >"$tmp/mcp" <<'EOF'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"postgres_migrate","arguments":{"database":"reports","confirm":true}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"postgres_migrate","arguments":{"database":"orders","confirm":false}}}
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"postgres_migrations","arguments":{"database":"orders"}}}
{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"postgres_migrate","arguments":{"database":"orders","confirm":true}}}
EOF
jq -se 'def body: .result.content[0].text | fromjson;
    ([.[1].result.tools[].name]|sort)==["postgres_migrate","postgres_migrations"]
    and .[2].result.isError and .[3].result.isError and (.[4]|body|.pending==1)
    and (.[5]|body|.version==12 and .steps==1)' "$tmp/mcp" >/dev/null
[[ $(sql 'SELECT count(*) FROM markers WHERE v=12') == 1 ]]
review -1
step 0 '' 1,2,10,11,12 --set -1 --review "$token"
echo 'PostgreSQL CLI: status, reversible migration, reviewed history, contention, restart and MCP passed'
