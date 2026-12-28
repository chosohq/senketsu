#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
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

fail() { printf 'grpc streaming: %s\n' "$*" >&2; exit 1; }
mkdir "$tmp/work"
cp -r codegen/grpc/{consumer,generator,workspace.blood,package.lock} "$tmp/work/"
cp -r "$fixtures/streaming" "$tmp/protos"
out=$tmp/work/consumer/generated
service=catalog.v1.Shelf
generate() {
    bin/senketsu generate grpc --protos "$tmp/protos" --include "$fixtures/shared" --out "$out" "$@"
}
reject() {
    local want=$1
    shift
    if generate "$@" >"$tmp/log" 2>&1; then fail "accepted $*"; fi
    grep -Fq -- "$want" "$tmp/log" || { head "$tmp/log" >&2; fail "expected $want"; }
}
compile() (cd "$tmp/work" && "$blood" --db "$tmp/store" --frozen "$@")

reject 'duplicate --streaming' --streaming --streaming
reject 'without --streaming' --gateway --expose "$service.Count"
reject 'without --streaming' --gateway --expose "$service.Echo"
reject 'unknown service or method' --streaming --gateway --expose "$service.Missing"
reject 'unknown service or method' --streaming --gateway --expose common.Imported.Echo
printf 'syntax = "proto2"; package old; message M {} service S { rpc Read(stream M) returns (M); }\n' \
    > "$tmp/protos/old.proto"
reject 'only proto3 schemas' --streaming
rm "$tmp/protos/old.proto"
[[ ! -e $out ]] || fail 'invalid inputs produced bindings'
generate --gateway --expose "$service.Lookup"
jq -e '. == [{"path":"/catalog.v1.Shelf/Lookup","input":"common.Id","output":"common.Id"}]' \
    "$out/methods.json" >/dev/null
generate --streaming --gateway --expose "$service.List" --expose "$service.Echo"
jq -e 'map(.path) == ["/catalog.v1.Shelf/List","/catalog.v1.Shelf/Echo"]' "$out/methods.json" >/dev/null
if grep -ER 'Lookup|Count|Imported|rpc_lookup|rpc_count' "$out"; then fail 'gateway exposed private RPCs'; fi
compile check
cp -r "$out" "$tmp/gateway"
generate --gateway --expose "$service.Echo" --expose "$service.List" --streaming --expose "$service.List"
diff -r "$tmp/gateway" "$out"
reject 'without --streaming' --service "$service"
diff -r "$tmp/gateway" "$out"
generate --streaming --service "$service"
jq -e 'map([.path, .client_streaming, .server_streaming]) == [
    ["/catalog.v1.Shelf/Lookup", false, false],
    ["/catalog.v1.Shelf/List", false, true],
    ["/catalog.v1.Shelf/Count", true, false],
    ["/catalog.v1.Shelf/Echo", true, true]
]' "$out/methods.json" >/dev/null
cp "$fixtures/streaming.blood" "$tmp/work/consumer/"
compile build --dev rpcapp.main -o "$tmp/streams"

start() {
    coproc SERVER { exec "$tmp/streams" serve; }
    pid=$SERVER_PID
    read -r -t 5 port <&"${SERVER[0]}"
    [[ $port =~ ^[1-9][0-9]{0,4}$ && $port -le 65535 ]] || fail 'invalid loopback port'
}
finish() {
    wait "$pid"
    pid=''
}
start
"$tmp/streams" "$port"
finish

cd "$tmp"
frame() {
    printf '\x00\x00\x00\x00\x02'
    printf '%s\n' "$1" | protoc -I"$fixtures/streaming" -I"$fixtures/shared" --encode="$2" "$3"
}
for id in 1 2 3; do frame "id: $id" common.Id common/id.proto > "id$id"; done
frame 'limit: 3' catalog.v1.Page shelf.proto > page
frame 'count: 3' catalog.v1.Total shelf.proto > total
cat id1 id2 id3 > many
printf '\x00\x00\x00\x00\x00' > zero
cat id1 zero > late
printf '\x00\x00\x00\x00\x02\x08\x80' > malformed
printf '\x00\x00\x00\x04\x01' > oversized
printf '\x00\x00\x00\x00\x02\x08' > truncated

opts=(-q --noproxy '*' --http2-prior-knowledge --max-time 5 --no-progress-meter -D headers
    -H 'content-type: application/grpc' -H 'te: trailers')
status() {
    grep -q '^HTTP/2 200' headers
    grep -qi '^content-type: application/grpc+proto' headers
    grep -q "^grpc-status: $1"$'\r$' headers
}
request() {
    start
    curl "${opts[@]}" --data-binary @"$2" -o reply -fsS "http://127.0.0.1:$port/$service/$1"
    finish
    status "$3"
    cmp reply "$4"
}
request List page 0 many
grep -q '^x-shelf: reference' headers
grep -q '^x-count: 3' headers
request List many 3 /dev/null
request List /dev/null 3 /dev/null
request Count many 0 total
request Count /dev/null 0 zero
request Count malformed 3 /dev/null
request Count oversized 8 /dev/null
request Count truncated 13 /dev/null
request Echo late 5 id1
grep -q '^grpc-status-details-bin: CAU' headers

start
node --input-type=module - "$port" "$service" <<'JS'
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { connect } from "node:http2"

const first = readFileSync("id3")
const second = readFileSync("id1")
const client = connect(`http://127.0.0.1:${process.argv[2]}`)
const rpc = client.request({":method": "POST", ":path": `/${process.argv[3]}/Echo`,
    "content-type": "application/grpc", te: "trailers"})
const timer = setTimeout(() => rpc.destroy(new Error("bidirectional echo deadline")), 5000)
let headers, trailers
rpc.on("response", value => { headers = value })
rpc.on("trailers", value => { trailers = value })
try {
    rpc.write(first)
    let received = Buffer.alloc(0)
    for await (const data of rpc) {
        received = Buffer.concat([received, data])
        assert(received.length <= first.length + second.length)
        if (!rpc.writableEnded && received.length >= first.length) {
            assert.deepEqual(received, first)
            rpc.end(second)
        }
    }
    assert.equal(headers[":status"], 200)
    assert.equal(headers["content-type"], "application/grpc+proto")
    assert.equal(trailers["grpc-status"], "0")
    assert.deepEqual(received, Buffer.concat([first, second]))
} finally {
    clearTimeout(timer)
    client.destroy()
}
JS
finish
printf 'Typed gRPC server, client and bidi streaming over h2c passed\n'
cd "$fixtures/../../.."
bash tests/grpc-channel.sh
