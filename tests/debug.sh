#!/usr/bin/env bash
set -euo pipefail
umask 077
unset "${!SENKETSU_@}"
tmp=$(mktemp -d)
pg='' redis='' app=''
stop_app() {
    if [[ -n $app ]]; then
        kill "$app" 2>/dev/null || true
        wait "$app" 2>/dev/null || true
        app=''
    fi
}
cleanup() {
    stop_app
    if [[ -n $redis ]]; then docker rm -fv "$redis" >/dev/null || true; fi
    if [[ -n $pg ]]; then docker rm -fv "$pg" >/dev/null || true; fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT

POSTGRES_PASSWORD=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
export POSTGRES_PASSWORD
pg=$(docker run -d -p 127.0.0.1::5432 -e POSTGRES_PASSWORD -e POSTGRES_DB=orders postgres:17-alpine)
redis=$(docker run -d -p 127.0.0.1::6379 redis:7-alpine)
deadline=$((SECONDS + 45))
until docker exec "$pg" pg_isready -qh 127.0.0.1 -U postgres && docker exec "$redis" redis-cli -e ping >/dev/null; do
    (( SECONDS < deadline )) || exit 1
    sleep .2
done
SENKETSU_DB_ORDERS="postgres://postgres:$POSTGRES_PASSWORD@$(docker port "$pg" 5432/tcp)/orders?sslmode=disable"
SENKETSU_CACHE_SESSIONS="redis://$(docker port "$redis" 6379/tcp)/0"
export SENKETSU_DB_ORDERS SENKETSU_CACHE_SESSIONS SENKETSU_STORAGE=$tmp/storage
unset POSTGRES_PASSWORD
export PATH="${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25:$PATH"
export XDG_DATA_HOME=$tmp/data
while :; do
    PORT=$((20000 + RANDOM % 10000))
    ( : >/dev/tcp/127.0.0.1/"$PORT" ) 2>/dev/null || break
done
export PORT

api() {
    curl -q --noproxy '*' --max-time 5 -fsS "http://127.0.0.1:$PORT$1" "${@:2}"
}
start_app() {
    SENKETSU_SQL=$1 bin/senketsu run "${@:2}" >"$tmp/app.log" 2>&1 &
    app=$!
    local deadline=$((SECONDS + 180))
    until api /readyz >/dev/null 2>&1; do
        if ! kill -0 "$app" || (( SECONDS >= deadline )); then
            printf 'Local app did not start\n' >&2
            exit 1
        fi
        sleep .2
    done
    kill -0 "$app"
    api /dev/catalog | jq -e '.app == "storefront"' >/dev/null
}
reject() {
    if bin/senketsu "$@" >"$tmp/out" 2>"$tmp/err"; then
        printf 'Unexpected success: %s %s\n' "$1" "$2" >&2
        exit 1
    fi
    [[ ! -s $tmp/out && -s $tmp/err && $(<"$tmp/err") != *debug-private* ]]
}

start_app 0
bin/senketsu trace list | jq -e '. == []' >/dev/null
bin/senketsu postgres tables orders | jq -e '.rows | any(.[0] == "orders")' >/dev/null
bin/senketsu postgres schema orders orders | jq -e '.rows | any(.[0] == "id" and .[4] == "PRIMARY KEY")' >/dev/null
bin/senketsu postgres rows orders orders | jq -e '.rows == [] and .total == 0' >/dev/null
reject postgres query orders 'SELECT 1'
grep -q 'SENKETSU_SQL=1' "$tmp/err"
stop_app

start_app 1
for total in 3100 7900; do
    api /orders --json "{\"shopper\":\"debug-private\",\"total\":$total,\"currency\":\"IDR\"}" \
        -D "$tmp/headers" | jq -e '.status == "placed"' >/dev/null
done
trace=$(grep -i '^X-Trace-Id:' "$tmp/headers" | cut -d' ' -f2 | tr -d '\r')
deadline=$((SECONDS + 10))
until bin/senketsu bucket list invoices | jq -e 'length == 2' >/dev/null; do
    (( SECONDS < deadline )) || exit 1
    sleep .1
done
bin/senketsu bucket list invoices --prefix 2 --limit 1 | jq -e '
    length == 1 and .[0].key == "2.json" and .[0].size > 0 and (.[0] | has("metadata") | not)
' >/dev/null
bin/senketsu bucket list invoices --offset 2 | jq -e '. == []' >/dev/null
bin/senketsu trace list --limit 1 --status 201 --service orders | jq -e --arg id "$trace" '
    length == 1 and .[0].id == $id and all(.[0].segments[]; has("spans") | not)
' >/dev/null
bin/senketsu trace get "$trace" | jq -e --arg id "$trace" '
    .id == $id and .segment_count == 2 and any(.segments[].spans[]; .kind == "pubsub") and
    (.segments[1].spans[0].parent == (.segments[0].spans[] | select(.kind == "pubsub") | .id)) and
    (tostring | contains("debug-private") | not)
' >/dev/null
bin/senketsu metrics list | jq -e 'any(.[]; .name == "senketsu_requests_total" and .value >= 2)' >/dev/null
bin/senketsu metrics get orders_created_total | jq -e '
    . == [{name:"orders_created_total",labels:{source:"http"},value:2}]
' >/dev/null
bin/senketsu mcp >"$tmp/replies" <<EOF
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1.0"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"service_catalog","arguments":{}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"trace_list","arguments":{}}}
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"trace_get","arguments":{"id":"$trace"}}}
{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"metrics_list","arguments":{}}}
{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"trace_get","arguments":{"id":"$trace","url":"https://example.invalid"}}}
{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"postgres_query","arguments":{}}}
{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"metrics_list","arguments":{"port":1}}}
EOF
jq -se --arg id "$trace" '
    def body: .result.content[0].text | fromjson;
    length == 9 and .[0].result.protocolVersion == "2025-11-25"
    and ([.[1].result.tools[].name] | sort) == ["metrics_list","service_catalog","trace_get","trace_list"]
    and all(.[1].result.tools[]; .annotations.readOnlyHint)
    and (.[2] | body | .app == "storefront" and (has("resources") | not) and any(.services[]; .name == "orders"))
    and (.[3] | body | any(.[]; .id == $id and .status == 201))
    and (.[4] | body | length == 2 and any(.[]; .method == "SUB") and all(.[].spans[]; has("detail") == false))
    and (.[5] | body | .senketsu_requests_total >= 2)
    and .[6].result.isError and (.[7].error != null or .[7].result.isError) and .[8].result.isError
    and (tostring | contains("debug-private") | not)
' "$tmp/replies" >/dev/null
SENKETSU_TARGET=aws reject mcp
SENKETSU_BIND_ALL=1 reject mcp
http_proxy=http://127.0.0.1:1 no_proxy='' NO_PROXY='' bin/senketsu metrics get senketsu_errors_total |
    jq -e '.value == 0' >/dev/null
bin/senketsu postgres rows orders orders --limit 1 --offset 1 | jq -e '.total == 2 and .rows[0][0] == "2"' >/dev/null
bin/senketsu postgres query orders 'SELECT id FROM orders ORDER BY id' --offset 1 --limit 1 |
    jq -e '.total == 2 and .rows == [["2"]]' >/dev/null
reject postgres insert orders orders
reject postgres query orders 'DELETE FROM orders'
reject postgres query orders 'SELECT 1; DELETE FROM orders'
reject postgres query orders 'SELECT 1 -- comment'
reject postgres query orders 'SELECT id FROM orders FOR UPDATE'
printf 'SELECT 1%8192s' '' | reject postgres query orders -
reject postgres query orders "SELECT 'debug-private'::int"
printf "SELECT current_setting('transaction_read_only'), sum(total), NULL FROM orders;\n" |
    bin/senketsu postgres query orders - | jq -e '.rows == [["on","11000",null]]' >/dev/null

reject postgres query orders 'SELECT 1' --offset 1000001
reject postgres tables missing
reject postgres schema orders 'orders; DELETE'
reject bucket list '../traces'
reject bucket list invoices --limit 0
reject pubsub queue ../traces
reject pubsub queue unknown
reject pubsub failed issue-receipt --limit 201
reject pubsub history issue-receipt --offset 0
reject pubsub release issue-receipt 9223372036854775808
reject pubsub show issue-receipt 0001
reject pubsub show issue-receipt 9223372036854775807
reject pubsub pause issue-receipt --limit 1
SENKETSU_TARGET=gcp reject pubsub resume issue-receipt
SENKETSU_SECURITY_PROFILE=external reject pubsub pause issue-receipt
reject trace list --limit 201
reject trace list --limit 1 --limit 2
reject trace list --status 099
reject trace get 00000000000000000000000000000000
reject trace get 11111111111111111111111111111111
reject metrics get absent
PORT='9400@debug-private' reject metrics list
SENKETSU_TARGET=aws reject trace list
SENKETSU_SECURITY_PROFILE=external reject bucket list invoices
SENKETSU_DATA_MODE=managed reject trace list
SENKETSU_BIND_ALL=1 reject postgres tables orders
SENKETSU_DEV=0 reject metrics list

api /dev/traces | jq -c --arg id "$trace" '
    first(.[] | select(.id == $id and .status == 201)) as $request
    | first(.[] | select(.method == "SUB")) as $delivery
    | first(.[] | select(.id != $id and .status == 201)) as $other
    | [($delivery | .id = $id | .started_ms = ($request.started_ms + 1)
         | .spans[0].parent = $request.spans[0].id | .spans[0].detail = "debug-private"),
       $other, $request]
' >"$tmp/journal"
queue_status() {
    local code
    code=$(curl -q --noproxy '*' --max-time 5 -sS -o /dev/null -w '%{http_code}' \
        "http://127.0.0.1:$PORT/dev/pubsub/issue-receipt" "${@:2}")
    [[ $code == "$1" ]] || { printf 'Expected queue HTTP %s, got %s\n' "$1" "$code" >&2; exit 1; }
}
header='X-Senketsu: dashboard'
queue_status 403 --json '{"action":"pause"}'
queue_status 403 --json '{"action":"pause"}' -H "$header" -H 'Origin: https://example.invalid'
queue_status 413 --data "$(printf '%1025s' '')" -H "$header"
queue_status 400 --json '{"action":"pause","extra":true}' -H "$header"
bin/senketsu pubsub history issue-receipt --limit 1 | jq -e --arg id "$trace" '
    .can_control and (.paused | not) and .entries[0].trace_id==$id and
    (.entries | length)==1 and .entries[0].state=="acknowledged"
' >/dev/null
bin/senketsu pubsub pause issue-receipt | jq -e '.paused' >/dev/null
api /orders --json '{"shopper":"debug-private","total":3000,"currency":"IDR"}' >"$tmp/paused"
delivery=$(bin/senketsu pubsub queue issue-receipt | jq -er '
    select(.waiting==1 and .active==0 and .paused and .entries[0].attempt==0
           and (.entries[0].id|type)=="string" and (tostring|contains("debug-private")|not))
    | .entries[0].id')
reject pubsub release issue-receipt "$delivery"
docker exec "$pg" psql -X -v ON_ERROR_STOP=1 -U postgres -d orders -qc "
    UPDATE senketsu_deliveries SET attempt=1,lease_token=123,lease_until=now()+interval '1 min';
    UPDATE senketsu_deliveries SET dead_at=now(),lease_token=NULL,lease_until=NULL,reason='debug-private';"
bin/senketsu pubsub failed issue-receipt | jq -e --arg id "$delivery" '
    .failed==1 and .entries[0].id==$id and .entries[0].state=="failed" and (tostring|contains("debug-private")|not)
' >/dev/null
bin/senketsu pubsub release issue-receipt "$delivery" | jq -e '.paused and .waiting==1 and .failed==0 and .release=="requeued"' >/dev/null
reject pubsub release issue-receipt "$delivery"
bin/senketsu pubsub show issue-receipt "$delivery" | jq -e '
    [.entries[].state]==["waiting","released","failed","claimed","published"] and (tostring|contains("debug-private")|not)
' >/dev/null
bin/senketsu pubsub resume issue-receipt | jq -e '.paused|not' >/dev/null
deadline=$((SECONDS + 10))
until api "/receipts/$(jq -er .id "$tmp/paused")" >"$tmp/replayed" 2>/dev/null; do
    (( SECONDS < deadline )) || exit 1
    sleep .1
done
cmp "$tmp/paused" "$tmp/replayed"
bin/senketsu pubsub pause issue-receipt | jq -e '.paused' >/dev/null
for slot in retry dead waiting excluded; do
    api /orders --json '{"shopper":"debug-private","total":3000,"currency":"IDR"}' >"$tmp/$slot"
done
read -r retry dead waiting excluded < <(bin/senketsu pubsub queue issue-receipt | jq -er '
    select(.waiting==4 and .paused) | [.entries[].id] | @tsv')
docker exec "$pg" psql -X -v ON_ERROR_STOP=1 -U postgres -d orders -qc "
    UPDATE senketsu_deliveries SET ordering_key='a', context='{\"attributes\":{\"region\":\"eu\"}}';
    UPDATE senketsu_deliveries SET attempt=2, available_at=now()+interval '1 hour' WHERE message_id=$retry;
    UPDATE senketsu_deliveries SET attempt=1, dead_at=now() WHERE message_id IN ($dead,$excluded);
    UPDATE senketsu_deliveries SET context='{\"attributes\":{\"region\":\"us\"}}' WHERE message_id=$excluded;
    UPDATE senketsu_subscriptions SET filter_by='{\"region\":\"eu\"}';"
queue_status 403 --json "{\"action\":\"release\",\"id\":\"$retry\"}"
queue_status 409 --json "{\"action\":\"release\",\"id\":\"$waiting\"}" -H "$header"
bin/senketsu pubsub release issue-receipt "$retry" | jq -e '.release=="woken" and .paused and .entries[0].attempt==0' >/dev/null
reject pubsub release issue-receipt "$retry"
bin/senketsu pubsub release issue-receipt "$excluded" | jq -e '.release=="discarded" and .failed==1 and .waiting==2' >/dev/null
reject pubsub release issue-receipt "$excluded"
bin/senketsu pubsub release issue-receipt "$dead" | jq -e '.release=="requeued" and .failed==0 and .waiting==3' >/dev/null
stop_app
docker restart "$pg" >/dev/null
deadline=$((SECONDS + 45))
until docker exec "$pg" pg_isready -qh 127.0.0.1 -U postgres; do
    (( SECONDS < deadline )) || exit 1
    sleep .2
done
SENKETSU_DB_ORDERS="${SENKETSU_DB_ORDERS%@*}@$(docker port "$pg" 5432/tcp)/orders?sslmode=disable"
start_app 0
bin/senketsu pubsub queue issue-receipt | jq -e --arg ids "$retry $waiting $dead" '
    .paused and ([.entries[].id] | join(" "))==$ids and all(.entries[]; .attempt==0 and .state=="waiting")
' >/dev/null
bin/senketsu pubsub resume issue-receipt | jq -e '.paused|not' >/dev/null
deadline=$((SECONDS + 10))
until bin/senketsu pubsub queue issue-receipt | jq -e '.entries==[]' >/dev/null; do
    (( SECONDS < deadline )) || exit 1
    sleep .1
done
bin/senketsu pubsub history issue-receipt | jq -e --arg ids "$retry $waiting $dead" '
    [.entries[] | select(.state=="acknowledged")][:3] | (reverse | map(.id) | join(" "))==$ids and all(.[]; .attempt==1)
' >/dev/null
bin/senketsu pubsub show issue-receipt "$excluded" | jq -e '.entries[0].state=="discarded"' >/dev/null
[[ $(curl -q --noproxy '*' --max-time 5 -sS -o /dev/null -w '%{http_code}' \
    "http://127.0.0.1:$PORT/receipts/$(jq -er .id "$tmp/excluded")") == 404 ]]
stop_app
SENKETSU_PREVIEW_HOST=dashboard.example.invalid start_app 0
bin/senketsu pubsub queue issue-receipt | jq -e '(.can_control|not) and .entries==[]' >/dev/null
queue_status 403 --json '{"action":"pause"}' -H "$header"
queue_status 403 --json '{"action":"resume"}' -H "$header" -H 'Host: dashboard.example.invalid'
queue_status 403 --json '{"action":"release","id":"1"}' -H "$header"
stop_app
start_app 0 --redact
api /orders --json '{"shopper":"debug-private","total":4200,"currency":"IDR"}' |
    jq -e '.status == "placed"' >/dev/null
deadline=$((SECONDS + 10))
until api /dev/traces | jq -e 'any(.[]; .method == "SUB")' >/dev/null; do
    (( SECONDS < deadline )) || exit 1
    sleep .1
done
api /dev/traces | jq -e '
    any(.[]; .status == 201) and all(.[]; .path == "[redacted]")
    and all(.[].spans[]; .name == .kind and .detail == "" and .resource == "")
    and (tostring | contains("debug-private") | not)
' >/dev/null
stop_app
(
    cat >"$tmp/curl" <<'EOF'
#!/usr/bin/env bash
cat "$journal"
printf '%s' "${response_code:-200}"
EOF
    chmod +x "$tmp/curl"
    export PATH=$tmp:$PATH journal=$tmp/journal
    bin/senketsu trace list --service orders --limit 1 | jq -e --arg id "$trace" '
        length == 1 and .[0].id == $id and .[0].segment_count == 2
    ' >/dev/null
    bin/senketsu trace list --service orders --status 200 | jq -e '. == []' >/dev/null
    bin/senketsu trace get "$trace" | jq -e '
        [.segments[].method] == ["POST", "SUB"] and
        .segments[1].spans[0].parent == .segments[0].spans[0].id and
        (tostring | contains("debug-private") | not)
    ' >/dev/null
    response_code=302 reject trace list
    printf '%s\n' 'orders_latency_bucket{region="a,b",le="1"} 2' 'orders_latency_bucket{region="a,b",le="+Inf"} 3' \
        'orders_variation -1.5e-2' >"$journal"
    bin/senketsu metrics list | jq -e '
        length == 3 and .[0].labels == {region:"a,b",le:"1"} and .[1].labels.le == "+Inf" and .[2].value == -0.015
    ' >/dev/null
    printf '%s\n' 'counter{a="1",a="2"} 2' >"$journal"
    reject metrics list
    printf '[]\000' >"$journal"
    reject trace list
    printf '[]%4194303s' '' >"$journal"
    reject trace list
    printf '{"error":"debug-private"}' >"$journal"
    reject trace list
    reject metrics list
    reject postgres tables orders
    reject bucket list invoices
    reject pubsub queue issue-receipt
    printf '%s\n' '{"topic":"orders","subscription":"issue-receipt","paused":true,"can_control":true,"waiting":0,"active":0,"failed":0,"entries":[],"release":"debug-private"}' >"$journal"
    reject pubsub release issue-receipt 1
)
printf 'Local inspection: native MCP stdio, trace groups, metrics, PostgreSQL reads, buckets, queue controls and rejection paths passed\n'
