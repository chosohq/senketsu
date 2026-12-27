#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
bash tests/grpc-sources.sh
export BLOOD_TOOLCHAIN=local
blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=blood; fi
fixtures=$PWD/codegen/grpc/fixtures
tmp=$(mktemp -d)
pid=''
cleanup() {
    if [[ -n $pid ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT

fail() { printf 'grpc test: %s\n' "$*" >&2; exit 1; }
reject() {
    local want=$1
    shift
    if bin/senketsu generate grpc "$@" >"$tmp/log" 2>&1; then fail "accepted $*"; fi
    grep -Fq -- "$want" "$tmp/log" || { head "$tmp/log" >&2; fail "expected $want"; }
}
mkdir "$tmp/work"
cp -r codegen/grpc/{consumer,generator,workspace.blood,package.lock} "$tmp/work/"
out=$tmp/work/consumer/generated
spec=(--protos "$fixtures/protos" --include "$fixtures/shared" --out "$out")

reject 'unknown service or method' "${spec[@]}" --gateway --expose catalog.v1.Books.Missing
reject 'unknown service or method' "${spec[@]}" --gateway --expose common.Imported.Echo
reject 'unknown service or method' "${spec[@]}" --service catalog.v1.Books --gateway --expose catalog.v1.Inventory
reject 'unknown service:' "${spec[@]}" --service catalog.v1.Missing
reject 'requires --gateway' "${spec[@]}" --expose catalog.v1.Books
reject 'requires --expose' "${spec[@]}" --gateway
reject 'fully qualified' "${spec[@]}" --gateway --expose /catalog.v1.Books/Get
reject 'missing value' "${spec[@]}" --service ''
reject 'ambiguous import' "${spec[@]}" --include "$fixtures/shared"
[[ ! -e $out ]] || fail 'invalid inputs produced bindings'

mkdir "$tmp/protos"
bad=(--protos "$tmp/protos" --out "$out")
ln -s "$fixtures/protos/books.proto" "$tmp/protos/link.proto"
reject 'unsafe schema path' "${bad[@]}"
rm "$tmp/protos/link.proto"
printf 'syntax = "proto3"; import "../outside.proto";\n' > "$tmp/protos/test.proto"
reject 'outside.proto' "${bad[@]}"
printf 'syntax = "proto3"; package x; message M {} service S { rpc Get(M) returns (stream M); }\n' \
    > "$tmp/protos/test.proto"
reject 'streaming RPC is not supported' "${bad[@]}"
printf 'syntax = "proto2"; package x; message M {} service S { rpc Get(M) returns (M); }\n' \
    > "$tmp/protos/test.proto"
reject 'only proto3 schemas' "${bad[@]}"
truncate -s 4194305 "$tmp/protos/test.proto"
reject 'exceed 4 MiB' "${bad[@]}"

bin/senketsu generate grpc "${spec[@]}" --gateway --expose catalog.v1.Books.Get
cp -r "$out" "$tmp/gateway"
jq -e '. == [{"path":"/catalog.v1.Books/Get","input":"common.Id","output":"catalog.v1.Book"}]' \
    "$out/methods.json" >/dev/null
if grep -ER 'Internal|Inventory|Imported|rpc_internal' "$out"; then fail 'gateway contains a private method'; fi
bash bin/grpc "${spec[@]}" --gateway --expose catalog.v1.Books.Get --expose catalog.v1.Books.Get
diff -r "$tmp/gateway" "$out"
reject 'unknown service or method' "${spec[@]}" --gateway --expose catalog.v1.Books.Missing
diff -r "$tmp/gateway" "$out"

compile() (cd "$tmp/work" && "$blood" --db "$tmp/store" --frozen "$@")
compile check
compile test generator
bash bin/grpc "${spec[@]}" --gateway --expose catalog.v1.Books
jq -e 'map(.path) == ["/catalog.v1.Books/Get","/catalog.v1.Books/Internal"]' "$out/methods.json" >/dev/null
bash bin/grpc "${spec[@]}" --service common.Imported
jq -e 'map(.path) == ["/common.Imported/Echo"]' "$out/methods.json" >/dev/null
[[ ! -e $out/books.grpc.blood && -f $out/common/id.grpc.blood ]] || fail 'stale dispatcher'
bash bin/grpc "${spec[@]}"
jq -e 'map(.path) == ["/catalog.v1.Books/Get","/catalog.v1.Books/Internal","/catalog.v1.Inventory/Lookup"]' \
    "$out/methods.json" >/dev/null
cp -r "$out" "$tmp/internal"
bash bin/grpc "${spec[@]}"
diff -r "$tmp/internal" "$out"
ln -s "$tmp/missing" "$out/unsafe"
reject 'refusing links' "${spec[@]}"
rm "$out/unsafe"
printf 'handwritten\n' > "$out/notes"
reject 'modified or untracked' "${spec[@]}"
grep -qx handwritten "$out/notes"
rm "$out/notes"
printf 'modified\n' >> "$out/books.pb.blood"
reject 'modified or untracked' "${spec[@]}"
grep -qx modified "$out/books.pb.blood"
cp "$tmp/internal/books.pb.blood" "$out/books.pb.blood"
cp "$fixtures/main.blood" "$tmp/work/consumer/"
compile build --dev rpcapp.main -o "$tmp/rpc"

start() {
    coproc SERVER { exec "$tmp/rpc" serve; }
    pid=$SERVER_PID
    read -r -t 5 port <&"${SERVER[0]}"
    [[ $port =~ ^[1-9][0-9]{0,4}$ && $port -le 65535 ]] || fail 'invalid loopback port'
}
finish() {
    wait "$pid"
    pid=''
}
start
"$tmp/rpc" "$port"
finish

request() {
    start
    curl -qfsS --noproxy '*' --http2-prior-knowledge --max-time 5 \
        -H 'content-type: application/grpc' -H 'te: trailers' --data-binary @"$1" \
        -D "$tmp/headers" -o "$tmp/reply" "http://127.0.0.1:$port/catalog.v1.Books/${3:-Get}"
    finish
    grep -q '^HTTP/2 200' "$tmp/headers"
    grep -qi '^content-type: application/grpc+proto' "$tmp/headers"
    grep -q "^grpc-status: $2"$'\r$' "$tmp/headers"
}
cd "$fixtures"
{
    printf '\x00\x00\x00\x00\x02'
    printf 'id: 42\n' | protoc -Ishared --encode=common.Id common/id.proto
} > "$tmp/message"
request "$tmp/message" 0
grep -q '^x-shelf: reference' "$tmp/headers"
printf '\x00\x00\x00\x00\x0f' > "$tmp/prefix"
head -c5 "$tmp/reply" | cmp - "$tmp/prefix"
tail -c+6 "$tmp/reply" | protoc -Ishared -Iprotos --decode=catalog.v1.Book books.proto > "$tmp/book"
printf 'title: "Atlas"\nid: 42\ntags: "a"\ntags: "b"\n' | cmp - "$tmp/book"
printf 'syntax="proto3"; package catalog.v1; message Book { uint64 id=2; uint64 future=99; }\n' > "$tmp/new.proto"
printf 'id: 42\nfuture: 999\n' > "$tmp/new-book"
{
    printf '\x00\x00\x00\x00\x06'
    protoc -I"$tmp" --encode=catalog.v1.Book new.proto < "$tmp/new-book"
} > "$tmp/new-message"
request "$tmp/new-message" 0 Internal
cmp "$tmp/new-message" "$tmp/reply"
tail -c+6 "$tmp/reply" | protoc -I"$tmp" --decode=catalog.v1.Book new.proto | cmp - "$tmp/new-book"
cat "$tmp/message" "$tmp/message" > "$tmp/duplicate"
request "$tmp/duplicate" 3
[[ ! -s $tmp/reply ]] || fail 'two requests yielded a unary response'
printf 'gRPC selectors, native unary h2c and protoc wire interoperability passed\n'
