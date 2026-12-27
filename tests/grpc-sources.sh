#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
pid=''
cleanup() {
    if [[ $pid ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
export BLOOD_TOOLCHAIN=local
blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=$(command -v blood); fi
mkdir "$tmp/bin" "$tmp/work" "$tmp/catalog" "$tmp/second"
for util in bash cat clang cmp cp diff dirname find flock grep jq ld mkdir mktemp mv realpath rm sha256sum sort stat xargs; do
    ln -s "$(command -v "$util")" "$tmp/bin/$util"
done
export PATH=$tmp/bin
if command -v protoc; then exit 1; fi
fixtures=$PWD/codegen/grpc/fixtures
cp -r codegen/grpc/{consumer,generator,workspace.blood,package.lock} "$tmp/work/"
cp -r "$fixtures/protos" "$tmp/catalog/"
cp -r "$fixtures/shared" "$tmp/"
root=$tmp/catalog/protos
out=$tmp/work/consumer/generated
service=$tmp/catalog/encore.service.json
app=$tmp/encore.app.json
generate() { bin/senketsu generate grpc --spec "$service" --app "$app" --out "$out" "$@"; }
reject() {
    local error=$1
    shift
    if generate "$@" > "$tmp/log" 2>&1; then printf 'unexpected success: %s\n' "$error" >&2; exit 1; fi
    grep -Fq -- "$error" "$tmp/log" || { cat "$tmp/log" >&2; exit 1; }
    diff -r "$tmp/valid" "$out"
}
printf '%s\n' '{ // proto roots' '"api":{"protos":["shared", /* fallback */ "second",],},}' > "$app"
cat > "$service" <<'JSON'
{
  "name": "catalog", "api": {"specs": [
    {"type":"grpc", "protos":"./protos"},
    {"type":"grpc", "name":"admin", "protos":"protos", "services":["common.Imported"]}
  ]}
}
JSON
printf 'not a schema\n' > "$tmp/second/unused.proto"
generate
jq -e 'map(.path)==["/catalog.v1.Books/Get","/catalog.v1.Books/Internal","/catalog.v1.Inventory/Lookup"]' "$out/methods.json"
[[ ! -e $out/unused.pb.blood && ! -e $out/google ]]
cp -r "$out" "$tmp/valid"
cp "$service" "$tmp/service"
reject 'unknown gRPC API' --api unknown
reject 'cannot be combined' --service catalog.v1.Books
printf '%s\n' '{"api":{"specs":[{"type":"grpc","protos":"../shared"}]}}' > "$service"
reject 'relative protos directory'
printf '%s\n' '{"api":{"specs":[{"type":"grpc","protos":"protos","services":[]}]}}' > "$service"
reject 'nonempty array'
cp "$tmp/service" "$service"
cp "$tmp/second/unused.proto" "$tmp/shared/"
reject 'ambiguous import: unused.proto'
rm "$tmp/shared/unused.proto"
cp -r "$tmp/shared/common" "$tmp/second/"
reject 'ambiguous import: common/id.proto'
rm -r "$tmp/second/common"
for prefix in '\xef\xbb' '\xef\xbb\xbf\xef\xbb\xbf' ' \xef\xbb\xbf'; do
    { printf '%b' "$prefix"; cat "$fixtures/protos/books.proto"; } > "$root/books.proto"
    reject 'books.proto:'
done
{ printf '\xef\xbb\xbf'; cat "$fixtures/shared/common/id.proto"; } > "$tmp/shared/common/id.proto"
printf '\xef\xbb\xbf' > "$root/books.proto"
cat >> "$root/books.proto" <<'PROTO'
syntax = "proto" /* 'ignored' */ '3';
package catalog.v1;
import 'common/' // import "missing";
       "\151d" ".proto";
message Book { string title = 1; uint64 id = 2; repeated string tags = 3; }
service Books {
  rpc Get(common.Id) returns (Book);
  rpc Internal(Book) returns (Book);
}
service Inventory { rpc Lookup(common.Id) returns (Book); }
PROTO
generate
diff -r "$tmp/valid" "$out"
printf 'import "second/" "missing.proto";\n' >> "$root/books.proto"
reject 'second/missing.proto'
cp "$fixtures/protos/books.proto" "$root/"
mkdir "$root/books.pb.blood"
printf 'syntax = "proto3"; package conflict;\n' > "$root/books.pb.blood/item.proto"
reject 'generated path collision'
rm -r "$root/books.pb.blood"
printf 'syntax="proto3"; package catalog.v1; message Oversize { string field%02100000d = 1; }\n' 0 > "$root/extra.proto"
reject 'descriptor set exceeds 4 MiB'
rm "$root/extra.proto"
generate --api admin
jq -e 'map(.path)==["/common.Imported/Echo"]' "$out/methods.json"
[[ ! -e $out/books.grpc.blood ]]
cat > "$root/more.proto" <<'PROTO'
syntax = "proto3";
package catalog.v1;
import "google/protobuf/timestamp.proto";
import "bridge.proto";
message GetProductRequest {
  reserved "old" 'Name', "retired";
  string id = 1 [json_name="item" "Id"];
  optional int32 count = 2;
  oneof payload { bytes raw = 3; Product nested = 4; }
  message Product { google.protobuf.Timestamp created_at = 1; }
  map<string, common.Id> labels = 5;
  enum Color { COLOR_UNSPECIFIED = 0; COLOR_BLUE = 1; }
  Color color = 6;
  grpc.health.v1.Check health = 7;
}
service Products {
  rpc GetProduct(GetProductRequest) returns (GetProductRequest) { option idempotency_level = NO_SIDE_EFFECTS; }
}
PROTO
printf 'syntax="proto3"; package grpc.health.v1; import public "common/id.proto"; message Check { common.Id id = 1; }\n' > "$tmp/second/bridge.proto"
generate
cp -r "$out" "$tmp/expanded"
mkdir -p "$tmp/second/google/protobuf"
printf 'syntax="proto3"; package google.protobuf; message Timestamp { string vendor = 1; }\n' \
    > "$tmp/second/google/protobuf/timestamp.proto"
generate
grep -Fq 'pub vendor: str' "$out/google/protobuf/timestamp.pb.blood"
rm "$tmp/second/google/protobuf/timestamp.proto"
printf '{"api":{"protos":["second","shared"]}}\n' > "$app"
generate
diff -r "$tmp/expanded" "$out"
cp "$fixtures/products.blood" "$tmp/work/consumer/"
(
    cd "$tmp/work"
    "$blood" --frozen check
    "$blood" --frozen build --dev rpcapp.main -o "$tmp/client"
)
coproc SERVER { exec "$tmp/client" serve; }
pid=$SERVER_PID
read -r -t 5 port <&"${SERVER[0]}"
"$tmp/client" "$port"
wait "$pid"
pid=''
printf 'Native gRPC manifest generation, diagnostics, recovery, codecs and loopback passed without protoc\n'
