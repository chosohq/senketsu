#!/usr/bin/env bash
set -euo pipefail
base="http://127.0.0.1:${PORT:?missing test port}"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

api() {
    curl -q --noproxy '*' --max-time 10 --fail-with-body -sS "$base$1" "${@:2}"
}

expect() {
    local status=$1 path=$2 actual
    shift 2
    actual=$(curl -q --noproxy '*' --max-time 10 -sS -o /dev/null -w '%{http_code}' "$base$path" "$@")
    [[ $actual == "$status" ]] || { printf '%s returned %s; expected %s\n' "$path" "$actual" "$status" >&2; exit 1; }
}

db() {
    api /dev/db -H 'X-Senketsu: dashboard' --json "$(jq -cn --arg action "$1" --arg sql "${2:-}" \
        '{database:"orders",action:$action,table:"orders",sql:$sql,columns:[],values:[],limit:5,offset:0}')"
}

public=${SENKETSU_DASHBOARD:-dashboard/.output/public}
api / -D "$tmp/headers" >"$tmp/index.html"
cmp "$public/index.html" "$tmp/index.html"
grep -iq '^Cache-Control: no-store' "$tmp/headers"
grep -oE '/_nuxt/[[:alnum:]_./-]+\.(js|css|ico|svg)"' "$tmp/index.html" | sort -u >"$tmp/assets"
grep -q '\.js"$' "$tmp/assets"
while IFS= read -r asset; do
    path=${asset%\"}
    type=$(api "$path" -o "$tmp/asset" -w '%{content_type}')
    cmp "$public$path" "$tmp/asset"
    case $path in
        *.js) [[ $type == text/javascript ]] ;;
        *.css) [[ $type == text/css ]] ;;
        *.svg) [[ $type == image/svg+xml ]] ;;
        *.ico) [[ $type == image/* ]] ;;
    esac
done <"$tmp/assets"
expect 404 /_nuxt/not-a-dashboard-chunk.js
api /healthz | grep -qx alive
api /readyz | grep -qx ready
if [[ ${SENKETSU_ENTRY:-storefront.main} == hello.main ]]; then
    api /hello/Ada | jq -e '.hello == "Ada"' >/dev/null
    api /dev/traces | jq -e '.[0].service == "greeter"' >/dev/null
    printf 'Hello: route and trace passed\n'
    exit
fi
if [[ ${SENKETSU_ENTRY:-storefront.main} != storefront.main ]]; then exit 0; fi
api /dev/catalog | jq -e '.app == "storefront" and (.services | length == 4) and (.resources | length == 8)' >/dev/null
expect 404 /quote -X POST
expect 404 /internal/summary -X POST
expect 403 /dev/db --json '{}'
expect 403 /dev/catalog -H 'Origin: https://example.org'
expect 403 /dev/catalog -H 'Host: example.org'
expect 422 /orders --json '{"shopper":"test","total":0,"currency":"USD"}'
expect 422 /orders --json '{"shopper":"test","total":10,"currency":"BAD"}'
expect 400 /orders/not-an-integer
expect 404 /orders/9999999

api /orders --json '{"shopper":"probe-buyer","total":3100,"currency":"IDR"}' \
    -D "$tmp/headers" >"$tmp/order"
id=$(jq -er 'select(.total == 3100 and .status == "placed").id' "$tmp/order")
trace=$(grep -i '^X-Trace-Id:' "$tmp/headers" | cut -d' ' -f2 | tr -d '\r')
[[ $trace =~ ^[0-9a-f]{32}$ ]]
api "/orders/$id" | cmp "$tmp/order" -
api "/orders/$id" | cmp "$tmp/order" -
for _ in {1..50}; do
    if api /dev/buckets/invoices | jq -e --arg key "$id.json" 'any(.[]; .key == $key)' >/dev/null; then break; fi
    sleep 0.1
done
api "/receipts/$id" | cmp "$tmp/order" -
db tables | jq -e '.rows | any(.[0] == "orders")' >/dev/null
db structure | jq -e '.rows | any(.[0] == "id" and .[4] == "PRIMARY KEY")' >/dev/null
db rows | jq -e '.total == 1 and .rows[0][2] == "probe-buyer"' >/dev/null
db query 'SELECT sum(total) FROM orders' | jq -e '.rows == [["3100"]]' >/dev/null
db query 'DELETE FROM orders' | jq -e '.error != ""' >/dev/null
api /dev/cron/daily-summary -X POST -H 'X-Senketsu: dashboard' | jq -e '.trigger == "manual"' >/dev/null
for _ in 1 2; do
    bin/senketsu cron trigger daily-summary --execution-id acceptance-42 |
        jq -e '.trigger == "manual" and .execution_id == "acceptance-42"' >/dev/null
done
db query "SELECT count(*) FROM reports WHERE execution_id='acceptance-42'" | jq -e '.rows == [["1"]]' >/dev/null
expect 400 /dev/cron/daily-summary -H 'X-Senketsu: dashboard' -H 'X-Senketsu-Cron-Execution: replay' --data '{}'
expect 403 /dev/cron/daily-summary -H 'X-Senketsu-Cron-Execution: replay' --data ''
if [[ -n ${SENKETSU_SECRET_SERVICE_REPORTS__ReportsKey:-} ]]; then
    expect 401 /reports
    printf 'Authorization: Bearer %s\n' "$SENKETSU_SECRET_SERVICE_REPORTS__ReportsKey" |
        api /reports -H @- >"$tmp/reports"
else
    api /reports >"$tmp/reports"
fi
jq -e '.[0].totals.IDR == 1' "$tmp/reports" >/dev/null
api /dev/traces >"$tmp/traces"
jq -e --arg trace "$trace" '
    any(.[]; .id == $trace and .status == 201 and any(.spans[]; .kind == "pubsub")) and
    ([.[] | select(.id == $trace and .method == "POST") | .spans[] | select(.kind == "pubsub") | .id] as $publish |
      any(.[]; .id == $trace and .method == "SUB" and .spans[0].parent == $publish[0])) and
    any(.[]; .method == "SUB" and .status == 200) and
    any(.[]; .path == "/orders/{id}" and .status == 200 and (.spans | length == 2) and .spans[1].kind == "cache") and
    any(.[]; any(.spans[]; .detail | contains("WHERE id = $1"))) and
    all(.[]; (. | tostring | contains("probe-buyer")) == false)
' "$tmp/traces" >/dev/null
if [[ -n ${SENKETSU_SECRET_SERVICE_REPORTS__ReportsKey:-} ]]; then
    jq -e 'tostring | contains(env.SENKETSU_SECRET_SERVICE_REPORTS__ReportsKey) | not' "$tmp/traces" >/dev/null
fi
api /dev/metrics | grep -q '^senketsu_requests_total '
printf 'Storefront: gateway, traces, explorer, PostgreSQL, Redis, broker, receipts and cron passed\n'
