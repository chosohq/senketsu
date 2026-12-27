#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
if [[ ${1-} != isolated ]]; then
    exec env -i HOME="$HOME" PATH="${XDG_DATA_HOME:-$HOME/.local/share}/senketsu/blood-0.0.25:$PATH" \
        bash tests/secrets.sh isolated
fi
tmp=$(mktemp -d)
app=''
stop() {
    if [[ -n $app ]]; then kill "$app" 2>/dev/null || true; wait "$app" 2>/dev/null || true; app=''; fi
}
cleanup() { stop; rm -rf -- "$tmp"; }
trap cleanup EXIT
trap 'printf "Secret integration failed at line %s\n" "$LINENO" >&2' ERR
mkdir -p "$tmp/examples/alerts/"{mail,ops}
cp -R sdk bin workspace.blood package.lock "$tmp/"
cp --parents examples/alerts/{main.blood,package.blood,senketsu.app.json,mail/keys.blood,ops/keys.blood} "$tmp/"
cd "$tmp"
root=examples/alerts
export SENKETSU_ENTRY=alerts.main BLOOD_TOOLCHAIN=local PORT=$((20000 + RANDOM % 10000))
bin/senketsu build -o "$tmp/alerts" 2>log
./alerts plan >catalog
bun --no-env-file --no-install bin/discover.mjs blood "$root" --check catalog 2>>log
cp "$root/mail/keys.blood" original
source_text=$(<original)
printf '%s\n' "${source_text/fn webhook()/$'/// Source description\nfn webhook()'}" >"$root/mail/keys.blood"
bin/senketsu discover "$root" >metadata
jq -e 'any(.resources[]; .name=="Webhook" and .detail=="Source description" and .secret_tags==["team:mail"])' metadata >/dev/null
printf '%s\n' "${source_text/production | name(stage)/production | name()}" >"$root/mail/keys.blood"
if bin/senketsu discover "$root" >out 2>diag; then exit 1; fi
[[ ! -s out ]]
grep -q 'invalid required_in' diag
printf '%s\n' "${source_text/\"Shared alert destination\"/description()}" 'fn description() -> str { "synthetic-indirect" }' >"$root/mail/keys.blood"
if bin/senketsu discover "$root" >out 2>diag; then exit 1; fi
[[ ! -s out ]]
grep -q 'literal secret options' diag
cp original "$root/mail/keys.blood"

printf '%s\n' '{"app":"alerts","rules":[]}' >policy
printf '%s\n' '{"groups":{"a":["mail"],"b":["ops"]}}' >topology
jq 'del(.uses[] | select(.service=="mail" and .name=="Webhook"))' catalog >restricted
bin/senketsu package plan restricted topology development >packaged
jq -e '.workloads.a.runtime_env == ["SENKETSU_SECRET_GLOBAL__License","SENKETSU_SECRET_SERVICE_MAIL__Key"] and
       .workloads.b.runtime_env == ["SENKETSU_SECRET_GLOBAL__License","SENKETSU_SECRET_SERVICE_OPS__Key","SENKETSU_SECRET_SHARED__Webhook"]' packaged >/dev/null
bin/senketsu policy check policy --catalog restricted >permissions
jq -e '([.permissions[] | select(.owner=="all")] | length)==2 and
       [.permissions[] | select(.owner=="shared") | .workload]==["ops"]' permissions >/dev/null

secret() { bin/senketsu secret "$@" 2>>log; }
if secret list --settings "$root" --missing >missing; then exit 1; fi
jq -e '.==[{service:"mail",name:"Key",source:"missing"}]' missing >/dev/null
printf 'synthetic-private\n' | secret set mail.Key --settings "$root"
printf 'synthetic-shared\n' | secret set Webhook --settings "$root"
printf '\n' | secret set License --settings "$root"
secret list --settings "$root" --missing | jq -e '.==[]' >/dev/null
if secret check development stage >missing; then exit 1; fi
jq -e 'map(.name)|sort==["Key","Key","Webhook"]' missing >/dev/null
SENKETSU_SECRET_SERVICE_MAIL__Key='' SENKETSU_SECRET_SERVICE_OPS__Key='' secret check development other >missing
jq -e '.==[]' missing >/dev/null
if ./alerts >out 2>>log; then exit 1; fi
grep -q 'Missing selected secret' log
printf '[mail]\nKey="synthetic-committed"\n[ops]\nKey=""\n' >"$root/secrets.test.toml"
printf '[mail]\nKey="synthetic-test-user"\n' >"$root/secrets.test.user.toml"
source bin/settings
command=run
if SENKETSU_ENV_TYPE=production settings_load "$root" catalog 2>>log; then exit 1; fi
if SENKETSU_ENV_NAME=stage settings_load "$root" catalog 2>>log; then exit 1; fi
settings_load "$root" catalog
(settings_exec bash -s) <<'CHECK'
[[ $SENKETSU_SECRET_SERVICE_MAIL__Key == synthetic-private && ! -v SENKETSU_SECRET_SERVICE_OPS__Key ]]
CHECK
command='test'
if SENKETSU_ENV_TYPE=development settings_test_load "$root" catalog 2>>log; then exit 1; fi
settings_test_load "$root" catalog
(settings_exec bash -s) <<'CHECK'
[[ $SENKETSU_SECRET_SERVICE_MAIL__Key == synthetic-test-user && $SENKETSU_SECRET_SHARED__Webhook == synthetic-shared &&
    -v SENKETSU_SECRET_GLOBAL__License && -z $SENKETSU_SECRET_GLOBAL__License && -v SENKETSU_SECRET_SERVICE_OPS__Key && -z $SENKETSU_SECRET_SERVICE_OPS__Key ]]
CHECK
[[ ! -v SENKETSU_SECRET_SERVICE_MAIL__Key ]]
printf '[mail]\nKey=["synthetic-invalid"]\n' >"$root/secrets.test.user.toml"
if settings_test_load "$root" catalog 2>>log; then exit 1; fi
rm "$root/secrets.test.user.toml"
settings_test_load "$root" catalog
(settings_exec bash -s) <<'CHECK'
[[ $SENKETSU_SECRET_SERVICE_MAIL__Key == synthetic-committed ]]
CHECK

probe() {
    local route=$1 status=$2 observed
    for _ in {1..100}; do
        kill -0 "$app"
        if observed=$(curl -q --noproxy '*' -s --max-time 1 -o body -w '%{http_code}' "http://127.0.0.1:$PORT/$route"); then
            [[ $observed == "$status" ]] && ! grep -q synthetic- body
            return
        fi
        sleep .1
    done
    return 1
}
SENKETSU_SECRET_SERVICE_OPS__Key='' SENKETSU_SECRET_SHARED__Webhook=synthetic-alert ./alerts >>log 2>&1 &
app=$!
probe mail 503
probe ops 200
stop
settings_exec ./alerts >>log 2>&1 &
app=$!
probe mail 200
probe ops 200
stop
if grep -q 'synthetic-' log catalog missing permissions packaged diag out; then exit 1; fi
printf 'Secret discovery, admission, scopes, test files and HTTP recovery passed\n'
