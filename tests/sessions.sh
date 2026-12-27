#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"

toolchain=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25
export PATH="$toolchain:$PATH"
[[ $(bun --version) == 1.5.0 ]] || { printf 'Bun 1.5.0 required\n' >&2; exit 1; }
[[ $(BLOOD_TOOLCHAIN=local blood --version) == 'blood 0.0.25 '* ]] || { printf 'Run bin/senketsu setup first\n' >&2; exit 1; }

tmp=$(realpath "$(mktemp -d)")
a="$tmp/work tree"
b=$tmp/worktree-b
export HOME=$tmp/home XDG_DATA_HOME=$tmp/data XDG_CACHE_HOME=$tmp/cache TMPDIR=$tmp/scratch
export SENKETSU_ENTRY=hello.main PORT=$((15000 + RANDOM % 12000))
export SENKETSU_DASHBOARD=$tmp/dashboard/.output/public
export SENKETSU_SECRET_GLOBAL__Probe=session-test-redaction-sentinel

isolated() {
    env -i HOME="$HOME" PATH="$PATH" XDG_DATA_HOME="$XDG_DATA_HOME" XDG_CACHE_HOME="$XDG_CACHE_HOME" \
        TMPDIR="$TMPDIR" SENKETSU_DASHBOARD="$SENKETSU_DASHBOARD" SENKETSU_ENTRY="$SENKETSU_ENTRY" PORT="$PORT" \
        SENKETSU_SECRET_GLOBAL__Probe="$SENKETSU_SECRET_GLOBAL__Probe" "$@"
}

cli() {
    local checkout=$1
    shift
    isolated "$checkout/bin/senketsu" session "$@"
}

cleanup() {
    trap '' HUP TERM INT
    local checkout pending=0
    for pid in "${first:-}" "${second:-}"; do
        if [[ -n $pid ]]; then wait "$pid" 2>/dev/null || true; fi
    done
    for checkout in "$a" "$b"; do
        if [[ -f $checkout/bin/session ]] && cli "$checkout" status | jq -e .active >/dev/null; then
            cli "$checkout" stop || pending=1
        fi
    done
    if (( pending )); then printf 'Check temporary sessions under %s\n' "$tmp" >&2; exit 1; fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP TERM INT

reject() {
    if "$@" >"$tmp/rejected" 2>&1; then printf 'Expected rejection\n' >&2; exit 1; fi
    ! grep -qF "$SENKETSU_SECRET_GLOBAL__Probe" "$tmp/rejected"
}

api() { curl -q --noproxy '*' -fsS --max-time 3 "$1$2"; }

storage() {
    local hash
    hash=$(printf '%s\0' "$1" "$SENKETSU_ENTRY" hello | sha256sum)
    printf '%s/senketsu/senketsu-%s/storage\n' "$XDG_DATA_HOME" "${hash:0:16}"
}

mkdir -p "$a" "$b" "$HOME" "$TMPDIR"
for checkout in "$a" "$b"; do
    cp -R bin sdk examples workspace.blood package.lock "$checkout/"
done
env -i PATH="$PATH" HOME="$HOME" XDG_DATA_HOME="$XDG_DATA_HOME" XDG_CACHE_HOME="$XDG_CACHE_HOME" \
    TMPDIR="$TMPDIR" "$a/bin/senketsu" setup
tar --exclude=node_modules --exclude=.nuxt --exclude=.output --exclude=.cache --exclude=dist \
    --exclude='.env*' -cf - dashboard | tar -C "$tmp" -xf -
(
    cd "$tmp/dashboard"
    env -i PATH="$PATH" HOME="$HOME" TMPDIR="$TMPDIR" NUXT_TELEMETRY_DISABLED=1 bun install --frozen-lockfile
    env -i PATH="$PATH" HOME="$HOME" TMPDIR="$TMPDIR" NUXT_TELEMETRY_DISABLED=1 bun run generate
)
[[ -s $SENKETSU_DASHBOARD/index.html && -d $SENKETSU_DASHBOARD/_nuxt ]]
cli "$a" status --json | jq -e '.state == "absent" and (.active | not)' >/dev/null
reject cli "$a" attach
reject cli "$a" start --port 65536
reject cli "$a" start --port 01000
for setting in SENKETSU_BIND_ALL=1 SENKETSU_TARGET=aws SENKETSU_PREVIEW_HOST=example.invalid \
    DOCKER_HOST=tcp://example.invalid SENKETSU_STORAGE="$tmp/override" SENKETSU_DB_ORDERS="$SENKETSU_SECRET_GLOBAL__Probe"; do
    reject isolated "$setting" bash "$a/bin/session" start
done

cli "$a" start --json >"$tmp/a.json" &
first=$!
cli "$b" start --json >"$tmp/b.json" &
second=$!
failed=0
wait "$first" || failed=1
wait "$second" || failed=1
(( failed == 0 ))
cli "$b" list --json | jq -e --arg a "$a" --arg b "$b" '
    length == 2 and all(.[]; .active and .state == "running" and .entry == "hello.main")
    and (map(.checkout) | sort) == ([$a, $b] | sort)
    and (map(.id) | unique | length) == 2 and (map(.port) | unique | length) == 2
    and (map(.namespace) | unique | length) == 2' >/dev/null
for label in a b; do
    url=$(jq -er .url "$tmp/$label.json")
    port=$(jq -er .port "$tmp/$label.json")
    [[ $url == "http://127.0.0.1:$port" ]]
    [[ $(ss -Hnlt "sport = :$port") == *" 127.0.0.1:$port "* ]]
    api "$url" / | cmp "$SENKETSU_DASHBOARD/index.html" -
    api "$url" /hello/Ada | jq -e '.hello == "Ada"' >/dev/null
done
url_a=$(jq -er .url "$tmp/a.json")
url_b=$(jq -er .url "$tmp/b.json")
id_a=$(jq -er .id "$tmp/a.json")
port_b=$(jq -er .port "$tmp/b.json")
[[ -d $(storage "$a") && -d $(storage "$b") ]]
printf 'first checkout\n' >"$(storage "$a")/marker"
[[ ! -e $(storage "$b")/marker ]]
reject cli "$a" start
reject cli "$a" start --port "$port_b"
reject isolated XDG_DATA_HOME="$tmp/other" bash "$a/bin/session" start

for action in attach 'logs --follow'; do
    read -ra args <<< "$action"
    result=0
    isolated timeout -s HUP 1 bash "$a/bin/session" "${args[@]}" >"$tmp/follow" || result=$?
    [[ $result == 124 ]]
    grep -q 'watch ready' "$tmp/follow"
    cli "$a" status | jq -e --arg id "$id_a" '.id == $id and .active' >/dev/null
    [[ $(api "$url_a" /readyz) == ready ]]
done

shared="$a/sdk/server.blood"
source=$(<"$shared")
printf '%s\n' "${source/\"alive/\"watch-rebuilt}" >"$shared.tmp"
mv "$shared.tmp" "$shared"
deadline=$((SECONDS + 90))
until [[ $(api "$url_a" /healthz 2>/dev/null || true) == watch-rebuilt ]]; do
    (( SECONDS < deadline )) || { printf 'Timed out waiting for watch rebuild\n' >&2; exit 1; }
    sleep .25
done
[[ $(api "$url_b" /healthz) == alive ]]
cli "$a" status | jq -e --arg id "$id_a" '.id == $id and .active' >/dev/null
isolated timeout 20 bash "$a/bin/session" attach >"$tmp/attached" &
attached=$!
deadline=$((SECONDS + 5))
until grep -q 'watch ready' "$tmp/attached" 2>/dev/null; do
    (( SECONDS < deadline )) || exit 1
    sleep .1
done
cli "$a" stop
wait "$attached"
grep -q stopped "$tmp/attached"
cli "$a" status | jq -e '.state == "stopped" and (.active | not)' >/dev/null
cli "$a" logs | grep -q stopped
cli "$a" list | jq -e --arg b "$b" 'length == 1 and .[0].checkout == $b' >/dev/null
[[ $(api "$url_b" /readyz) == ready ]]
reject cli "$a" start --port "$port_b"
hello=$a/examples/hello/main.blood
program=$(<"$hello")
probe='std.sys.Stdio.eprintln(std.sys.Env.var("SENKETSU_SECRET_GLOBAL__Probe") ?? "absent")'
printf '%s\n' "${program/'app.run()?'/"$probe"$'\n        app.run()?'}" >"$hello"
grep -qF "$probe" "$hello"
PORT=41000 cli "$a" start | jq -e --arg id "$id_a" --arg url "$url_a" '.id != $id and .url == $url' >/dev/null
[[ $(<"$(storage "$a")/marker") == 'first checkout' ]]
cli "$a" stop
cli "$a" logs >"$tmp/restart.log"
cli "$b" stop
cli "$a" list --json | jq -e 'length == 0' >/dev/null
record=$XDG_DATA_HOME/senketsu/sessions/$(jq -er .namespace "$tmp/a.json")/session.json
jq --argjson pid "$$" '.pid=$pid | .state="running" | .active=true' "$record" >"$record.tmp"
mv "$record.tmp" "$record"
reject cli "$a" stop
cli "$a" status | jq -e '.state == "failed" and (.active | not)' >/dev/null
SENKETSU_DASHBOARD=$tmp/missing reject cli "$a" start
cli "$a" status | jq -e '.state == "failed" and (.active | not)' >/dev/null
[[ -z $(find "$XDG_DATA_HOME/senketsu/sessions" -perm /077 -print -quit) ]]
if grep -rqF "$SENKETSU_SECRET_GLOBAL__Probe" "$XDG_DATA_HOME/senketsu/sessions" "$tmp/"*.json \
    "$tmp/follow" "$tmp/attached" "$tmp/restart.log"; then
    printf 'Secret leaked into session output\n' >&2
    exit 1
fi
printf 'Sessions: separate ports and data, dashboard, detach, rebuild, restart and safe stop passed\n'
