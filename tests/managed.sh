#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
cd "$(dirname "$0")/.."
export SENKETSU_IMAGE=${1:-senketsu-storefront}
export SENKETSU_TARGET=self-hosted SENKETSU_DATA_MODE=managed SENKETSU_REDIS_MODE=acl
export SENKETSU_PG_HOST=database.test SENKETSU_REDIS_HOST=primary.cache.test
export SENKETSU_NETWORK="sk-managed-$$-$RANDOM"
tmp=$(mktemp -d)
export SENKETSU_PKI=$tmp
pg=$SENKETSU_NETWORK-postgres
redis=$SENKETSU_NETWORK-redis
single=$SENKETSU_NETWORK-single
base=(docker compose -p "$SENKETSU_NETWORK" --profile migrate -f deploy/secure/compose.yaml)
compose=("${base[@]}" -f deploy/managed/compose.yaml -f "$tmp/private.yaml")
cleanup() {
    "${compose[@]}" down -v --remove-orphans >/dev/null 2>&1 || true
    docker rm -fv "$single" "$redis" "$pg" >/dev/null 2>&1 || true
    docker network rm "$SENKETSU_NETWORK" >/dev/null 2>&1 || true
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'echo "Managed test failed at line $LINENO" >&2' ERR
deny() {
    local expected=$1 output
    shift
    if output=$("$@" 2>&1) || [[ $output != *"$expected"* ]]; then
        echo "Expected rejection at line ${BASH_LINENO[0]}: $expected" >&2
        printf '%s\n' "$output" | grep -vFf "$tmp/patterns" >&2 || true
        exit 1
    fi
}
printf 'services:\n  edge:\n    ports: !reset []\n' >"$tmp/private.yaml"
docker network create --internal "$SENKETSU_NETWORK" >/dev/null
"${compose[@]}" build --quiet postgres-provider
for target in aws gcp; do
    SENKETSU_TARGET=$target SENKETSU_BINDINGS=$tmp/bindings.json \
        "${base[@]}" -f deploy/secure/cloud.yaml -f deploy/managed/compose.yaml -f deploy/managed/worker.yaml \
        config --format json | jq -e '.services |
        ([.storefront,.migrate,.worker] | all(.environment.SENKETSU_DATA_MODE=="managed" and .secrets==null)) and
        (.storefront.depends_on | has("provider") and has("cache-provider") and has("postgres-provider")) and
        (.["cache-provider"] | .network_mode=="service:edge" and .ports==null and .read_only)' >/dev/null
done
issue() {
    local path=$1 name=$2 ca=$3 usage=$4 san=$5
    openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/CN=$name" \
        -keyout "$path.key" -out "$path.csr"
    openssl x509 -req -days 1 -in "$path.csr" -CA "$ca.crt" -CAkey "$ca.key" -CAcreateserial \
        -extfile <(printf 'basicConstraints=critical,CA:FALSE\nextendedKeyUsage=%s\nsubjectAltName=%s\n' "$usage" "$san") \
        -out "$path.crt"
    rm "$path.csr"
}
files() {
    docker run --rm --network none -v "$tmp:/pki" -w /pki --entrypoint /bin/sh redis:7-alpine -ec "
        $1
        chown 65532:65532 postgres/*
        chown 65533:65533 cache/*
        chown 70:70 pg/*
    "
}
(
    cd "$tmp"
    mkdir -m 711 edge postgres cache pg redis single
    for root in server callers db redis; do
        openssl req -new -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 \
            -subj "/CN=$root" -keyout "$root.key" -out "$root.crt" \
            -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign'
    done
    issue ingress api.test server serverAuth DNS:api.test
    issue caller test callers clientAuth DNS:test
    issue pg/server database.test db serverAuth DNS:database.test
    issue redis/server cache.test redis serverAuth 'DNS:*.cache.test'
    cp ingress.crt edge/ingress.pem
    openssl pkey -in ingress.key >>edge/ingress.pem
    cp callers.crt edge/
    cp db.crt postgres/ca.crt
    cp redis.crt cache/ca.crt
    cp redis.crt redis/ca.crt
    for file in owner app acl wrong; do openssl rand -hex 32 | tr -d '\n' >"$file"; done
    tr -d '\n' </proc/sys/kernel/random/uuid >uuid
    for file in owner app acl wrong uuid; do printf '%s\n' "$(<"$file")"; done >patterns
    printf '%s\n' 'local all all trust' 'hostssl orders senketsu_owner,senketsu_app all scram-sha-256' >pg/pg_hba.conf
    printf 'user default off\nuser senketsu_app on #%s ~senketsu:sessions:orders:* +get +set\n' \
        "$(sha256sum acl | cut -d' ' -f1)" >redis/users.acl
    printf 'user default on #%s ~senketsu:sessions:orders:* +get +set\n' \
        "$(sha256sum uuid | cut -d' ' -f1)" >single/users.acl
    files '
        cp owner postgres/owner.password; cp app postgres/app.password; cp acl cache/password
        chown 65531:65531 edge/*
        chown 999:1000 redis/*
    '
)
docker run -d --name "$pg" --network "$SENKETSU_NETWORK" --network-alias database.test --network-alias wrong-db.test \
    -v "$tmp/pg:/pki:ro" -e POSTGRES_HOST_AUTH_METHOD=trust postgres:16-alpine \
    -c ssl=on -c ssl_min_protocol_version=TLSv1.2 -c ssl_cert_file=/pki/server.crt \
    -c ssl_key_file=/pki/server.key -c hba_file=/pki/pg_hba.conf >/dev/null
redis_server=(redis:7-alpine redis-server --port 0 --tls-cert-file /pki/server.crt --tls-key-file /pki/server.key
    --tls-ca-cert-file /pki/ca.crt --tls-auth-clients no --aclfile /pki/users.acl)
docker run -d --name "$redis" --network "$SENKETSU_NETWORK" --network-alias primary.cache.test --network-alias wrong-redis.test \
    -v "$tmp/redis:/pki:ro" "${redis_server[@]}" --tls-port 6379 >/dev/null
ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$redis")
(
    cd "$tmp"
    issue single/server single redis serverAuth "IP:$ip"
    cp redis.crt single/ca.crt
    files 'chown 999:1000 single/*'
)
docker run -d --name "$single" --network "container:$redis" -v "$tmp/single:/pki:ro" \
    "${redis_server[@]}" --tls-port 6378 >/dev/null
admin() { docker exec -i "$pg" psql -X -v ON_ERROR_STOP=1 -U postgres "$@"; }
provision() { docker exec -i "$pg" psql -X -v ON_ERROR_STOP=1 -U provisioner -d postgres "$@"; }
deadline=$((SECONDS+45))
until [[ -n $(admin -Atqc 'SHOW listen_addresses' 2>/dev/null) ]]; do
    (( SECONDS < deadline )) || exit 1
    sleep .25
done
admin -c 'CREATE ROLE provisioner LOGIN CREATEROLE CREATEDB' >/dev/null
provision <deploy/managed/bootstrap.sql >/dev/null
for role in owner app; do
    printf '%s\n' "$(<"$tmp/$role")" "$(<"$tmp/$role")" |
        provision -c "SET password_encryption='scram-sha-256'" -c "\\password senketsu_$role" >/dev/null
done
no_leak() {
    local id
    for id in "$@"; do
        { docker inspect "$id"; docker top "$id" -eo pid,args; docker logs "$id" 2>&1; } >"$tmp/evidence"
        if grep -qFf "$tmp/patterns" "$tmp/evidence"; then echo 'Credential exposed' >&2; exit 1; fi
    done
}
sql() {
    "${compose[@]}" exec -T "$1" psql -Xw -v ON_ERROR_STOP=1 -h 127.0.0.1 -p 6432 -d orders -U "$2" -Atqc "$3"
}
up() { "${compose[@]}" up --no-build -d --wait --wait-timeout 65 "$@"; }
deny 'Invalid PostgreSQL DNS name' "${compose[@]}" run --no-deps --rm -e SENKETSU_PG_HOST=database.test:5432 migration-provider
up migration-provider
[[ $(sql migration-provider senketsu_owner 'SELECT system_user') == scram-sha-256:senketsu_owner ]]
for target in aws gcp; do
    SENKETSU_TARGET=$target "${compose[@]}" run --no-deps --rm migrate
done
deny 'Migration failed' "${compose[@]}" run --no-deps --rm -e SENKETSU_DATA_MODE=mtls migrate
no_leak "$("${compose[@]}" ps -q migration-provider)"
"${compose[@]}" rm -sf migration-provider
files 'sed -i "s/scram-sha-256/md5/" pg/pg_hba.conf'
admin -c 'SELECT pg_reload_conf()' >/dev/null
"${compose[@]}" up --no-build -d migration-provider
deadline=$((SECONDS+12))
until [[ $(sql migration-provider senketsu_owner 'SELECT system_user' 2>/dev/null) == md5:senketsu_owner ]]; do
    (( SECONDS < deadline )) || exit 1
    sleep .25
done
deny 'Migration failed' "${compose[@]}" run --no-deps --rm migrate
"${compose[@]}" rm -sf migration-provider
files 'sed -i "s/md5/scram-sha-256/" pg/pg_hba.conf; rm postgres/owner.password'
admin -c 'SELECT pg_reload_conf()' >/dev/null
docker exec -i "$pg" psql -X -v ON_ERROR_STOP=1 -d orders -U senketsu_owner <deploy/secure/grants.sql >/dev/null
up storefront
edge=$("${compose[@]}" ps -q edge)
api_ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$edge")
api() {
    curl -q -sS --max-time 10 --noproxy '*' --resolve "api.test:8443:$api_ip" --cacert "$tmp/server.crt" \
        --cert "$tmp/caller.crt" --key "$tmp/caller.key" "https://api.test:8443$1" "${@:2}"
}
if curl -q -s --max-time 10 --noproxy '*' --resolve "api.test:8443:$api_ip" --cacert "$tmp/server.crt" \
    https://api.test:8443/readyz -o /dev/null; then
    echo 'Managed ingress accepted an anonymous request' >&2
    exit 1
fi
api /readyz -f >/dev/null
api /orders -f --json '{"shopper":"fixture","total":4100,"currency":"IDR"}' | jq -e '.id == 1' >/dev/null
api /orders/1 -f | jq -e '.total == 4100' >/dev/null
[[ $(sql postgres-provider senketsu_app "SELECT ssl AND client_dn IS NULL AND system_user = 'scram-sha-256:senketsu_app'
    FROM pg_catalog.pg_stat_ssl WHERE pid = pg_backend_pid()") == t ]]
deny 'authentication failed' sql postgres-provider senketsu_owner 'SELECT 1'
deny 'permission denied' sql postgres-provider senketsu_app 'DELETE FROM orders WHERE false'
[[ $(admin -d orders -Atqc "SELECT NOT EXISTS (SELECT FROM pg_stat_activity WHERE usename='senketsu_owner')
    AND NOT has_schema_privilege('senketsu_app','senketsu_internal','USAGE')") == t ]]
direct() { docker exec -i "$1" redis-cli --tls --cacert /pki/ca.crt -p "$2" --raw -e; }
deny NOAUTH docker exec "$redis" redis-cli --tls --cacert /pki/ca.crt --raw -e GET senketsu:sessions:orders:1
deny NOAUTH docker exec "$single" redis-cli --tls --cacert /pki/ca.crt -p 6378 --raw -e GET senketsu:sessions:orders:1
printf 'AUTH senketsu_app %s\nGET senketsu:sessions:orders:1\n' "$(<"$tmp/acl")" | direct "$redis" 6379 |
    tail -n 1 | jq -e '.total == 4100' >/dev/null
cache() { docker run --rm --network "container:$edge" redis:7-alpine redis-cli -3 -p 6380 --raw -e "$@"; }
cache GET senketsu:sessions:orders:1 | jq -e '.total == 4100' >/dev/null
deny NOPERM cache GET senketsu:other:orders:1
deny NOPERM cache TTL senketsu:sessions:orders:1
no_leak "$pg" "$redis" "$("${compose[@]}" ps -q postgres-provider)" "$("${compose[@]}" ps -q cache-provider)"
reject() {
    "${compose[@]}" up --no-build -d --no-deps --force-recreate migration-provider cache-provider
    local deadline=$((SECONDS+12))
    until [[ $(cache PING 2>/dev/null) == PONG ]]; do
        (( SECONDS < deadline )) || exit 1
        sleep .25
    done
    deny "${1:-FATAL}" sql migration-provider senketsu_owner 'SELECT 1'
    deny 'upstream failure' cache GET senketsu:sessions:orders:ready
    [[ $(api /readyz -o /dev/null -w '%{http_code}') == 503 ]]
    no_leak "$("${compose[@]}" ps -q migration-provider)" "$("${compose[@]}" ps -q cache-provider)"
}
files 'cp owner postgres/owner.password'
SENKETSU_PG_HOST=wrong-db.test SENKETSU_REDIS_HOST=wrong-redis.test reject
files 'cp wrong postgres/owner.password; cp wrong cache/password'
reject 'password authentication failed'
files 'cp owner postgres/owner.password; cp acl cache/password; cp callers.crt postgres/ca.crt; cp callers.crt cache/ca.crt'
reject
files 'cp db.crt postgres/ca.crt; cp redis.crt cache/ca.crt; cp uuid cache/password'
export SENKETSU_REDIS_MODE=memorystore SENKETSU_REDIS_HOST=$ip
up --no-deps --force-recreate cache-provider
[[ $(cache SET senketsu:sessions:orders:single valid) == OK ]]
printf 'AUTH %s\nGET senketsu:sessions:orders:single\n' "$(<"$tmp/uuid")" | direct "$single" 6378 | tail -n 1 | grep -x valid >/dev/null
api /readyz -f >/dev/null
no_leak "$single" "$("${compose[@]}" ps -q cache-provider)"
printf 'Managed providers: TLS, SCRAM, Redis ACL and AUTH, Blood migration and checkout, rejects and redaction passed\n'
