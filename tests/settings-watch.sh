#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
if [[ ${1-} != isolated ]]; then
    exec env -i HOME="$HOME" PATH="${XDG_DATA_HOME:-$HOME/.local/share}/senketsu/blood-0.0.25:$PATH" \
        bash tests/settings-watch.sh isolated
fi
tmp=$(mktemp -d)
app=''
cleanup() {
    if [[ -n $app ]]; then kill "$app" 2>/dev/null || true; wait "$app" 2>/dev/null || true; fi
    if [[ -f $tmp/bin/senketsu ]] && bin/senketsu session status | jq -e .active >/dev/null; then bin/senketsu session stop; fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'printf "Settings watch failed at line %s\n" "$LINENO" >&2' ERR
export SENKETSU_ENTRY=hello.main SENKETSU_DASHBOARD=$tmp/dashboard XDG_DATA_HOME=$tmp/data
mkdir -p "$tmp/examples/hello/greeter" "$tmp/dashboard"
cp -R sdk bin workspace.blood package.lock "$tmp/"
cp examples/hello/package.blood "$tmp/examples/hello/"
cd "$tmp"
printf '<!doctype html><title>Settings</title>\n' >dashboard/index.html
cat >examples/hello/main.blood <<'BLOOD'
namespace hello

layer Greeter: senketsu.Application needs { std.sys.Env } {
    fn handle(service: str, req: http.Request, mut ctx: senketsu.Context) -> http.Response {
        let key = senketsu.Secret { service: "greeter", name: "Key" }
        let label = senketsu.service_env(service, "APP_LABEL") ?? return http.Response.status(500)
        let secret = key.optional() ?? return http.Response.status(500)
        if label is .Some(value) {
            if secret is .Some(token) {
                if token.eq_str("fixture-one") && value.eq_str("first") { return http.Response.ok("one") }
                if token.eq_str("fixture-two") && value.eq_str("second") { return http.Response.ok("two") }
            } else if value.eq_str("base") { return http.Response.ok("base") }
        }
        http.Response.status(409)
    }
}

pub fn main() fails { senketsu.InvalidPlan, std.sys.IoError, std.Malformed, http.RouteConflict } {
    provide { std.sys.Host, Greeter, senketsu.Telemetry.Local, senketsu.Lifecycle.Idle, senketsu.Inspector.None } {
        let catalog = senketsu.Catalog {
            app: "hello",
            services: [senketsu.Service {
                name: "greeter", routes: [senketsu.Route { method: "GET", path: "/probe", public: true }]
            }],
            resources: [senketsu.Resource { kind: "secret", service: "greeter", name: "Key" }]
        }
        let .Some(app) = senketsu.configure(catalog)? else { return }
        app.run()?
    }
}
BLOOD
export PORT=$((20000 + RANDOM % 10000))
url=http://127.0.0.1:$PORT
probe() { curl -q --noproxy '*' -fs --max-time 2 "$url/probe"; }
expect() {
    local deadline=$((SECONDS + 45))
    until [[ $(probe) == "$1" ]]; do
        if [[ -n $app ]]; then kill -0 "$app"; fi
        (( SECONDS < deadline )) || { printf 'Settings did not reach %s\n' "$1" >&2; exit 1; }
        sleep .25
    done
}
secret() { bin/senketsu secret "$@" 2>>log; }
update() {
    printf 'APP_LABEL=%s\n' "$1" >next
    mv next examples/hello/greeter/.env.local
    printf 'fixture-%s\n' "$2" | secret set greeter.Key --settings examples/hello >>log
}
printf 'APP_LABEL=base\n' >examples/hello/.env
git init -q
list=(list --settings examples/hello)
if secret "${list[@]}" --missing >missing; then exit 1; else [[ $? == 1 ]]; fi
jq -e '.==[{service:"greeter",name:"Key",source:"missing"}]' missing >/dev/null
if printf 'fixture-private' | secret set greeter.Key --settings examples/hello >>log; then exit 1; fi
grep -q 'ignored by Git' log
printf 'secrets*.toml\n' >.gitignore
if printf 'fixture-private' | secret set greeter.Other --settings examples/hello >>log; then exit 1; fi
[[ ! -e examples/hello/secrets.user.toml ]]
if SENKETSU_PREVIEW_HOST=preview.invalid secret "${list[@]}" >>log; then exit 1; fi
if SENKETSU_TARGET=gcp secret "${list[@]}" >>log; then exit 1; fi
update first one
[[ $(stat -c %a examples/hello/secrets.user.toml) == 600 ]]
printf '# keep this note\n' >>examples/hello/secrets.user.toml
secret "${list[@]}" | jq -e '.==[{service:"greeter",name:"Key",source:"file"}]' >/dev/null
secret "${list[@]}" --missing | jq -e '.==[]' >/dev/null
SENKETSU_SECRET_SERVICE_GREETER__Key=fixture-host secret "${list[@]}" |
    jq -e '.==[{service:"greeter",name:"Key",source:"environment"}]' >/dev/null
bin/senketsu run --redact --settings examples/hello --watch >>log 2>&1 &
app=$!
expect one
printf 'PORT=fixture-invalid\n' >examples/hello/greeter/.env.local
deadline=$((SECONDS + 15))
until grep -q 'senketsu settings: greeter/.env.local:1' log; do
    (( SECONDS < deadline )) || exit 1
    sleep .25
done
[[ $(probe) == one ]]
update second two
expect two
grep -qx '# keep this note' examples/hello/secrets.user.toml
rm examples/hello/greeter/.env.local examples/hello/secrets.user.toml
expect base
kill "$app"
wait "$app" || [[ $? == 143 ]]
app=''
update first one
url=$(bin/senketsu run --settings examples/hello --detach | jq -er .url)
expect one
update second two
expect two
bin/senketsu session stop
bin/senketsu session logs >>log
printf 'greeter.Key = "fixture-complex"\n' >examples/hello/secrets.user.toml
cp examples/hello/secrets.user.toml before
if printf 'fixture-new' | secret set greeter.Key --settings examples/hello >>log; then exit 1; fi
cmp before examples/hello/secrets.user.toml
if grep -q 'fixture-' log; then exit 1; fi
printf 'Settings watch: invalid candidate retained the running app; rotation, removal and detached reload passed\n'
