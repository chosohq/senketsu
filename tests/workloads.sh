#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"
fixtures=deploy/workloads
catalog=$fixtures/library.json
split=$fixtures/split.json
grouped=$fixtures/grouped.json
tmp=$(mktemp -d)
project=senketsu-workloads-$$-$RANDOM
package() { bin/senketsu package "$@"; }
compose() { docker compose --env-file /dev/null -p "$project-$mode" -f "$tmp/$mode/compose.json" "$@"; }
cleanup() {
    for mode in split grouped; do
        if [[ -s $tmp/$mode/compose.json ]]; then
            compose --profile tasks down --volumes --remove-orphans >/dev/null 2>&1 || true
        fi
        if [[ -s $tmp/$mode/images ]]; then
            xargs -r docker image rm < "$tmp/$mode/images" >/dev/null || true
        fi
    done
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

reject() {
    if package "$@" > "$tmp/out" 2> "$tmp/error"; then
        printf 'Invalid workload input accepted\n' >&2
        exit 1
    fi
    [[ ! -s $tmp/out && -s $tmp/error ]]
    if grep -q never-output "$tmp/error"; then exit 1; fi
}

bin/senketsu plan > "$tmp/storefront"
printf '%s\n' '{"groups":{"web":["orders","reports"],"back":["pricing","receipts"]}}' > "$tmp/groups"
package plan "$tmp/storefront" "$tmp/groups" development | jq -e --slurpfile catalog "$tmp/storefront" '
    ([.workloads[].service_grants | to_entries[] | .key as $service | .value[] + {service:$service}] | sort)
        == ($catalog[0].uses | sort)
    and .workloads.web.service_discovery.pricing.base_url == "http://back:9400"
    and .workloads.web.colocated == ["orders"]
    and any(.workloads.back.workload_grants[]; .kind == "subscription" and .action == "consume")
' >/dev/null
package plan "$catalog" "$split" development > "$tmp/dev"
jq '.services |= reverse | .resources |= reverse | .uses |= reverse' "$catalog" > "$tmp/reordered"
package plan "$tmp/reordered" "$split" development | cmp "$tmp/dev" -
jq -e '
    .placement == {catalog:"data", reader:"web"} and .workers == {"catalog.index":"data"}
    and .workloads.data.hosted_workers == ["catalog.index"] and .workloads.web.hosted_workers == []
    and .workloads.web.hosted_gateways == ["edge"] and .workloads.data.hosted_gateways == []
    and .workloads.web.service_discovery.catalog.base_url == "http://data:9400"
    and .workloads.web.runtime_env == [] and .workloads.web.app_configs == {}
    and .workloads.data.runtime_env == ["SENKETSU_DB_BOOKS"] and .workloads.data.app_configs.catalog.PageSize == 20
    and .gateways.edge.canonical == "http://books.localhost"
' "$tmp/dev" >/dev/null
package plan "$catalog" "$grouped" preview > "$tmp/preview"
jq -e '
    .metadata.environment == {type:"ephemeral",name:"pr-42"}
    and .gateways.edge.canonical == "http://preview.localhost"
    and .workloads.library.app_configs.catalog.PageSize == 1
    and .workloads.library.hosted_services == ["catalog","reader"]
    and .workloads.library.hosted_workers == ["catalog.index"]
    and .workloads.library.colocated == ["catalog"] and .workloads.library.service_discovery == {}
' "$tmp/preview" >/dev/null
jq 'del(.uses)' "$catalog" > "$tmp/no-uses"
jq 'del(.config, .preview)' "$grouped" > "$tmp/minimal"
package plan "$tmp/no-uses" "$tmp/minimal" development |
    jq -e '.workloads.library | .runtime_env == [] and .workload_grants == []' >/dev/null
reject plan "$tmp/no-uses" "$tmp/minimal" preview
for edit in '.groups.data += ["reader"]' 'del(.groups.web)' '.groups.web += ["unknown"]' \
    '.groups["../bad"] = .groups.web | del(.groups.web)' '.workers.unknown=["index"]' \
    '.workers.catalog += ["index"]' '.gateways.edge.service="missing"' '.gateways.edge.origins=["*"]' \
    '.gateways.other={service:"reader",origins:["http://localhost:80"]}' \
    '.gateways.edge.origins=["http://user:never-output@localhost"]' \
    '.preview.origins.edge=["http://localhost/path"]' '.preview.config.catalog.PageSize="never-output"' \
    '.preview.secrets={password:"never-output"}'; do
    jq "$edit" "$split" > "$tmp/bad"
    reject plan "$catalog" "$tmp/bad" development
done
for edit in '.uses += [.uses[0]]' '.uses[0].action = "*"' '.uses[0].action = ["read"]' \
    '.uses[0].name = "other"' '.uses[0].service = "unknown"' '.uses[0].password = "never-output"' \
    '.services[0].calls=["missing"]' '.resources += [.resources[0]]'; do
    jq "$edit" "$catalog" > "$tmp/bad"
    reject plan "$tmp/bad" "$split" preview
done
printf '%s\n' '{"groups":{},"groups":{"all":["catalog","reader"]}}' > "$tmp/duplicate"
reject plan "$catalog" "$tmp/duplicate" development

jq '
    .resources += [
      {kind:"bucket",name:"covers",service:"catalog"},
      {kind:"topic",name:"events",service:"reader"},
      {kind:"subscription",name:"updates",service:"catalog",detail:"events"},
      {kind:"secret",name:"CatalogKey",service:"catalog",detail:"never-output"}
    ] | .uses += [
      {kind:"bucket",name:"covers",service:"reader",action:"read"},
      {kind:"bucket",name:"covers",service:"catalog",action:"write"},
      {kind:"topic",name:"events",service:"reader",action:"publish"},
      {kind:"subscription",name:"updates",service:"catalog",action:"consume"},
      {kind:"secret",name:"CatalogKey",service:"catalog",action:"read"}
    ]
' "$catalog" > "$tmp/cloud"
export SENKETSU_SECRET_SERVICE_CATALOG__CatalogKey=never-output
package plan "$tmp/cloud" "$split" development > "$tmp/local"
jq -e '.workloads.data.runtime_env | index("SENKETSU_SECRET_SERVICE_CATALOG__CatalogKey") != null' "$tmp/local" >/dev/null
for provider in aws gcp; do
    if [[ $provider == aws ]]; then
        topic=arn:aws:sns:us-west-2:111122223333:events
        queue=https://sqs.us-west-2.amazonaws.com/111122223333/updates
        secret=arn:aws:secretsmanager:us-west-2:111122223333:secret:library-key-abcdef
    else
        topic=projects/fixture/topics/events
        queue=projects/fixture/subscriptions/updates
        secret=projects/fixture/secrets/key
    fi
    jq -n --arg topic "$topic" --arg queue "$queue" --arg secret "$secret" '{
      bucket:{covers:"library-covers",unused:"never-output"}, topic:{events:$topic},
      secret:{CatalogKey:$secret}, subscription:{updates:$queue}
    }' > "$tmp/map"
    package plan "$tmp/cloud" "$split" development "$provider" "$tmp/map" > "$tmp/remote"
    jq -e --arg topic "$topic" --arg queue "$queue" --arg secret "$secret" '
      .workloads.data.provider_bindings == {bucket:{covers:"library-covers"},secret:{CatalogKey:$secret},subscription:{updates:$queue}}
      and .workloads.web.provider_bindings == {bucket:{covers:"library-covers"},topic:{events:$topic}}
    ' "$tmp/remote" >/dev/null
    package plan "$tmp/cloud" "$grouped" preview "$provider" "$tmp/map" > "$tmp/union"
    jq -e '.workloads.library |
      (.provider_bindings | keys) == ["bucket","secret","subscription","topic"]
      and ([.workload_grants[]|select(.kind=="bucket").action] | sort) == ["read","write"]
      and [.service_grants.reader[]|select(.kind=="bucket").action] == ["read"]
    ' "$tmp/union" >/dev/null
    if grep -q never-output "$tmp/remote" "$tmp/local" "$tmp/union"; then exit 1; fi
    jq '.secret.CatalogKey = "never-output"' "$tmp/map" > "$tmp/bad"
    reject plan "$tmp/cloud" "$split" development "$provider" "$tmp/bad"
    jq 'del(.bucket.covers)' "$tmp/map" > "$tmp/bad"
    reject plan "$tmp/cloud" "$split" development "$provider" "$tmp/bad"
done
jq '.uses[-1].service="reader"' "$tmp/cloud" > "$tmp/bad"
reject plan "$tmp/bad" "$split" development
reject build "$tmp/cloud" "$split" development "$tmp/unsupported"
printf 'Deterministic placement, explicit grants, offline binding filters and rejection cases passed\n'

request() { curl -q --noproxy '*' --max-time 8 -fsS "$base$1"; }
ready() {
    local deadline=$((SECONDS+30))
    until request /readyz >/dev/null 2>&1; do
        (( SECONDS < deadline )) || { compose logs "$web" "$data"; exit 1; }
        sleep .2
    done
}
sql() { compose exec -T postgres psql -v ON_ERROR_STOP=1 -U postgres -d books -Atc "$1"; }
for mode in split grouped; do
    if [[ $mode == split ]]; then
        web=web data=data env=development expected=3 discovery=remote
    else
        web=library data=library env=preview expected=1 discovery=colocated
    fi
    out=$tmp/$mode
    LIBRARY_ADMIN_PASSWORD=$(openssl rand -hex 24)
    LIBRARY_DB_PASSWORD=$(openssl rand -hex 24)
    export LIBRARY_ADMIN_PASSWORD LIBRARY_DB_PASSWORD
    package build "$catalog" "$fixtures/$mode.json" "$env" "$out"
    if grep -rFq -e "$LIBRARY_ADMIN_PASSWORD" -e "$LIBRARY_DB_PASSWORD" -e never-output "$out"; then exit 1; fi
    compose up -d --wait --wait-timeout 60 postgres >/dev/null
    [[ $(sql "SELECT to_regclass('books') IS NULL") == t ]]
    if compose run -T --rm index > "$tmp/error" 2>&1; then exit 1; fi
    grep -q 'Job failed' "$tmp/error"
    compose run -T --rm migrate
    [[ $(sql "SELECT has_schema_privilege('library_runtime','public','CREATE')") == f ]]
    compose up -d
    base=http://$(compose port "$web" 9400)
    [[ $base == http://127.0.0.1:* ]]
    ready
    request /books | jq -e '.count == 0' >/dev/null
    for path in /count /dev/catalog; do
        [[ $(curl -qs --max-time 5 --noproxy '*' -o /dev/null -w '%{http_code}' "$base$path") == 404 ]]
    done
    for group in $(jq -r '.workloads|keys[]' "$out/plan.json"); do
        container=$(compose ps -q "$group")
        docker cp "$container:/app/runtime.json" "$tmp/actual"
        cmp "$tmp/actual" "$out/$group.runtime.json"
        docker inspect "$container" | jq -e '
          .[0] | .HostConfig.ReadonlyRootfs and .Config.User == "65532:65532"
          and all(.Config.Env[]; startswith("LIBRARY_") | not)
        ' >/dev/null
        docker image inspect "$(docker inspect -f '{{.Image}}' "$container")" |
            jq -e 'all(.[0].Config.Env[]; test("^(SENKETSU_|LIBRARY_)") | not)' >/dev/null
    done
    if [[ $mode == split ]]; then
        docker inspect "$(compose ps -q web)" | jq -e '
          .[0].Config.Env | index("SENKETSU_SERVICE_CATALOG=http://data:9400") != null
          and all(.[]; startswith("SENKETSU_DB_") | not)
        ' >/dev/null
        if compose run -T --rm web index > "$tmp/error" 2>&1; then exit 1; fi
        grep -q 'This workload has no jobs' "$tmp/error"
        compose stop data
        [[ $(curl -qs --max-time 8 --noproxy '*' -o /dev/null -w '%{http_code}' "$base/books") == 503 ]]
        compose start data
        ready
    fi
    compose run -T --rm schedule
    [[ $(sql 'SELECT COUNT(*) FROM pending') == 3 ]]
    request /books | jq -e '.count == 0' >/dev/null
    compose run -T --rm index
    [[ $(sql 'SELECT COUNT(*) FROM books') == 3 && $(sql 'SELECT COUNT(*) FROM pending') == 0 ]]
    request /books | jq -e --slurpfile plan "$out/plan.json" --arg discovery "$discovery" --argjson n "$expected" '
      .count == $n and .discovery == $discovery and .environment == $plan[0].metadata.environment.name
      and .origin == $plan[0].gateways.edge.canonical
    ' >/dev/null
    printf '%s: private routing, migration, explicit scheduler and worker passed\n' "$mode"
done
