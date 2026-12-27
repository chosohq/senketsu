#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"
[[ ${DOCKER_CONTEXT-default} == default && ${DOCKER_HOST-unix:///var/run/docker.sock} == unix:///* ]] || exit 1
unset DOCKER_CONTEXT "${!SENKETSU_@}" ENCORE_INFRA_CONFIG_PATH ENCORE_RUNTIME_CONFIG ENCORE_RUNTIME_CONFIG_PATH
export DOCKER_HOST=${DOCKER_HOST:-unix:///var/run/docker.sock}
export PATH="${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25:$PATH"
tmp=$(mktemp -d)
a=$tmp/a b=$tmp/b pid='' held='' projects=()
export XDG_DATA_HOME=$tmp/state SENKETSU_DASHBOARD=$tmp/ui SENKETSU_ENTRY=events.main SENKETSU_PUBSUB=1
export SENKETSU_PUBSUB_ORDERED=order.created
export SENKETSU_PUBSUB_CAPTURE='{"order.created":{"fields":["number","extra"],"attributes":["region","kind"],"ordering_key":true}}'
mkdir "$SENKETSU_DASHBOARD"
printf '<title>disposable</title>' >"$SENKETSU_DASHBOARD/index.html"
stop() {
    if [[ -n $pid ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; pid=''; fi
}
cleanup() {
    trap '' INT TERM HUP
    if [[ -n $held ]]; then kill "$held" 2>/dev/null || true; fi
    stop
    for p in "${projects[@]}"; do
        docker rm -f "$p" >/dev/null 2>&1 || true
        docker volume rm "$p" >/dev/null 2>&1 || true
    done
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
trap 'printf "Pub/Sub failed at line %s\n" "$LINENO" >&2' ERR
git clone -q --shared --no-checkout . "$a"
git -C "$a" worktree add -q --no-checkout --detach "$b" HEAD
for app in "$a" "$b"; do
    mkdir -p "$app/examples" "$app/cli"
    cp -R bin sdk package.lock workspace.blood "$app"
    cp -R cli/pubsub "$app/cli"
    cp -R tests/pubsub "$app/examples/events"
    key=$(printf '%s\0' "$app" "$SENKETSU_ENTRY" orders | sha256sum)
    project=senketsu-${key:0:16}-pg
    ! docker volume inspect "$project" >/dev/null 2>&1 || exit 1
    ! docker inspect "$project" >/dev/null 2>&1 || exit 1
    projects+=("$project")
done
pg=${projects[0]}
sql() { docker exec "$pg" psql -v ON_ERROR_STOP=1 -U postgres -d events -XAtqc "$1"; }
start() {
    local deadline=$((SECONDS+180))
    : >"$tmp/out"
    "$1/bin/senketsu" run >"$tmp/out" 2>&1 &
    pid=$!
    until grep -q '^operator fixture ready' "$tmp/out"; do
        if ! kill -0 "$pid" || (( SECONDS > deadline )); then tail -20 "$tmp/out"; exit 1; fi
        sleep .25
    done
}
psub() { "$a/bin/senketsu" pubsub "$@"; }
reject() {
    if "$@" >"$tmp/refused" 2>&1; then printf 'Expected refusal\n' >&2; exit 1; fi
    if grep -q 'operator-private' "$tmp/refused"; then exit 1; fi
}
worker() {
    SENKETSU_DB_EVENTS="postgres://postgres:$(<"$XDG_DATA_HOME/senketsu/${pg%-pg}/postgres-password")@$(docker port "$pg" 5432/tcp)/events?sslmode=disable" \
        "$tmp/events" "$@"
}
create() {
    psub publish order.created "{\"number\":$1,\"extra\":{\"secret\":\"operator-private\"},\"secret\":\"operator-private\"}" \
        --attr kind=live --attr region="$2" --attr notes=operator-private --ordering-key k --confirm | jq -er .id
}
namespace() { "$1/bin/senketsu" status | jq -er .namespace; }
mcp() {
    {
        printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"local","version":"1"}}}' \
            '{"jsonrpc":"2.0","method":"notifications/initialized"}' '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
        jq -c '{jsonrpc:"2.0",id:(input_line_number+2),method:"tools/call",params:{name:("pubsub_"+.[0]),arguments:.[1]}}'
    } | "$a/bin/senketsu" mcp --pubsub -n "$ns" "$@" >"$tmp/rpc"
    ! grep -q 'operator-private' "$tmp/rpc" || exit 1
    jq -es '.[1].result.tools|length==8 and all(.name|startswith("pubsub_"))' "$tmp/rpc" >/dev/null
    jq -cs '.[2:]|map(if .error.code==-32602 then "unknown" elif .result.isError then false else .result.content[0].text|fromjson end)' "$tmp/rpc"
}
start "$b"
other=$(namespace "$b")
stop
start "$a"
ns=$(namespace "$a")
(cd "$a" && blood --frozen build events.main -o "$tmp/events")
reject psub list --namespace ../unsafe
reject psub list -n "$(printf '1%.0s' {1..64})"
reject psub list -n "$ns" -n "$other"
SENKETSU_TARGET=gcp reject psub list
SENKETSU_REDACT=1 reject psub show 1 --payloads
SENKETSU_PREVIEW_HOST=preview.invalid reject psub list
SENKETSU_RUNTIME=worker reject psub list
ENCORE_RUNTIME_CONFIG=operator-private reject psub list
SENKETSU_DB_EVENTS=operator-private reject psub list
reject psub queue notify
reject psub pause notify --confirm
reject psub discard order.created --confirm
reject psub discard order.created --all --id 1 --confirm
reject psub discard order.created --all
reject psub release order.created --state waiting --confirm
reject psub release order.created
reject psub purge
reject psub pause order.created
reject psub publish order.created '{}' --confirm
reject psub publish order.paid '{}' --ordering-key k --confirm
reject psub publish order.created invalid --ordering-key k --confirm
reject psub publish order.paid '{"number":0}'
psub ls -n "$ns" | jq -e '.queues|length==4 and all(.waiting==0)' >/dev/null
psub pause order.created notify --confirm >/dev/null
one=$(create 1 eu)
two=$(create 2 us)
[[ $(worker retry notify) == idle && $(worker retry archive) == "$one 1 1" ]]
psub pause order.created --confirm | jq -e '.count==2' >/dev/null
psub resume order.created notify --confirm >/dev/null
[[ $(worker ack notify) == idle && $(worker ack archive) == idle ]]
psub pause order.created archive --confirm >/dev/null
psub resume order.created --confirm >/dev/null
[[ $(worker ack archive) == idle && $(worker retry notify) == "$one 1 1" ]]
psub queue order.created notify --state retrying --state waiting | jq -e '.total==2 and .retrying==1 and .waiting==1' >/dev/null
psub resume order.created archive --confirm >/dev/null
[[ $(worker retry archive) == "$two 2 1" ]]
psub queue order.created archive --state dead | jq -e '.total==2 and all(.entries[];.state=="dead")' >/dev/null
psub show "$one" | jq -e '.payload==null and all(.deliveries[];.attempt_log[0].outcome=="failed")' >/dev/null
psub show "$one" --payloads | jq -e '.payload=={body:{number:1},attributes:{region:"eu",kind:"live"},ordering_key:"k"}' >/dev/null
psub history order.created --payloads | jq -e 'all(.messages[];.ordering_key=="k" and .payload==null)' >/dev/null
[[ $(sql "SELECT count(*) FROM senketsu_operator.payloads WHERE projection::text LIKE '%operator-private%'") == 0 ]]
reject psub release order.created --id "$one" --id 999999 --confirm
reject psub release order.paid --id "$one" --confirm
sql "UPDATE senketsu_subscriptions SET filter_by='null' WHERE name='archive'"
reject psub release order.created --confirm
psub list | jq -e '([.queues[].dead]|add)==2 and ([.queues[].retrying]|add)==1' >/dev/null
worker filter
psub release order.created --state retrying --id "$one" --id "$two" --confirm |
    jq -e '.woken==1 and .requeued==0 and .discarded==0' >/dev/null
three=$(create 3 eu)
psub release order.created archive --confirm | jq -e '.requeued==1 and .discarded==1 and .count==1' >/dev/null
psub show "$two" | jq -e '.deliveries[0].state=="discarded"' >/dev/null
psub pause order.created --confirm >/dev/null
stop
psub queue order.created archive --namespace "$ns" | jq -e --arg a "$three" --arg b "$one" \
    '.topic_paused and [.entries[].id]==[$a,$b]' >/dev/null
psub history -n "$other" | jq -e '.messages==[]' >/dev/null
start "$a"
[[ $(worker ack archive) == idle ]]
psub resume order.created --confirm >/dev/null
[[ $(worker ack notify) == "$one 1 1" && $(worker ack archive) == "$three 3 1" ]]
psub purge order.created --confirm | jq -e '.count==0' >/dev/null
[[ $(worker ack archive) == "$one 1 1" ]]
psub show "$one" | jq -e 'all(.deliveries[];[.attempt_log[].outcome]==["failed","acked"] and .attempt==1)' >/dev/null
psub purge order.created --confirm | jq -e '.count==1' >/dev/null
reject psub show "$one"
[[ $(sql "SELECT count(*) FROM senketsu_confirmed_acks WHERE message_id=$one") == 2 ]]
mkfifo "$tmp/hold"
exec 7<>"$tmp/hold"
: >"$tmp/held"
worker hold-retry notify <&7 >"$tmp/held" &
held=$!
deadline=$((SECONDS+10))
until grep -q "^$two 2 1" "$tmp/held"; do (( SECONDS<deadline )) || exit 1; sleep .1; done
psub discard order.created --state in-flight --confirm | jq -e '.count==1 and .deferred==1' >/dev/null
psub queue order.created notify --state in-flight | jq -e '.total==1 and .entries[0].discarding' >/dev/null
[[ $(worker ack notify) == idle ]]
printf '1' >&7
wait "$held"
held=''
exec 7>&-
psub show "$two" | jq -e 'all(.deliveries[];.state=="discarded")' >/dev/null
[[ $(worker ack notify) == "$three 3 1" ]]
worker seed
psub queue order.paid notify | jq -e '.total==105 and (.entries|length)==100' >/dev/null
psub queue order.paid notify -l 150 | jq -e '.total==105 and (.entries|length)==105' >/dev/null
psub history | jq -e '.messages|length==20' >/dev/null
before=$(psub history order.paid notify -l 2 | jq -er '.messages[1].id')
psub history --before "$before" order.paid -l 2 | jq -e --argjson cursor "$before" \
    '[.messages[].id|tonumber]==[$cursor-1,$cursor-2]' >/dev/null
psub discard order.paid notify --id "$before" --id "$((before-1))" --state waiting --state dead --confirm |
    jq -e '.count==2' >/dev/null
psub discard order.paid --all --confirm | jq -e '.count==103' >/dev/null
psub purge order.created --confirm | jq -e '.count==2' >/dev/null
psub history order.paid -l 150 | jq -e '.messages|length==105' >/dev/null
psub purge --confirm | jq -e '.count==105' >/dev/null
psub publish empty '{}' --confirm | jq -e '.subscriptions==[]' >/dev/null
psub purge empty --confirm | jq -e '.count==1' >/dev/null
mcp >"$tmp/results" <<'EOF'
["pause",{"topic":"order.created","subscription":"archive"}]
["pause",{"topic":"order.created","subscription":"archive","confirm":true}]
["publish",{"topic":"order.created","message":{"number":4,"password":"operator-private"},"attributes":{"region":"eu","kind":"mcp"},"ordering_key":"k","confirm":true}]
["queues",{"topic":"order.created","subscription":"archive"}]
["history",{"topic":"order.created","messages":1}]
["resume",{"topic":"order.created","subscription":"archive","confirm":true}]
["discard",{"topic":"order.created","ids":[],"confirm":true}]
["purge",{"confirm":true}]
["queues",{"subscription":"archive"}]
["queues",{"subscription":"notify"}]
EOF
four=$(jq -er 'select(.[0]==false and .[1].paused and .[3].queues[0].entries[0].id==.[2].id
    and .[3].queues[0].entries[0].preview==null and .[4].messages[0].id==.[2].id
    and .[5].paused==false and .[6:8]==[false,"unknown"] and .[8].queues[0].topic=="order.created"
    and .[9]==false) | .[2].id' "$tmp/results")
[[ $(worker retry archive) == "$four 4 1" && $(worker retry notify) == "$four 4 1" ]]
mcp --payloads >"$tmp/results" <<EOF
["release",{"topic":"order.created","states":["waiting"],"confirm":true}]
["release",{"topic":"order.created","states":["retrying"],"confirm":true}]
["discard",{"topic":"order.created","subscription":"archive","states":["dead"],"confirm":true}]
["message",{"id":"$four"}]
EOF
jq -e '.[0]==false and .[1].woken==1 and .[2].count==1 and .[3].payload.body=={number:4} and
    .[3].payload.attributes=={region:"eu",kind:"mcp"} and [.[3].deliveries[].state]==["discarded","waiting"]' "$tmp/results" >/dev/null
psub show "$four" | jq -e '.payload==null' >/dev/null
sql "UPDATE senketsu_operator.payloads SET expires=now() WHERE message_id=$four"
psub show "$four" --payloads | jq -e '.payload==null' >/dev/null
[[ $(worker ack notify) == "$four 4 1" ]]
five=$(create 5 eu)
[[ $(sql "SELECT count(*) FROM senketsu_operator.payloads WHERE message_id=$four") == 0 ]]
[[ $(worker abandon archive) == "$five 5 1" ]]
psub discard order.created --state in-flight --confirm | jq -e '.deferred==1' >/dev/null
sql "UPDATE senketsu_deliveries SET lease_until=now(),dead_at=now() WHERE message_id=$five AND subscription='archive'"
psub release order.created --confirm | jq -e '.count==0' >/dev/null
psub show "$five" | jq -e '.deliveries[0].state=="discarded" and .deliveries[0].attempt_log[0].outcome=="timed-out"' >/dev/null
[[ $(worker ack archive) == idle ]]
[[ $(worker ack notify) == "$five 5 1" ]]
psub purge --confirm | jq -e '.count==2' >/dev/null
six=$(create 6 eu)
cp "$XDG_DATA_HOME/senketsu/operators/$ns" "$tmp/old"
stop
unset SENKETSU_PUBSUB_CAPTURE
start "$a"
reject psub show "$six" --payloads
[[ $(sql 'SELECT count(*) FROM senketsu_operator.payloads') == 0 ]]
cp "$XDG_DATA_HOME/senketsu/operators/$ns" "$tmp/new"
cp "$tmp/old" "$XDG_DATA_HOME/senketsu/operators/$ns"
reject psub discard order.created --all --confirm
cp "$tmp/new" "$XDG_DATA_HOME/senketsu/operators/$ns"
psub discard order.created --all --confirm | jq -e '.count==2' >/dev/null
stop
SENKETSU_PUBSUB=0 SENKETSU_REDACT=1 start "$a"
reject psub list
reject "$a/bin/senketsu" mcp --pubsub --payloads
echo 'Local Pub/Sub scopes, selection, disposition, restart and pagination passed'
