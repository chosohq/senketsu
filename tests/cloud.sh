#!/usr/bin/env bash
set -euo pipefail
source tests/external.sh
export SENKETSU_PROJECT=$SENKETSU_NETWORK
bin/senketsu deploy self-hosted status
"${compose[@]}" stop storefront
bin/senketsu deploy aws migrate
[[ -z $("${compose[@]}" ps -aq migration-provider) ]]
bin/senketsu deploy self-hosted up
api /readyz -f >/dev/null
"${compose[@]}" stop storefront
(
    cd providers/bridge
    CGO_ENABLED=0 go build -trimpath -o "$SENKETSU_PKI/emulator" ./testdata/emulator
)
chmod 0555 "$SENKETSU_PKI/emulator"
export SENKETSU_BINDINGS=$SENKETSU_PKI/bindings.json
export SENKETSU_PROVIDER_IMAGE=senketsu-provider
jq -n '{secret:{ReportsKey:"fixture-secret"},bucket:{invoices:"fixture-bucket"},
    topic:{"order-placed":"fixture-topic"},subscription:{"issue-receipt":"fixture-subscription"}}' >"$SENKETSU_BINDINGS"
od -An -N24 -tx1 /dev/urandom | tr -d ' \n' >"$SENKETSU_PKI/key"
printf 'Authorization: Bearer %s\n' "$(<"$SENKETSU_PKI/key")" >"$SENKETSU_PKI/header"
docker run --rm -v "$SENKETSU_PKI:/pki" alpine:3.23 chown 65532:65532 /pki/key /pki/bindings.json
probe=$(docker run --network none -d --read-only --cap-drop ALL \
    -v "$SENKETSU_BINDINGS:/bindings.json:ro" -e SENKETSU_TARGET=aws \
    -e SENKETSU_BINDINGS=/bindings.json -e AWS_REGION=us-east-1 -e AWS_EC2_METADATA_DISABLED=true \
    "$SENKETSU_PROVIDER_IMAGE")
(
    trap 'docker rm -fv "$probe" >/dev/null' EXIT
    deadline=$((SECONDS+10))
    until docker exec "$probe" /provider health 2>/dev/null; do
        (( SECONDS < deadline )) || exit 1
        sleep .2
    done
    docker stop "$probe" >/dev/null
    [[ $(docker inspect -f '{{.State.ExitCode}}' "$probe") == 0 ]]
)
compose+=(-f deploy/secure/cloud.yaml -f tests/emulator.yaml)
for target in aws gcp; do
    export SENKETSU_TARGET=$target
    "${compose[@]}" up --no-build -d --wait --wait-timeout 60 storefront
    deadline=$((SECONDS+30))
    until api /readyz -f >/dev/null 2>&1; do
        (( SECONDS < deadline )) || { "${compose[@]}" logs --tail 10; exit 1; }
        sleep .25
    done
    [[ $(api /reports -o /dev/null -w '%{http_code}') == 401 ]]
    api /reports -H "@$SENKETSU_PKI/header" -f | jq -e 'type=="array"' >/dev/null
    id=$(api /orders -f --json '{"shopper":"cloud","total":8400,"currency":"GBP"}' | jq -er '.id')
    admin -d orders -Atqc "SELECT count(*) FROM senketsu_deliveries" | grep -qx 1
    [[ $(api "/receipts/$id" -o /dev/null -w '%{http_code}') == 404 ]]
    "${compose[@]}" up --no-build --no-deps -d worker
    bridge=$("${compose[@]}" ps -q provider)
    deadline=$((SECONDS+25))
    until docker logs "$bridge" 2>&1 | grep -qx 'redelivery acknowledged'; do
        (( SECONDS < deadline )) || { "${compose[@]}" logs --tail 10; exit 1; }
        sleep .25
    done
    until api "/receipts/$id" -f 2>/dev/null | jq -e '.shopper=="cloud" and .total==8400' >/dev/null; do
        (( SECONDS < deadline )) || { "${compose[@]}" logs --tail 10; exit 1; }
        sleep .25
    done
    admin -d orders -Atqc "SELECT count(*) FROM senketsu_deliveries" | grep -qx 0
    printf '%s storefront: cloud secret, delayed worker, transactional outbox and duplicate receipt passed with emulator\n' "$target"
    "${compose[@]}" rm -sf worker storefront provider
done
