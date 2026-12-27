#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
image=$1
catalog=$2
tmp=$(mktemp -d)
net=sk-runtime-$$-$RANDOM
cleanup() {
    docker rm -fv "$net-app" "$net-a" "$net-b" >/dev/null 2>&1 || true
    docker network rm "$net" >/dev/null 2>&1 || true
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

base64 -d >"$tmp/runtime.pb" <<'PROTO'
CiIKCm9wYXF1ZS05MjMSB2xpYnJhcnkiB3ByZXZpZXcoBDAFErwBCooBCiMKAWcSBGVkZ2U6FWh0dHA6Ly90ZXN0LmxvY2FsaG9zdDoBKhJECgdjbHVzdGVyEhgKBnNlcnZlchIMYm9va3MtYjo1NDMyGAEaHwoIZGF0YWJhc2USBWJvb2tzGgVib29rcyIFEgFyIGRKHQoEcGFnZRIIUGFnZVNpemUaB2NhdGFsb2cqAjIwEi0SKwoBchIPbGlicmFyeV9ydW50aW1lGhUSE0xJQlJBUllfREJfUEFTU1dPUkQaQQoHZGVwLTkyMxIGCICL0rsGIgFnKgkKB2NhdGFsb2cqCAoGcmVhZGVyWgZhYmMxMjOCAQ1jYXRhbG9nLmluZGV4
PROTO
gzip -nc "$tmp/runtime.pb" >"$tmp/runtime.gz"
printf 'gzip:%s' "$(base64 -w0 "$tmp/runtime.gz")" >"$tmp/inline.gz"
base64 -w0 "$tmp/runtime.pb" >"$tmp/inline"
printf '%s' "$(base64 -w32 "$tmp/runtime.pb")" >"$tmp/wrapped"
tr '+/' '-_' <"$tmp/inline.gz" | tr -d '=' >"$tmp/url"
base64 -d >"$tmp/stable.pb" <<'PROTO'
ChYSB2xpYnJhcnkiB3N0YWdpbmcoAjADEqcBCnYKJAoBMBIEZWRnZToWaHR0cDovL3N0YWdlLmxvY2FsaG9zdDoBKhIyCgEzEhMKATQSDGJvb2tzLWE6NTQzMhgBGhgKATISBWJvb2tzGgVib29rcyIFEgExIGRKGgoBNRIIUGFnZVNpemUaB2NhdGFsb2cqAjIwEi0SKwoBMRIPbGlicmFyeV9ydW50aW1lGhUSE0xJQlJBUllfREJfUEFTU1dPUkQaLiIBMCoJCgdjYXRhbG9nKggKBnJlYWRlcjICUgA6AIIBDWNhdGFsb2cuaW5kZXg=
PROTO
printf '%s' 'gzip:H4sIAAAAAAAA/z2OzUrDQBSFe6M19aIIt1jKrCS4kEjTdNpuZtfSjSJYkoW4CtNmSAdjRiajqEtfxtfsL10dOOfw8WGH/FIvrLQ/gV87WeiquPPiE/oH/MJbhJhOVV4o0Vk59yH6/e1HRaVZynJlaicgJI4wpDbCiC4WxrzVPSnGoyHvAusicGruSraPoEkwuMkfGcKYWvMNK9W/ivlL6WRpitDjMfXoHmFAVwevzH5WTr8rdk3tp4dpMkles9k0m0/S9OU5mbEogDg8xyOihWdWyVxZ7iUN0fiDy8MS6SpX32utu6n68gAAAA==' >"$tmp/stable.inline"
jq -n '{
  "$schema":"https://encore.dev/schemas/v2/infra.schema.json",
  metadata:{app_id:"library", env_name:"staging", env_type:"production", cloud:"aws"},
  hosted_services:["catalog","reader"],hosted_workers:["catalog.index"],hosted_gateways:["edge"],
  gateways:{edge:{origins:["http://stage.localhost","*"]}},
  sql_servers:[{host:"books-a:5432",tls_config:{disabled:true},databases:{
     books:{username:"library_runtime",password:{"$env":"LIBRARY_DB_PASSWORD"}}}}],
  app_configs:[{name:"PageSize",service:"catalog",value:20}]
}' >"$tmp/infra"
jq '.metadata={app_id:"library",env_name:"preview",env_type:"test",cloud:"azure"} |
    .gateways.edge.origins[0]="http://test.localhost" | .sql_servers[0].host="books-b:5432"' "$tmp/infra" >"$tmp/infra-b"
jq -nc '{
  environment:{app_id:"opaque-923",app_slug:"library",env_name:"preview",env_type:"test",cloud:5},
  deployment:{deploy_id:"dep-923",deployed_at:"2025-01-01T00:00:00Z",revision:"abc123",
    hosted_services:[{name:"catalog"},{name:"reader"}],hosted_workers:["catalog.index"],hosted_gateways:["g"]},
  infra:{resources:{
    gateways:[{rid:"g",encore_name:"edge",origins:["http://test.localhost","*"]}],
    sql_clusters:[{rid:"cluster",servers:[{rid:"server",host:"books-b:5432",kind:"primary"}],
       databases:[{rid:"database",encore_name:"books",cloud_name:"books",conn_pools:[{role_rid:"r",max_connections:100}]}]}],
    app_configs:[{rid:"page",encore_name:"PageSize",services:["catalog"],value:"MjA="}]},
    credentials:{sql_roles:[{rid:"r",username:"library_runtime",password:{source:{env:"LIBRARY_DB_PASSWORD"}}}]}}
}' >"$tmp/runtime"
printf '%s' "$(<"$tmp/runtime")" >"$tmp/inline.json"
chmod 0444 "$tmp"/*

checksum() { sha256sum <"$tmp/$1" | cut -d' ' -f1; }
input() {
    local mode=$1 file=$2
    args=(-e "SENKETSU_RUNTIME_SHA256=$(checksum "$file")")
    case $mode in
        infra) args+=(-v "$tmp/$file:/etc/infra:ro" -e ENCORE_INFRA_CONFIG_PATH=/etc/infra) ;;
        file) args+=(-v "$tmp/$file:/etc/runtime:ro" -e ENCORE_RUNTIME_CONFIG_PATH=/etc/runtime) ;;
        inline) args+=(-e "ENCORE_RUNTIME_CONFIG=$(<"$tmp/$file")") ;;
    esac
}
reject() {
    local expected=$1 status=0
    shift
    timeout 15 docker run --rm --read-only --network none "${args[@]}" "$@" "$image" >"$tmp/log" 2>&1 || status=$?
    if [[ $status != 1 ]] || ! grep -Fqx "senketsu: $expected" "$tmp/log"; then
        printf 'Expected launcher refusal: %s (status %s)\n' "$expected" "$status" >&2
        exit 1
    fi
    if grep -Fq 'sensitive-marker-31' "$tmp/log"; then exit 1; fi
}
input infra infra
reject 'Missing SQL deployment value'
unset SENKETSU_RUNTIME_SHA256
reject 'Missing workload checksum' -e SENKETSU_RUNTIME_SHA256
reject 'Mounted bindings do not match the deployment' -e "SENKETSU_RUNTIME_SHA256=$(checksum runtime)"
reject 'Conflicting native workload file' -v "$tmp/infra:/app/runtime.json:ro"
reject 'Empty ENCORE_INFRA_CONFIG_PATH' -e ENCORE_INFRA_CONFIG_PATH= -e "ENCORE_RUNTIME_CONFIG=$(<"$tmp/inline")"
reject 'Cannot read ENCORE_INFRA_CONFIG_PATH' -e ENCORE_INFRA_CONFIG_PATH=/missing -e "ENCORE_RUNTIME_CONFIG=$(<"$tmp/inline")"
reject 'Reserved workload scope' -e SENKETSU_RUNTIME_SCOPE=forged
reject 'Conflicting deployment bindings' -e SENKETSU_DB_BOOKS=sensitive-marker-31 -e LIBRARY_DB_PASSWORD=fixture
input file runtime.pb
reject 'Empty ENCORE_RUNTIME_CONFIG' -e ENCORE_RUNTIME_CONFIG=
jq '(.resources[] | select(.kind=="subscription")).service |= (if .=="reader" then "catalog" else "reader" end) |
    (.uses[] | select(.kind=="subscription")).service |= (if .=="reader" then "catalog" else "reader" end)' "$catalog" >"$tmp/swapped"
chmod 0444 "$tmp/swapped"
status=0
timeout 15 docker run --rm --read-only --network none "${args[@]}" -e LIBRARY_DB_PASSWORD=fixture \
    -v "$tmp/swapped:/app/catalog.json:ro" "$image" >"$tmp/log" 2>&1 || status=$?
[[ $status == 1 ]]
grep -Fxq 'Invalid bindings' "$tmp/log"
input file inline
reject 'Invalid or unsupported runtime protobuf'
input inline inline
reject 'Mounted bindings do not match the deployment' -e "ENCORE_RUNTIME_CONFIG=$(<"$tmp/wrapped")"
printf '%s' 'gzip:bm90LWd6aXA=' >"$tmp/invalid"
input inline invalid
reject 'Invalid or oversized runtime gzip'
for issue in app_slug env_type cluster worker role; do
    jq -c --arg issue "$issue" '
        if $issue=="app_slug" then .environment.app_slug="foreign"
        elif $issue=="env_type" then .environment.env_type="preview"
        elif $issue=="cluster" then .infra.resources.sql_clusters=[]
        elif $issue=="worker" then .deployment.hosted_workers=[]
        else .infra.credentials.sql_roles[0].rid="other" end' "$tmp/runtime" >"$tmp/error-$issue"
    chmod 0444 "$tmp/error-$issue"
    input file "error-$issue"
    case $issue in
        app_slug) reject 'Workload does not match this application' ;;
        env_type) reject 'Invalid runtime configuration enum' ;;
        cluster) reject 'SQL bindings do not cover this workload' ;;
        worker) reject 'Workload placement does not match this image' ;;
        role) reject 'Invalid or unsupported SQL binding' ;;
    esac
done

docker network create "$net" >/dev/null
POSTGRES_PASSWORD=$(openssl rand -hex 20)
LIBRARY_DB_PASSWORD="synthetic:@/%?$(openssl rand -hex 16)"
export POSTGRES_PASSWORD LIBRARY_DB_PASSWORD
for db in a b; do
    docker run -d --name "$net-$db" --network "$net" --network-alias "books-$db" \
        -e POSTGRES_DB=books -e POSTGRES_PASSWORD -e LIBRARY_DB_PASSWORD postgres:17-alpine >/dev/null
    deadline=$((SECONDS+45))
    until docker exec "$net-$db" pg_isready -qh 127.0.0.1 -U postgres -d books; do
        (( SECONDS < deadline )) || exit 1
        sleep .25
    done
    rows=2
    if [[ $db == b ]]; then rows=5; fi
    {
        printf '\\set ON_ERROR_STOP on\n'
        cat deploy/workloads/init.sql deploy/workloads/migrations/1_books.up.sql
        printf 'INSERT INTO books SELECT generate_series(1,%s);\n' "$rows"
    } | docker exec -i "$net-$db" psql -q -U postgres -d books
done

run() {
    local mode=$1 file=$2 expected=$3 deadline url
    shift 3
    input "$mode" "$file"
    docker run -d --name "$net-app" --read-only --network "$net" -p 127.0.0.1::9400 \
        -v "$catalog:/app/catalog.json:ro" -e LIBRARY_DB_PASSWORD "${args[@]}" "$@" "$image" >/dev/null
    [[ $(docker inspect -f '{{.Image}}' "$net-app") == "$image" ]]
    url=http://$(docker port "$net-app" 9400/tcp)
    deadline=$((SECONDS+20))
    until curl -qfs --noproxy '*' --max-time 2 "$url/books" >"$tmp/result"; do
        if [[ $(docker inspect -f '{{.State.Running}}' "$net-app") != true || $SECONDS -ge $deadline ]]; then
            docker logs "$net-app"
            exit 1
        fi
        sleep .25
    done
    jq -e --argjson expected "$expected" --arg file "$file" '
        .count==$expected and .metadata.app_slug=="library" and .metadata.deploy.worker==null and
        (.metadata.deploy.hosted_services | map(.name))==["catalog","reader"] and
        if $expected==2 then .origin=="http://stage.localhost" and .metadata.app_id=="" and
          .metadata.environment=={name:"staging",type:"production",cloud:"aws"}
        else .origin=="http://test.localhost" and
          .metadata.environment=={name:"preview",type:"test",cloud:"azure"} and
          if $file=="infra-b" then .metadata.app_id=="" else
            .metadata.app_id=="opaque-923" and .metadata.build.revision=="abc123" and .metadata.deploy.id=="dep-923" and
            .metadata.deploy.deploy_time=="2025-01-01T00:00:00Z" end end' "$tmp/result" >/dev/null
    curl -qfs --noproxy '*' --max-time 3 "$url/books" | cmp "$tmp/result" -
    printf '%s/%s: ' "$mode" "$file"
    jq -c '{count,environment:.metadata.environment}' "$tmp/result"
    docker rm -fv "$net-app" >/dev/null
}
run infra infra 2 -e ENCORE_RUNTIME_CONFIG=bad -e ENCORE_RUNTIME_CONFIG_PATH=/missing
run infra infra-b 5
run inline stable.inline 2
for file in inline inline.gz wrapped url inline.json; do run inline "$file" 5 -e ENCORE_RUNTIME_CONFIG_PATH=/missing; done
run file stable.pb 2
for file in runtime runtime.pb runtime.gz; do run file "$file" 5; done
run infra infra 2
