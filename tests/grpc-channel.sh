#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
export BLOOD_TOOLCHAIN=local
blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=$(command -v blood); fi
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/work" "$tmp/bin"
cp -r codegen/grpc/{consumer,generator,workspace.blood,package.lock} "$tmp/work/"
(cd codegen/grpc && BLOOD_NO_VERDICT_CACHE=1 "$blood" --frozen test)
cp codegen/grpc/fixtures/channel.blood "$tmp/work/consumer/"
for util in bash clang cmp cp dirname find flock grep jq ld mkdir mktemp mv realpath rm sha256sum sort stat xargs; do
    ln -s "$(command -v "$util")" "$tmp/bin/$util"
done
(
    export PATH=$tmp/bin
    if command -v protoc; then exit 1; fi
    args=(--pooled --streaming --protos codegen/grpc/fixtures/streaming --include codegen/grpc/fixtures/shared
        --out "$tmp/work/consumer/generated")
    if bin/senketsu generate grpc "${args[@]}" --pooled 2>"$tmp/err"; then exit 1; fi
    grep -q 'duplicate --pooled' "$tmp/err"
    bin/senketsu generate grpc "${args[@]}"
    cd "$tmp/work"
    "$blood" --frozen --db "$tmp/store" build --dev rpcapp.main -o "$tmp/client"
)
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 \
    -subj /CN=channel-test -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>"$tmp/log"
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj /CN=localhost \
    -keyout "$tmp/server.key" -out "$tmp/server.csr" 2>>"$tmp/log"
openssl x509 -req -in "$tmp/server.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" \
    -CAcreateserial -days 1 -out "$tmp/server.crt" \
    -extfile <(printf 'subjectAltName=DNS:localhost\nextendedKeyUsage=serverAuth\n') 2>>"$tmp/log"
node tests/grpc-channel.mjs "$tmp"
