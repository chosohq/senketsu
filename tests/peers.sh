#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
if [[ $# == 0 ]]; then
    exec unshare --user --map-root-user --net sh -ec 'ip link set lo up; exec bash tests/peers.sh isolated'
fi
[[ $1 == isolated && $# == 1 ]]
[[ $(readlink /proc/self/ns/net) != "$(readlink /proc/1/ns/net)" ]]
[[ $(ip -o link show | cut -d: -f2) == ' lo' ]]

root=$PWD
tmp=$(mktemp -d)
pids=()
cleanup() {
    for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
    wait || true
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
SENKETSU_ENTRY=peers.main bin/senketsu build -o "$tmp/peers"
cd "$tmp"
unset SENKETSU_DEV SENKETSU_SQL SENKETSU_BIND_ALL
export SENKETSU_SECURITY_PROFILE=external SENKETSU_TARGET=self-hosted
export SENKETSU_PEER_SOCKET="$tmp/catalog.sock" SENKETSU_PEER_BIND=127.0.0.1:9543
export SENKETSU_PEER_ADDRESS=$SENKETSU_PEER_BIND SENKETSU_SERVICE_CATALOG=http://127.0.0.1:9510

ca() {
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 \
        -subj "/CN=$1" -keyout "$1.key" -out "$1.crt" -addext 'basicConstraints=critical,CA:TRUE' \
        -addext 'keyUsage=critical,keyCertSign'
}
issue() {
    local file=$1 name=$2 ca=$3 usage=$4
    openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
        -subj "/CN=$name" -keyout "$file.key" -out "$file.csr"
    openssl x509 -req -days 1 -in "$file.csr" -CA "$ca.crt" -CAkey "$ca.key" -CAcreateserial \
        -extfile <(printf 'basicConstraints=critical,CA:FALSE\nextendedKeyUsage=%s\nsubjectAltName=DNS:%s\n' "$usage" "$name") \
        -out "$file.crt"
    cp "$file.crt" "$file.pem"
    openssl pkey -in "$file.key" >>"$file.pem"
}
pin() {
    openssl x509 -in "$1.crt" -outform DER | sha256sum | cut -d' ' -f1
}
ca callers
ca servers
issue catalog catalog.internal servers serverAuth
issue wrong wrong.internal servers serverAuth
issue foreign catalog.internal callers serverAuth
issue reports reports callers clientAuth
issue indexer indexer callers clientAuth
issue unlisted reports callers clientAuth
issue untrusted reports servers clientAuth
jq -n --arg reports "$(pin reports)" --arg indexer "$(pin indexer)" --arg untrusted "$(pin untrusted)" \
    '[{service:"reports",sha256:$reports},{service:"indexer",sha256:$indexer},{service:"reports",sha256:$untrusted}]' >peers.json

proxy() {
    haproxy -c -q -f "$root/deploy/peers/$1.cfg"
    haproxy -db -f "$root/deploy/peers/$1.cfg" &
    pids+=("$!")
}
reject_server() {
    kill "${pids[-1]}"
    wait "${pids[-1]}" || true
    unset 'pids[-1]'
    cp "$1.pem" catalog.pem
    proxy catalog
    wait_for --cacert "$2.crt" --resolve "$3:9543:127.0.0.1" "https://$3:9543$private" \
        --cert reports.pem -H "$tenant"
    [[ $(code "$public/reports/7") == 502 ]]
}
request() {
    curl -q -sS --noproxy '*' --max-time 8 "$@"
}
code() {
    request -o /dev/null -w '%{http_code}' "$@"
}
wait_for() {
    local deadline=$((SECONDS+15))
    until request -f "$@" >/dev/null 2>&1; do
        for pid in "${pids[@]}"; do kill -0 "$pid"; done
        (( SECONDS < deadline )) || { echo 'Peer did not become ready' >&2; exit 1; }
        sleep .1
    done
}

./peers catalog &
pids+=("$!")
haproxy -db -f /dev/stdin <<'EOF' &
listen external
    mode http
    bind 127.0.0.1:9610
    timeout connect 1s
    timeout server 1s
    timeout client 1s
    stick-table type ip size 10 store http_req_cnt
    http-request track-sc0 src
    http-request return status 200 content-type text/plain lf-string "%[sc_http_req_cnt(0)]"
EOF
pids+=("$!")
proxy reports
PORT=9500 ./peers &
pids+=("$!")
proxy catalog
public=http://127.0.0.1:9500
private=/internal/books/7
tls=(--cacert servers.crt --resolve catalog.internal:9543:127.0.0.1 "https://catalog.internal:9543$private")
tenant='X-Senketsu-Meta-Ctx-Tenant: Im5vcnRoIg'
spoof=(-H 'X-Senketsu-Caller: reports' -H "X-Senketsu-Peer-SHA256: $(pin reports)" \
    -H "x-senketsu-peer-sha256: $(pin reports)" -H 'X-Senketsu-Meta-Ctx-Caller: InJlcG9ydHMi')
wait_for "$public/reports/7"
[[ $(stat -c %a "$SENKETSU_PEER_SOCKET") == 600 ]]
[[ $(code "$public$private" "${spoof[@]}") == 404 ]]
[[ $(code --unix-socket "$SENKETSU_PEER_SOCKET" "http://localhost$private" -H "$tenant" -H 'X-Senketsu-Caller: reports') == 401 ]]
for id in 7 42 123; do
    [[ $(code "$public/reports/$id" "${spoof[@]}" -H 'X-Senketsu-Meta-Ctx-Tenant: ImZvcmdlZCI') == 403 ]]
    request -f -D headers "$public/reports/$id" -H 'X-Senketsu-Caller: indexer' \
        -H "X-Senketsu-Peer-SHA256: $(pin indexer)" \
        -H 'traceparent: 00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-00' >answer
    trace=$(grep -i '^x-trace-id: ' headers | tr -d '\r' | cut -d' ' -f2)
    [[ $trace =~ ^[0-9a-f]{32}$ && $trace != 4bf92f3577b34da6a3ce929d0e0e4736 ]]
    jq -e --argjson id "$id" --arg trace "$trace" \
        '. == {id:$id,caller:"reports",tenant:"north",trace:$trace}' answer >/dev/null
done
request -f "${tls[@]}" --cert reports.pem -H "$tenant" -H "X-Senketsu-Peer-SHA256: $(pin indexer)" \
    -H 'X-Senketsu-Caller: indexer' | jq -e '.caller == "reports"' >/dev/null
[[ $(request -f http://127.0.0.1:9610/) == 1 ]]
[[ $(request -o /dev/null -w '%{http_code} %{redirect_url}' --cacert servers.crt --cert reports.pem \
    --resolve catalog.internal:9543:127.0.0.1 https://catalog.internal:9543/internal/books/latest \
    -H "$tenant") == '307 http://127.0.0.1:9610/books/7' ]]
[[ $(request -o /dev/null -w '%{http_code} %{redirect_url}' "$SENKETSU_SERVICE_CATALOG/internal/books/latest" \
    -H "$tenant") == '307 ' ]]
[[ $(code "$public/reports/latest") == 502 ]]
[[ $(request -f http://127.0.0.1:9610/) == 2 ]]
for cert in indexer unlisted; do
    [[ $(code "${tls[@]}" --cert "$cert.pem" -H "$tenant" "${spoof[@]}") == 403 ]]
done
if request "${tls[@]}" "${spoof[@]}" -H "$tenant" >/dev/null 2>&1 ||
    request "${tls[@]}" --cert untrusted.pem "${spoof[@]}" -H "$tenant" >/dev/null 2>&1; then
    echo "Expected TLS rejection for a missing or untrusted client certificate" >&2
    exit 1
fi
reject_server wrong servers wrong.internal
reject_server foreign callers catalog.internal
kill "${pids[0]}"
wait "${pids[0]}"
unset 'pids[0]'
[[ ! -e $SENKETSU_PEER_SOCKET ]]
echo 'Authenticated peer calls, context propagation, redirect isolation and certificate checks passed.'
