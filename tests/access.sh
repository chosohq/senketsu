#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
if [[ $# == 0 ]]; then
    exec unshare --user --map-root-user --net sh -ec 'ip link set lo up; exec bash tests/access.sh isolated'
fi
[[ $# == 1 && $1 == isolated ]]
[[ $(readlink /proc/self/ns/net) != "$(readlink /proc/1/ns/net)" ]]
[[ $(ip -o link show | cut -d: -f2) == ' lo' ]]

tmp=$(mktemp -d)
pid=
cleanup() {
    if [[ -n $pid ]]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" || true
    fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
unset "${!SENKETSU_SECRET_@}" SENKETSU_ADMIN_PREVIOUS_UNTIL
SENKETSU_ENTRY=access.main bin/senketsu build -o "$tmp/access"
cd "$tmp"
export PORT=9511 SENKETSU_DEV=1 SENKETSU_BIND_ALL=1
base=http://127.0.0.1:$PORT
queue=/admin/queue
reader=$(openssl rand -hex 32)
old=$(openssl rand -hex 32)
next=$(openssl rand -hex 32)
printf '%s\n' "$reader" "$old" "$next" 'request-canary' 'Bearer ' >sensitive

invalid() {
    ./access >>audit 2>>errors &
    pid=$!
    local deadline=$((SECONDS+5))
    while kill -0 "$pid" 2>/dev/null; do
        (( SECONDS < deadline )) || { echo 'Invalid access configuration started a server' >&2; exit 1; }
        sleep .05
    done
    local status=0
    wait "$pid" || status=$?
    pid=
    [[ $status == 1 ]]
}
start() {
    ./access >>audit 2>>errors &
    pid=$!
    local deadline=$((SECONDS+10))
    until curl -q --noproxy '*' -fs --max-time 1 "$base/readyz" >/dev/null; do
        kill -0 "$pid"
        (( SECONDS < deadline )) || { echo 'Access server did not start' >&2; exit 1; }
        sleep .05
    done
    ss -ltnH "sport = :$PORT" | grep -Fq "127.0.0.1:$PORT"
}
stop() {
    kill "$pid"
    wait "$pid"
    pid=
}
check() {
    local expected=$1 token=$2 path=$3 status
    shift 3
    status=$(if [[ -n $token ]]; then printf 'Authorization: Bearer %s\n' "$token"; fi |
        curl -q --noproxy '*' -sS --max-time 5 -H @- -D headers -o body -w '%{http_code}' "$base$path" "$@")
    [[ $status == "$expected" ]] || { echo "Expected HTTP $expected, got $status" >&2; exit 1; }
    grep -iq '^Cache-Control: no-store' headers
    cat headers body >>responses
    printf '%s\n' "$status" >>statuses
}

export SENKETSU_SECRET_SERVICE_OPERATIONS__Reader=$reader
export SENKETSU_SECRET_SHARED__Operator=$old
invalid
export SENKETSU_SECRET_SERVICE_OPERATIONS__Operator=$reader
invalid
export SENKETSU_SECRET_SERVICE_OPERATIONS__Operator=$old
./access plan >plan.json
jq -e 'all(.services[].routes[]; .public == false)' plan.json >/dev/null
start
check 401 '' "$queue?token=request-canary" -H 'X-Role: operator'
grep -iq '^WWW-Authenticate: Bearer' headers
check 401 "$next" "$queue"
check 401 "$old" "$queue" -H 'aUThoriZatIon: Bearer request-canary'
check 403 "$old" "$queue" -H 'Origin: https://request-canary.invalid'
check 403 "$reader" "$queue" -H 'X-Role: operator' --data '{"paused":true}'
check 200 "$reader" "$queue"
jq -e '. == {paused:false}' body >/dev/null
check 204 "$old" "$queue" --data '{"paused":true}'
check 200 "$reader" "$queue?request-canary" -H 'X-Actor: request-canary'
jq -e '. == {paused:true}' body >/dev/null
check 400 "$old" "$queue" --data '{"paused":"request-canary"}'
check 404 "$old" "$queue" -X DELETE
check 404 "$old" /admin/request-canary
check 404 "$old" /dev/catalog -H 'X-Senketsu: dashboard'
check 404 "$old" /dev/db -H 'X-Senketsu: dashboard' --data '{}'
stop

export SENKETSU_SECRET_SERVICE_OPERATIONS__Operator=$next
export SENKETSU_SECRET_SERVICE_OPERATIONS__OldOperator=$old
export SENKETSU_ADMIN_PREVIOUS_UNTIL=$(($(date +%s)+4))
start
check 204 "$old" "$queue" --data '{"paused":true}'
check 200 "$next" "$queue"
jq -e '. == {paused:true}' body >/dev/null
while (( $(date +%s) < SENKETSU_ADMIN_PREVIOUS_UNTIL )); do sleep .1; done
check 401 "$old" "$queue" --data '{"paused":false}'
check 200 "$reader" "$queue"
jq -e '. == {paused:true}' body >/dev/null
check 204 "$next" "$queue" --data '{"paused":false}'
check 200 "$reader" "$queue"
jq -e '. == {paused:false}' body >/dev/null
stop

if grep -Fqf sensitive responses audit errors plan.json; then
    echo 'Sensitive data in a response, plan, diagnostic or audit record' >&2
    exit 1
fi
[[ $(grep -cx 'Invalid administrative access configuration' errors) == 2 ]]
jq -es --slurpfile statuses statuses '
    length == ($statuses | length) and
    all(.[]; (keys == ["action","actor","at_ms","decision","method","retiring","role","service"]) and
        .at_ms > 0 and .service == "operations") and
    all(to_entries[]; .value.decision as $d | $statuses[.key] as $s |
        if $s == 401 then $d == "unauthenticated" and .value.actor == "" and .value.role == ""
        elif $s == 403 then ($d == "forbidden" or $d == "invalid_headers")
        elif $s == 404 then $d == "unmatched" and .value.action == ""
        else $d == "allow" end) and
    any(.[]; .decision == "forbidden" and .role == "viewer" and .actor == "monitor" and .action == "update-queue") and
    ([.[] | select(.retiring)] | length == 1 and .[0].actor == "scheduler" and .[0].role == "operator")
' audit >/dev/null
echo 'Administrative roles, secret rotation, default denial and structured audits passed.'
