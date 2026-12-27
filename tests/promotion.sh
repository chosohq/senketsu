#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
fixture=deploy/workloads
project=sk-promotion-$$-$RANDOM
compose() { docker compose --env-file /dev/null -p "$project" -f "$out/test.json" "$@"; }
cleanup() {
    if [[ -n ${out:-} && -s $out/test.json ]]; then compose --profile tasks down -v --remove-orphans >/dev/null || true; fi
    for index in "$tmp"/*/images; do
        if [[ -s $index ]]; then xargs -r docker image rm <"$index" >/dev/null || true; fi
    done
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "$tmp/src/examples" "$tmp/src/deploy"
cp -R sdk bin workspace.blood package.lock "$tmp/src/"
cp -R "$fixture" "$tmp/src/deploy/"
cp -R "$fixture/app" "$tmp/src/examples/library"
unset SENKETSU_RUNTIME
export ENCORE_RUNTIME_CONFIG=synthetic-runtime-804 ENCORE_INFRA_CONFIG_PATH=/unshipped/infra-667 \
    ENCORE_RUNTIME_CONFIG_PATH=/unshipped/proto-606 SENKETSU_RUNTIME_SHA256=unshipped-pin-109
export SENKETSU_SECRET_GLOBAL__Hidden=never-ship-this-secret-326 SENKETSU_DB_TEST=private-database-912
jq '.services[1].description="unshipped-description-481"
    | .resources += [{service:"catalog",kind:"bucket",name:"covers",detail:"unshipped-detail-477"},
        {service:"catalog",kind:"topic",name:"books.created"},
        {service:"catalog",kind:"topic",name:"books.updated"},
        {service:"reader",kind:"subscription",name:"notify",detail:"books.created"},
        {service:"catalog",kind:"subscription",name:"notify",detail:"books.updated"}]
    | .uses += [{service:"catalog",kind:"bucket",name:"covers",action:"read"},
        {service:"reader",kind:"subscription",name:"books.created.notify",action:"consume"},
        {service:"catalog",kind:"subscription",name:"books.updated.notify",action:"consume"}]' "$fixture/library.json" >"$tmp/catalog"
jq -n '{bucket:{covers:"synthetic-bucket-78103"},attrs:{covers:"synthetic-bucket-78103"},subscription:{
    "books.created.notify":"https://sqs.us-east-1.amazonaws.com/123456789012/synthetic-created-787",
    "books.updated.notify":"https://sqs.us-east-1.amazonaws.com/123456789012/synthetic-updated-989"}}' >"$tmp/map"
printf '%s\n' '{"library":"library.main"}' >"$tmp/grouped.entries"
printf '%s\n' '{"web":"library.main","data":"library.main"}' >"$tmp/split.entries"
jq '.preview.name="pr-neutral-684" | .preview.origins.edge=["http://preview-923.localhost"]' \
    "$fixture/grouped.json" >"$tmp/grouped.json"
cp "$fixture/split.json" "$tmp/split.json"
package() { "$tmp/src/bin/senketsu" package "$@"; }
if package build "$fixture/library.json" "$fixture/grouped.json" development "$tmp/demo" --mount-runtime \
        >"$tmp/output" 2>&1; then exit 1; fi
[[ ! -e $tmp/demo ]]
for mode in grouped split; do
    out=$tmp/$mode
    options=()
    if [[ $mode == grouped ]]; then options=(aws "$tmp/map"); fi
    package build "$tmp/catalog" "$tmp/$mode.json" preview "$out" --entries "$tmp/$mode.entries" \
        --mount-runtime "${options[@]}"
    cp "$tmp/catalog" "$out/catalog.json"
    cp "$fixture/init.sql" "$out/"
    cp -R "$fixture/migrations" "$out/"
    chmod 0755 "$out/migrations"
    chmod 0444 "$out/init.sql" "$out/catalog.json" "$out/migrations/"*.sql
    jq -e --slurpfile index "$out/images.json" '
        .services | to_entries | all(.key as $g | .value |
            .environment.SENKETSU_RUNTIME_SHA256 == $index[0][$g].runtime_sha256 and
            .volumes == [{type:"bind", source:("./" + $g + ".runtime.json"), target:"/app/runtime.json",
                          read_only:true, bind:{create_host_path:false}}])' "$out/compose.json" >/dev/null
done

out=$tmp/grouped
tag=$(jq -er .library.image "$out/images.json")
digest=$(docker image inspect -f '{{.Id}}' "$tag")
pin=$(jq -er .library.runtime_sha256 "$out/images.json")
jq -e '.metadata.target=="aws" and .provider_bindings.attrs.covers=="synthetic-bucket-78103" and
    (.provider_bindings.subscription["books.created.notify"] | endswith("synthetic-created-787")) and
    (.provider_bindings.subscription["books.updated.notify"] | endswith("synthetic-updated-989")) and
    .metadata.environment.name=="pr-neutral-684" and .app_configs.catalog.PageSize==1' "$out/library.runtime.json" >/dev/null
jq -e '[.service_grants.reader[] | select(.kind=="subscription").name]==["books.created.notify"]' \
    "$tmp/split/web.runtime.json" >/dev/null
jq -e '[.service_grants.catalog[] | select(.kind=="subscription").name]==["books.updated.notify"]' \
    "$tmp/split/data.runtime.json" >/dev/null
docker image inspect "$digest" >"$tmp/inspect"
docker history --no-trunc "$digest" >"$tmp/history"
docker image save "$digest" -o "$tmp/image.tar"
python3 -I - "$tmp" "$pin" <<'PY'
import gzip, io, json, os, pathlib, sys, tarfile
root = pathlib.Path(sys.argv[1])
markers = [value.encode() for value in [
    sys.argv[2], os.environ['SENKETSU_SECRET_GLOBAL__Hidden'], os.environ['SENKETSU_DB_TEST'],
    "synthetic-bucket-78103", "preview-923.localhost", "pr-neutral-684", "unshipped-description-481",
    "unshipped-detail-477", '"PageSize": 1',
    "synthetic-created-787", "synthetic-updated-989",
    os.environ['ENCORE_RUNTIME_CONFIG'], os.environ['ENCORE_INFRA_CONFIG_PATH'],
    os.environ['ENCORE_RUNTIME_CONFIG_PATH'], os.environ['SENKETSU_RUNTIME_SHA256'],
]]
def scan(data):
    if any(marker in data for marker in markers):
        raise SystemExit("deployment marker in image")
inspect = json.loads((root / "inspect").read_bytes())[0]
scan((root / "inspect").read_bytes())
scan((root / "history").read_bytes())
with tarfile.open(root / "image.tar") as image:
    manifest, = json.load(image.extractfile("manifest.json"))
    layers = manifest["Layers"]
    assert len(layers) == len(inspect["RootFS"]["Layers"]) > 0
    scan(image.extractfile(manifest["Config"]).read())
    seen = set()
    for layer in layers:
        data = image.extractfile(layer).read()
        if data.startswith(b"\x1f\x8b"):
            data = gzip.decompress(data)
        scan(data)
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:") as fs:
            seen.update(name.removeprefix("./") for name in fs.getnames())
    assert {"app/app", "app/placement.json", "app/launcher", "data/covers.lock", "data/sha256/covers.lock"} <= seen
    assert "app/runtime.json" not in seen
    print(f"Inspected {len(layers)} layers, configuration and untruncated history")
PY

checksum() { sha256sum <"$1" | cut -d' ' -f1; }
reject() {
    local reason=$1 status=0
    shift
    timeout 12 docker run --rm --network none --read-only "$@" "$digest" >"$tmp/error" 2>&1 || status=$?
    if [[ $status != 1 ]] || ! grep -Fxq "senketsu: $reason" "$tmp/error"; then
        printf 'Expected launcher rejection: %s\n' "$reason" >&2
        exit 1
    fi
}
reject 'Cannot read mounted bindings' -e "SENKETSU_RUNTIME_SHA256=$pin"
reject 'Workload target mismatch' -e "SENKETSU_RUNTIME_SHA256=$pin" -v "$out/library.runtime.json:/app/runtime.json:ro"
for environment in development preview; do
    package plan "$tmp/catalog" "$tmp/grouped.json" "$environment" |
        jq -eS .workloads.library >"$out/$environment.json"
    chmod 0444 "$out/$environment.json"
done
dev=$out/development.json
mount=(-v "$dev:/app/runtime.json:ro")
reject 'Missing workload checksum' "${mount[@]}"
reject 'Mounted bindings do not match the deployment' "${mount[@]}" -e "SENKETSU_RUNTIME_SHA256=$(checksum "$out/preview.json")"
reject 'Expected /app/runtime.json' "${mount[@]}" -e SENKETSU_RUNTIME -e "SENKETSU_RUNTIME_SHA256=$(checksum "$dev")"
bad() {
    chmod 0444 "$tmp/bad"
    reject "$1" -v "$tmp/bad:/app/runtime.json:ro" -e "SENKETSU_RUNTIME_SHA256=$(checksum "$tmp/bad")"
    rm -f "$tmp/bad"
}
printf '{' >"$tmp/bad"
bad 'Malformed mounted bindings'
truncate -s 16777217 "$tmp/bad"
bad 'Cannot read mounted bindings'
jq '.metadata.app="foreign"' "$dev" >"$tmp/bad"
bad 'Workload does not match this application'
jq '.metadata.environment.type="preview"' "$dev" >"$tmp/bad"
bad 'Invalid workload environment'
jq '.service_grants.catalog=[]' "$dev" >"$tmp/bad"
bad 'Missing declared service grant'
for subscription in notify books.updated.notify; do
    jq --arg name "$subscription" '(.service_grants.reader[]|select(.kind=="subscription")).name=$name' "$dev" >"$tmp/bad"
    bad 'Missing declared service grant'
done
for drift in '.metadata.workload="another"' '.hosted_workers=[]' '.hosted_gateways=["other"]'; do
    jq "$drift" "$dev" >"$tmp/bad"
    bad 'Workload placement does not match this image'
done
reject 'Workload placement does not match this image' -v "$tmp/split/data.runtime.json:/app/runtime.json:ro" \
    -e "SENKETSU_RUNTIME_SHA256=$(checksum "$tmp/split/data.runtime.json")"

run() {
    local mode=$1 env=$2 web=$3 discovery=$4 count=$5
    local base deadline cid source="" sum=""
    out=$tmp/$mode
    if [[ $mode == grouped ]]; then
        source=./$env.json
        sum=$(checksum "$out/$env.json")
    fi
    jq --arg tag unused -f "$fixture/compose.jq" "$out/plan.json" |
        jq --slurpfile mounted "$out/compose.json" --arg source "$source" --arg sum "$sum" '
         .services |= with_entries(
           if .key=="postgres" then . else
             ($mounted[0].services[.key] // $mounted[0].services.data // $mounted[0].services.library) as $service |
             .value.image=$service.image |
             .value.volumes=($service.volumes + ["./catalog.json:/app/catalog.json:ro"] +
                (if .key=="migrate" then ["./migrations:/app/migrations:ro"] else [] end)) |
             .value.environment.SENKETSU_RUNTIME_SHA256=$service.environment.SENKETSU_RUNTIME_SHA256 |
             if $source!="" then .value.volumes[0].source=$source | .value.environment.SENKETSU_RUNTIME_SHA256=$sum else . end
           end)' >"$out/test.json"
    LIBRARY_ADMIN_PASSWORD=$(openssl rand -hex 24)
    LIBRARY_DB_PASSWORD=$(openssl rand -hex 24)
    export LIBRARY_ADMIN_PASSWORD LIBRARY_DB_PASSWORD
    compose up -d --wait --wait-timeout 60 postgres
    compose run --rm -T migrate
    compose up -d --no-build
    cid=$(compose ps -q "$web")
    docker inspect "$cid" | jq -e '.[0] | .HostConfig.ReadonlyRootfs and .Config.User=="65532:65532"
        and any(.Mounts[]; .Destination=="/app/runtime.json" and .RW==false)' >/dev/null
    if [[ $mode == grouped ]]; then [[ $(docker inspect -f '{{.Image}}' "$cid") == "$digest" ]]; fi
    base=http://$(compose port "$web" 9400)
    deadline=$((SECONDS+30))
    until [[ $(curl -qfs --max-time 2 --noproxy '*' "$base/readyz") == ready ]]; do
        (( SECONDS < deadline )) || { compose logs --tail 12 "$web"; exit 1; }
        sleep .25
    done
    if [[ $mode == split ]]; then
        if compose run --rm -T web index >"$tmp/error" 2>&1; then exit 1; fi
        grep -Fq 'This workload has no jobs' "$tmp/error"
    fi
    compose run --rm -T schedule
    compose run --rm -T index
    curl -qfsS --max-time 5 --noproxy '*' "$base/books" | jq -ec --arg mode "$discovery" --argjson n "$count" \
        --slurpfile runtime "$out/${source:-web.runtime.json}" '
          select(.discovery==$mode and .count==$n and .environment==$runtime[0].metadata.environment.name and
                 .origin==$runtime[0].gateways.edge.canonical)'
    docker inspect "$cid" | jq -r --arg role "$mode $env" '
        .[0] | "\($role): \(.Image) (manifest: \(.ImageManifestDescriptor.digest // "not reported"))"'
    compose --profile tasks down -v --remove-orphans
}
run grouped development library colocated 3
run grouped preview library colocated 1
run split preview web remote 1
bash tests/runtime-inputs.sh "$digest" "$tmp/grouped/catalog.json"
