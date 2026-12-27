#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
pid=''
cleanup() {
    if [[ -n $pid ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
cp -R sdk bin workspace.blood package.lock "$tmp/"
mkdir -p "$tmp/examples" "$tmp/public"
cp -R examples/hello "$tmp/examples/"
cd "$tmp"
export PATH="${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25:$PATH"
export XDG_DATA_HOME=$tmp/local
printf '<!doctype html><title>fixture</title>\n' > public/index.html
reject() {
    if bin/senketsu "$@" >error 2>&1; then printf 'Expected refusal: %s\n' "$1" >&2; exit 1; fi
}
reject app new ../outside
reject app new shared
reject app new hello
bin/senketsu app new test-shop
export SENKETSU_SOURCES=examples/test-shop SENKETSU_ENTRY=app_test_shop.main
app=$SENKETSU_SOURCES
reject app new test-shop
reject service new ../../outside --app "$app"
reject service new greeter --app "$app"
printf '\n' >>"$app/greeter/handler.blood"
sha256sum "$app/greeter/handler.blood" >checksum
bin/senketsu service new status-page --app "$app"
sha256sum --check checksum
cp "$app/registry.blood" original
printf '\n' >>"$app/registry.blood"
reject service new extra --app "$app"
[[ ! -e $app/extra ]]
mv original "$app/registry.blood"
mv "$app/senketsu.app.json" manifest
ln -s ../../manifest "$app/senketsu.app.json"
reject service new other --app "$app"
rm "$app/senketsu.app.json"
mv manifest "$app/senketsu.app.json"
mkdir examples/hello/service
bin/senketsu app init examples/hello hello greeter service
reject app init examples/hello hello greeter service
reject app init examples/hello hello greeter ../outside
bin/senketsu discover examples/hello | jq -e '.app=="hello" and .services[0].name=="greeter"' >/dev/null
bin/senketsu plan | jq -e '(.services | map(.name)) == ["greeter","status-page"]' >/dev/null
export PORT=$((20000 + RANDOM % 15000)) SENKETSU_DASHBOARD=$tmp/public
bin/senketsu run >app.log 2>&1 &
pid=$!
deadline=$((SECONDS+90))
base=http://127.0.0.1:$PORT
until curl -qfs --noproxy '*' --max-time 1 "$base/readyz" >/dev/null; do
    if ! kill -0 "$pid" || ((SECONDS >= deadline)); then tail -6 app.log >&2; exit 1; fi
    sleep .2
done
for service in greeter status-page; do
    curl -qfsS --noproxy '*' --max-time 3 "$base/$service/Ada" |
        jq -e --arg service "$service" '. == {service:$service,hello:"Ada"}' >/dev/null
done
bin/senketsu trace list | jq -e 'map(.segments[0].service) | sort == ["greeter","status-page"]' >/dev/null
printf 'Scaffolding: workspace adoption, generated routes, discovery, trace identity and overwrite guards passed\n'
