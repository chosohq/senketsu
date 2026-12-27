#!/usr/bin/env bash
set -euo pipefail
source tests/isolated.sh
"${compose[@]}" down
export SENKETSU_API_BINDINGS=$scratch/api-bindings.json SENKETSU_WORKER_BINDINGS=$scratch/worker-bindings.json
export SENKETSU_PROVIDER_IMAGE=senketsu-provider
(
    cd providers/bridge
    CGO_ENABLED=0 go build -trimpath -o "$scratch/emulator" ./testdata/emulator
)
mkdir "$scratch/objects"
chmod 0555 "$scratch/emulator"
od -An -N24 -tx1 /dev/urandom | tr -d ' \n' >"$scratch/key"
printf 'Authorization: Bearer %s\n' "$(<"$scratch/key")" >"$scratch/header"
jq -n '{bucket:{invoices:"fixture-bucket"},secret:{ReportsKey:"fixture-secret"}}' >"$SENKETSU_API_BINDINGS"
jq -n '{bucket:{invoices:"fixture-bucket"},subscription:{"issue-receipt":"fixture-subscription"},topic:{"order-placed":"fixture-topic"}}' >"$SENKETSU_WORKER_BINDINGS"
chmod 0770 "$scratch/objects"
docker run --rm -v "$scratch:/pki" alpine:3.23 chown 65532 /pki/objects /pki/key /pki/api-bindings.json /pki/worker-bindings.json
compose+=(-f deploy/isolated/cloud.yaml -f tests/isolated-emulator.yaml)
for target in aws gcp; do
    export SENKETSU_TARGET=$target
    if [[ $target == aws ]]; then
        topic=arn:aws:sns:us-east-1:111122223333:placed
        subscription=https://sqs.us-east-1.amazonaws.com/111122223333/receipts
        secret=arn:aws:secretsmanager:us-east-1:111122223333:secret:reports-abcdef
    else
        topic=projects/fixture/topics/placed
        subscription=projects/fixture/subscriptions/receipts
        secret=projects/fixture/secrets/reports
    fi
    jq -n --arg topic "$topic" --arg queue "$subscription" --arg secret "$secret" '{
      bucket:{invoices:"fixture-bucket"},topic:{"order-placed":$topic},
      subscription:{"issue-receipt":$queue},secret:{ReportsKey:$secret}
    }' >"$scratch/$target.json"
    pack "$scratch/$target" "$target" "$scratch/$target.json"
    jq -e '(.provider_bindings|keys)==["bucket","secret"]' "$scratch/$target/api.runtime.json" >/dev/null
    jq -e '(.provider_bindings|keys)==["bucket","subscription","topic"]' "$scratch/$target/worker.runtime.json" >/dev/null
    "${compose[@]}" up --no-build -d --wait --wait-timeout 55 storefront
    connect_api
    [[ $(api /reports -o /dev/null -w '%{http_code}') == 401 ]]
    api /reports -H "@$scratch/header" -f | jq -e 'type=="array"' >/dev/null
    submit
    [[ $(api "/receipts/$order" -o /dev/null -w '%{http_code}') == 404 ]]
    "${compose[@]}" stop storefront
    "${compose[@]}" up --no-build -d --wait --wait-timeout 55 worker
    worker_provider=$("${compose[@]}" ps -q worker-provider)
    docker inspect "$worker_provider" | jq -e '.[0] | all(.Mounts[]; .Destination != "/fixture/key")
      and any(.Config.Env[]; .=="SENKETSU_PROVIDER_ROLE=worker")' >/dev/null
    until_at=$((SECONDS + 30))
    until docker logs "$worker_provider" 2>&1 | grep -qx 'redelivery acknowledged'; do
        (( SECONDS < until_at )) || { "${compose[@]}" logs --tail 6 worker; exit 1; }
        sleep .25
    done
    "${compose[@]}" stop worker
    "${compose[@]}" start storefront
    connect_api
    receipt_ready
    admin -d orders -Atqc 'SELECT count(*) FROM senketsu_deliveries' | grep -qx 0
    "${compose[@]}" down
    printf '%s emulator: isolated role bindings, private secret and offline API delivery passed\n' "$target"
done
