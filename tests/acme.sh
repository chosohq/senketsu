#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
net="sk-acme-$$-$RANDOM"
site=orders.example.test
pki=$(mktemp -d)
pebble=ghcr.io/letsencrypt/pebble:v2.10.3@sha256:0c81f05db371f436c97fb894bd6d2ab8fc9c8e2ce40f8bef8a8e15941bcd75ef
openssl_image=alpine/openssl@sha256:f401ae0371b85a817461243aed367f9381e71189c284c8939d6f0addd97ab002
export SENKETSU_PKI="$pki" SENKETSU_NETWORK="$net" SENKETSU_DOMAIN="$site" SENKETSU_ACME_EMAIL=ops@example.org
compose=(docker compose -p "$net" -f deploy/secure/compose.yaml -f deploy/acme/compose.yaml)
caddy=$("${compose[@]}" config --format json | jq -er .services.acme.image)
cleanup() {
    if (( $? != 0 )); then
        docker logs "$net-client" 2>&1 | tail -12 >&2 || true
        docker logs "$net-ca" 2>&1 | tail -12 >&2 || true
    fi
    docker rm -fv "$net-client" "$net-ca" "$net-edge" >/dev/null 2>&1 || true
    docker volume rm "$net-certs" >/dev/null 2>&1 || true
    docker network rm "$net" >/dev/null 2>&1 || true
    rm -rf -- "$pki"
}
trap cleanup EXIT

adapt() {
    docker run --rm --network none --user 65530:65530 --read-only --cap-drop ALL \
        -v "$PWD/deploy/acme:/etc/caddy:ro" -e SENKETSU_ACME_MODE="$1" \
        -e SENKETSU_DOMAIN="$2" -e SENKETSU_ACME_EMAIL -e SENKETSU_DIRECTORY=https://invalid.test \
        --entrypoint sh "$caddy" /etc/caddy/start.sh adapt
}
for mode in staging production; do
    issuer=acme-staging-v02
    if [[ $mode == production ]]; then issuer=acme-v02; fi
    adapt "$mode" "$site" | jq -e --arg ca "https://$issuer.api.letsencrypt.org/directory" '
        .apps.tls.automation.policies[0].issuers |
        length == 1 and .[0].ca == $ca and .[0].challenges["tls-alpn"].disabled' >/dev/null
    SENKETSU_ACME_MODE=$mode "${compose[@]}" config --format json |
        jq -e --arg name "${net}_acme-data-$mode" '.volumes["acme-data"].name == $name' >/dev/null
done
if adapt invalid "$site" >/dev/null 2>&1 || adapt production 'bad name' >/dev/null 2>&1; then
    echo "Invalid ACME configuration accepted" >&2
    exit 1
fi

issue() {
    local file=$1 name=$2
    openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
        -subj "/CN=$name" -keyout "$file.key" -out "$file.csr"
    openssl x509 -req -days 1 -in "$file.csr" -CA ca.crt -CAkey ca.key -CAcreateserial \
        -extfile <(printf 'basicConstraints=critical,CA:FALSE\nsubjectAltName=DNS:%s\n' "$name") \
        -out "$file.crt"
    rm "$file.csr"
}
(
    cd "$pki"
    mkdir -m 711 acme upstream issuer
    openssl req -new -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 \
        -subj /CN=fixture -keyout ca.key -out ca.crt -addext basicConstraints=critical,CA:TRUE
    issue acme/client gateway
    issue caller client
    issue upstream/server api.internal
    issue issuer/server pebble
    cp ca.crt acme/callers.crt
    cp ca.crt acme/edge-ca.crt
    cp ca.crt upstream/ca.crt
    docker run --rm -v "$pki/acme:/mount" --entrypoint sh "$openssl_image" -ec 'chown 65530:65530 /mount/*'
    jq -n '{pebble:{listenAddress:"0.0.0.0:14000",managementListenAddress:"0.0.0.0:15000",
        certificate:"/issuer/server.crt",privateKey:"/issuer/server.key",httpPort:80,tlsPort:443,
        keyAlgorithm:"ecdsa",profiles:{default:{description:"renewal test",validityPeriod:105}}}}' > issuer/pebble.json
)
docker network create "$net" >/dev/null
docker run -d --network "$net" --name "$net-ca" --network-alias pebble -p 127.0.0.1::15000 \
    -v "$pki/issuer:/issuer:ro" -e PEBBLE_VA_NOSLEEP=1 -e PEBBLE_WFE_NONCEREJECT=0 \
    "$pebble" -config /issuer/pebble.json -dnsserver 127.0.0.11:53 >/dev/null
docker run -d --network "$net" --name "$net-edge" --network-alias edge \
    -v "$pki/upstream:/tls:ro" "$openssl_image" s_server -accept 8443 -www -quiet \
    -cert /tls/server.crt -key /tls/server.key -CAfile /tls/ca.crt -Verify 2 -verify_return_error >/dev/null
admin=$(docker port "$net-ca" 15000/tcp)
curl -qfsS --retry 5 --retry-connrefused --max-time 10 --noproxy '*' --cacert "$pki/ca.crt" \
    --resolve "pebble:${admin##*:}:127.0.0.1" "https://pebble:${admin##*:}/roots/0" -o "$pki/root.crt"
install -m 644 /dev/null "$pki/renew.env"
docker run -d --name "$net-client" --user 65530:65530 --cap-drop ALL --security-opt no-new-privileges \
    --read-only --network "$net" --network-alias "$site" -p 127.0.0.1::443 \
    -v "$net-certs:/data" -v "$pki/acme:/run/tls:ro" -v "$PWD/deploy/acme/Caddyfile:/etc/caddy/Caddyfile:ro" \
    -e SSL_CERT_FILE=/run/tls/edge-ca.crt -e SENKETSU_DOMAIN -e SENKETSU_ACME_EMAIL \
    -v "$pki/renew.env:/run/renew.env:ro" -e SENKETSU_DIRECTORY=https://pebble:14000/dir \
    "$caddy" caddy run --config /etc/caddy/Caddyfile --envfile /run/renew.env >/dev/null

endpoint() {
    local address
    address=$(docker port "$net-client" 443/tcp)
    port=${address##*:}
}
serial() {
    curl -qfs --max-time 3 --noproxy '*' --resolve "$site:$port:127.0.0.1" \
        --cacert "$pki/root.crt" --cert "$pki/caller.crt" --key "$pki/caller.key" \
        "https://$site:$port/" -o /dev/null -w '%{certs}' |
        openssl x509 -noout -serial 2>/dev/null
}
wait_for_serial() {
    local old=$1 deadline=$((SECONDS+90))
    until current=$(serial) && [[ $current != "$old" && -n $current ]]; do
        if (( SECONDS >= deadline )); then
            printf 'Timed out waiting for a trusted certificate%s\n' "${old:+ replacing $old}" >&2
            return 1
        fi
        sleep 1
    done
}
endpoint
wait_for_serial ""
first=$current
if curl -qfs --max-time 5 --noproxy '*' --cacert "$pki/root.crt" \
    --resolve "$site:$port:127.0.0.1" "https://$site:$port/" -o /dev/null; then
    echo "Managed ingress did not require client authentication" >&2
    exit 1
fi
docker pause "$net-ca" >/dev/null
printf 'SENKETSU_RENEW_CHECK=2s\n' > "$pki/renew.env"
docker restart "$net-client" >/dev/null
endpoint
wait_for_serial ""
if [[ $current != "$first" ]]; then
    printf 'Restart served %s instead of %s with Pebble paused\n' "$current" "$first" >&2
    exit 1
fi
printf 'Restart reused %s with Pebble paused\n' "$current"
docker unpause "$net-ca" >/dev/null
wait_for_serial "$first"
printf 'Verified HTTP-01, mTLS, restart persistence and automatic renewal (%s -> %s)\n' "$first" "$current"
