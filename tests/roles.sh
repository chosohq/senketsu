#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
containers=()
cleanup() {
    if ((${#containers[@]})); then
        docker rm -fv "${containers[@]}" >/dev/null 2>&1 || true
    fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'echo "Provider role test failed at line $LINENO" >&2' ERR
trap 'exit 130' INT
trap 'exit 143' TERM
(
    cd providers/bridge
    go test -race -count=1 ./proxy ./testdata/emulator
    export CGO_ENABLED=0
    go build -mod=readonly -trimpath -o "$tmp/emulator" ./testdata/emulator
    go build -mod=readonly -trimpath -o "$tmp/bridge" ./cmd/bridge
)
mkdir "$tmp/objects"
printf 'synthetic' >"$tmp/key"
jq -n '{
    secret:{ReportsKey:"fixture-secret"}, bucket:{invoices:"fixture-bucket"},
    "sign-download":{invoices:"fixture-bucket"}, "sign-upload":{invoices:"fixture-bucket"},
    attrs:{invoices:"fixture-bucket"}, "get-version":{invoices:"fixture-bucket"},
    "put-if-match":{invoices:"fixture-bucket"}, "delete-version":{invoices:"fixture-bucket"},
    topic:{"order-placed":"fixture-topic"}, subscription:{"issue-receipt":"fixture-subscription"}
}' >"$tmp/bindings.json"
start() {
    local role=$1 binary=$2 deadline access=ro
    local extra=()
    if [[ $binary == emulator ]]; then
        if [[ $role == api ]]; then
            extra+=(-v "$tmp/key:/fixture/key:ro")
        else
            access=rw
        fi
        extra+=(-e FIXTURE_OBJECTS=/fixture/objects -v "$tmp/objects:/fixture/objects:$access")
    else
        extra+=(-e SENKETSU_TARGET=aws -e AWS_REGION=us-east-1 -e AWS_EC2_METADATA_DISABLED=true)
    fi
    id=$(docker run -d --network none --read-only --cap-drop ALL --security-opt no-new-privileges \
        --user "$(id -u):$(id -g)" -v "$tmp/$binary:/provider:ro" \
        -v "$tmp/bindings.json:/bindings.json:ro" -e SENKETSU_BINDINGS=/bindings.json \
        -v "$PWD/deploy/roles/grants.json:/grants.json:ro" -e SENKETSU_GRANTS=/grants.json \
        -e SENKETSU_PROVIDER_ROLE="$role" "${extra[@]}" alpine:3.23 /provider)
    containers+=("$id")
    deadline=$((SECONDS+10))
    until docker exec "$id" /provider health 2>/dev/null; do
        (( SECONDS < deadline )) || { docker logs "$id"; exit 1; }
        sleep .2
    done
}
post() {
    local container=$1 expected=$2 path=$3 body=$4 response
    response=$(printf 'POST /v1/%s HTTP/1.1\r\nHost: 127.0.0.1:9410\r\nX-Senketsu-Provider: 1\r\nContent-Type: application/json\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s' \
        "$path" "${#body}" "$body" | docker exec -i "$container" nc -n -w 4 127.0.0.1 9410)
    if [[ $response != "HTTP/1.1 $expected "* ]]; then
        printf 'Expected %s for %s, got %s\n' "$expected" "$path" "${response%%$'\r'*}" >&2
        exit 1
    fi
    reply=${response#*$'\r\n\r\n'}
}
key='{"key":"1.json"}'
create='{"key":"1.json","data":"e30=","if_absent":true}'
event='{"data":"e30="}'
start api bridge
post "$id" 403 bucket/invoices/put "$create"
post "$id" 403 topic/order-placed/publish "$event"
start worker bridge
post "$id" 403 secret/ReportsKey/get '{}'
post "$id" 403 bucket/invoices/put "$key"
start api emulator
api=$id
start worker emulator
worker=$id
post "$api" 200 secret/ReportsKey/get '{}'
jq -e '(.data | @base64d) == "synthetic"' <<<"$reply" >/dev/null
post "$worker" 403 secret/ReportsKey/get '{}'
post "$api" 403 topic/order-placed/publish "$event"
post "$api" 403 subscription/issue-receipt/pull '{}'
post "$api" 403 subscription/issue-receipt/ack '{"token":"1"}'
post "$api" 403 subscription/issue-receipt/retry '{"token":"1"}'
post "$worker" 200 topic/order-placed/publish "$event"
for action in retry ack; do
    post "$worker" 200 subscription/issue-receipt/pull '{}'
    token=$(jq -ce 'select(.data=="e30=" and .token!="") | {token}' <<<"$reply")
    post "$worker" 200 "subscription/issue-receipt/$action" "$token"
done
post "$worker" 404 subscription/issue-receipt/pull '{}'
for container in "$api" "$worker"; do
    post "$container" 403 bucket/invoices/list '{}'
    post "$container" 403 bucket/invoices/delete "$key"
    post "$container" 403 bucket/invoices/attrs "$key"
    post "$container" 403 bucket/invoices/get-version '{"key":"1.json","version":"v1"}'
    post "$container" 403 bucket/invoices/delete-version '{"key":"1.json","version":"v1"}'
    post "$container" 403 bucket/invoices/put-if-match '{"key":"1.json","if_match":"s3:abc","headers":{"content_type":"text/plain","metadata":{}},"data":"YQ=="}'
    for direction in download upload; do
        post "$container" 403 "bucket/invoices/sign-$direction" '{"key":"1.json","ttl_seconds":60}'
    done
done
post "$api" 403 bucket/invoices/put "$create"
post "$worker" 403 bucket/invoices/put "$key"
post "$api" 404 bucket/invoices/get "$key"
post "$worker" 200 bucket/invoices/put "$create"
post "$worker" 403 bucket/invoices/put '{"key":"1.json","data":"YQ==","if_absent":false}'
post "$worker" 409 bucket/invoices/put '{"key":"1.json","data":"YQ==","if_absent":true}'
for container in "$worker" "$api"; do
    post "$container" 200 bucket/invoices/get "$key"
    jq -e '.data=="e30="' <<<"$reply" >/dev/null
done
printf 'Scoped loopback providers: API reads, worker delivery, atomic receipt creation and denied operations passed\n'
