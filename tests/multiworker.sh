#!/usr/bin/env bash
set -euo pipefail
source tests/cloud.sh
export FIXTURE_FAIL_FIRST=1
"${compose[@]}" up --no-build -d --wait --wait-timeout 60 storefront
bridge=$("${compose[@]}" ps -q provider)
api_id=$("${compose[@]}" ps -q storefront)
count=12
for ((n=1; n<=count; n++)); do
    api /orders -f --json "{\"shopper\":\"trace-fixture-$n\",\"total\":$n,\"currency\":\"GBP\"}" \
        -D "$SENKETSU_PKI/response-$n" >"$SENKETSU_PKI/order-$n"
done
admin -d orders -Atqc "SELECT count(*) FROM senketsu_deliveries" | grep -qx "$count"
"${compose[@]}" up --no-build --no-deps -d --scale worker=3 worker
mapfile -t workers < <("${compose[@]}" ps -q worker)
[[ ${#workers[@]} == 3 ]]
deadline=$((SECONDS+45))
until docker logs "$bridge" 2>&1 | grep -qx 'rejected first publish'; do
    (( SECONDS < deadline )) || exit 1
    sleep .2
done
"${compose[@]}" stop worker
for id in "${workers[@]}"; do
    [[ $(docker inspect -f '{{.State.ExitCode}}' "$id") == 0 ]]
done
admin -d orders -Atqc "SELECT count(*) FROM senketsu_deliveries WHERE reason='publish' AND lease_token IS NULL" | grep -qx 1
"${compose[@]}" start worker
until [[ $(docker logs "$bridge" 2>&1 | grep -cx 'redelivery acknowledged' || true) == "$count" ]]; do
    (( SECONDS < deadline )) || { "${compose[@]}" logs --tail 8 worker; exit 1; }
    sleep .25
done
"${compose[@]}" stop worker
admin -d orders -Atqc "SELECT count(*) FROM senketsu_deliveries" | grep -qx 0
for id in "$api_id" "${workers[@]}"; do
    docker logs "$id" 2>/dev/null
done >"$SENKETSU_PKI/segments"
if grep -q 'trace-fixture-' "$SENKETSU_PKI/segments"; then exit 1; fi
for ((n=1; n<=count; n++)); do
    id=$(jq -er .id "$SENKETSU_PKI/order-$n")
    trace=$(grep -i '^X-Trace-Id:' "$SENKETSU_PKI/response-$n" | cut -d' ' -f2 | tr -d '\r')
    [[ $trace =~ ^[a-f0-9]{32}$ ]]
    api "/receipts/$id" -f | cmp "$SENKETSU_PKI/order-$n" -
    jq -se --arg trace "$trace" '
        map(select(.trace_id == $trace)) as $all |
        ($all | map(select(.method == "POST" and .status == 201))) as $http |
        ($all | map(select(.method == "RELAY" and .status == 200))) as $sent |
        ($all | map(select(.method == "SUB" and .status == 200))) as $sub |
        ($http | length) == 1 and ($sent | length) == 1 and ($sub | length) == 2 and
        $sent[0].spans[0].parent == ($http[0].spans[] | select(.kind == "pubsub") | .id) and
        all($sub[]; .spans[0].parent == ($sent[0].spans[] | select(.kind == "pubsub") | .id)
            and any(.spans[]; .kind == "bucket" and .ok))' "$SENKETSU_PKI/segments" >/dev/null
done
printf 'Multi-worker: %s committed orders, 3 workers, failed publish, restart, redelivery and trace links passed\n' "$count"
