#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
out=$tmp/out
stack=(docker compose --env-file /dev/null -p "sk-images-$$-$RANDOM" -f "$out/compose.json")
cleanup() {
    if [[ -f $out/compose.json ]]; then "${stack[@]}" down --remove-orphans >/dev/null; fi
    if [[ -s $out/images ]]; then xargs -r docker image rm <"$out/images" >/dev/null; fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
SENKETSU_ENTRY=hello.main bin/senketsu plan >"$tmp/hello"
printf '%s\n' '{"groups":{"api":["greeter"]},"gateways":{"edge":{"service":"greeter","origins":["http://hello.localhost"]}}}' >"$tmp/groups"
build() {
    bin/senketsu package build "$tmp/hello" "$tmp/groups" development "$out" --entries "$tmp/entries"
}
for entry in '{}' '{"other":"hello.main"}' '{"api":"hello.main","api":"hello.main"}' \
    '{"api":"--bad"}' '{"api":"../hello.main"}' '{"api":"hello.missing"}' '{"api":true}'; do
    printf '%s\n' "$entry" >"$tmp/entries"
    if build >"$tmp/unexpected" 2>&1; then exit 1; fi
    [[ ! -e $out ]]
done
printf '%s\n' '{"api":"hello.main"}' >"$tmp/entries"
export SENKETSU_SECRET_GLOBAL__Hidden=never-embedded-in-a-build
build
if build >"$tmp/unexpected" 2>&1; then exit 1; fi
if grep -rFq "$SENKETSU_SECRET_GLOBAL__Hidden" "$out"; then exit 1; fi
image=$(jq -er '.api|select(.entry=="hello.main")|.image' "$out/images.json")
docker image inspect "$image" | jq -e '.[0].Config | .User=="65532:65532" and
    all(.Env[]; test("^(SENKETSU_SECRET_|SENKETSU_CACHE_|SENKETSU_DB_)") | not)' >/dev/null
"${stack[@]}" up --no-build -d
base=http://$("${stack[@]}" port api 9400)
deadline=$((SECONDS+30))
until [[ $(curl -qfs --noproxy '*' --max-time 1 "$base/readyz") == ready ]]; do
    if (( SECONDS >= deadline )) || [[ -z $("${stack[@]}" ps -q api) ]]; then
        "${stack[@]}" logs --tail 20 api >&2
        exit 1
    fi
    sleep .2
done
curl -qfsS --noproxy '*' --max-time 10 --retry 4 --retry-connrefused "$base/hello/Ada" |
    jq -e '.hello=="Ada"' >/dev/null
[[ $(curl -qsS --noproxy '*' -o /dev/null -w '%{http_code}' "$base/dev/catalog") == 404 ]]
jq '.metadata.app="unrelated"' "$out/api.runtime.json" >"$tmp/bad"
chmod 0444 "$tmp/bad"
if timeout 12 docker run --rm --network none --read-only -v "$tmp/bad:/app/runtime.json:ro" "$image" >"$tmp/rejected" 2>&1; then exit 1; fi
grep -qx 'blood failure: std.sys.IoError' "$tmp/rejected"
printf 'Generic packages: independent Blood entry, locked image, loopback gateway and binding drift passed\n'
bash tests/promotion.sh
