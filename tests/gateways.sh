#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

scratch=$(mktemp -d)
pid=
stop() {
    if [[ -n $pid ]]; then
        kill -TERM "$pid"
        wait "$pid"
        pid=
    fi
}
cleanup() { stop 2>/dev/null || true; rm -rf -- "$scratch"; }
trap cleanup EXIT
root=$PWD
mkdir -p "$scratch/examples/hello" "$scratch/public"
cp -R sdk workspace.blood package.lock "$scratch/"
cp examples/hello/package.blood "$scratch/examples/hello/"
cp codegen/testdata/exposure.blood "$scratch/examples/hello/main.blood"
cp codegen/testdata/{plan,books}.json codegen/testdata/books.yaml "$scratch/"
cd "$scratch"
printf 'test' >public/index.html
export SENKETSU_DASHBOARD=$scratch/public SENKETSU_SECURITY_PROFILE=local SENKETSU_TARGET=self-hosted
export BLOOD_TOOLCHAIN=local PORT=$((20000 + RANDOM % 10000))
unset SENKETSU_RUNTIME SENKETSU_GATEWAY_NAME SENKETSU_DEV SENKETSU_BIND_ALL SENKETSU_PREVIEW_HOST TEST_RECORDING
export SENKETSU_GATEWAY="http://127.0.0.1:$PORT"

generate() { (cd "$root" && bin/senketsu generate "$@"); }
client() { generate gateway "$scratch/$1" book-store "$scratch/books.$2" hello.edge "${@:3}"; }
routes() { generate routes "$scratch/$1" "${@:2}"; }
reject() {
    local expected=$1
    shift
    if "$@" >out 2>err || [[ -s out ]] || ! grep -Fq "$expected" err; then
        printf 'Expected %s from %s\n' "$expected" "$*" >&2
        head err >&2
        exit 1
    fi
}

jq '.gateways = [{name:"edge",expose:[
    {service:"book-store",path:"/v2/{n}/{s}",rewrite:"/shelves/{s}/books/{n}"},
    {service:"book-store",path:"/uploads/{who}",rewrite:"/books"},
    {service:"book-store",path:"/books/{*tail}"},
    {service:"other",path:"/books/latest"},
    {service:"book-store",path:"/books/{id}"}]},
    {name:"closed"}]
    | .services[2].expose=[{gateway:"edge",path:"/books/{*tail}"}]
    | .services[1].routes=[{method:"POST",path:"/books/latest"}]' plan.json >edge.json
jq '.gateways |= .[:1]' edge.json >sole.json
jq '.gateways=[]' plan.json >none.json
jq '.services[1].expose=[{gateway:"edge",path:"/books/{slug}"}]' edge.json >conflict.json
jq '.services[2].expose += [{gateway:"edge",path:"/bad/{x}",rewrite:"/oops/{y}"}]' edge.json >unbound.json
jq '.services[2].expose[0].gateway="other"' edge.json >unknown.json
jq '.gateways[0].expose[0].methods=["GET"]' edge.json >verbs.json
jq '.gateways[0].expose=[{service:"book-store",path:"/shelves/me/books/{id}"}]' edge.json >partial.json
jq '.gateways[0].expose=[{service:"book-store",path:"/api/{*rest}",rewrite:"/{*rest}"}]' edge.json >prefix.json
jq '.gateways[0].expose[0].path="/$v2/{n}/{s}" |
    .gateways[0].expose += [{service:"book-store",path:"/books"}]' edge.json >fixed.json
reject 'No gateways declared' routes plan.json --gateway edge
reject 'exactly one' routes none.json
reject 'exactly one' client edge.json json
reject 'Unknown gateway' routes edge.json --gateway absent
reject 'Unknown gateway' routes unknown.json --gateway edge
reject 'Conflicting gateway paths' routes conflict.json --gateway edge
reject 'Conflicting gateway paths' client conflict.json yaml --gateway edge
reject 'Unbound or incompatible' client unbound.json json --gateway edge
reject 'invalid catalog' routes verbs.json --gateway edge
reject 'usage:' routes edge.json --gateway ''
reject 'usage:' generate internal "$scratch/edge.json" book-store "$scratch/books.json" hello.edge --gateway edge
routes edge.json --gateway edge >routes.json 2>warnings
grep -Fq 'has no matching route on book-store' warnings
jq -e '.gateway == "edge" and (.unmatched | length == 2) and
    ([.routes[] | select(.public_path != "") | [.service,.method,.public_path]] ==
    [["other","POST","/books/latest"],["book-store","GET","/v2/{id}/{shelf}"],["book-store","PATCH","/v2/{id}/{shelf}"]])
    and (.routes | map(select(.omitted) | .path) == ["/books"])' routes.json >/dev/null
routes sole.json 2>/dev/null | cmp routes.json -
client edge.json json --gateway edge >examples/hello/edge.blood 2>warnings
grep -Fq 'omitted book-store.add_books on edge' warnings
client sole.json yaml 2>/dev/null | cmp examples/hello/edge.blood -
client partial.json json --gateway edge >partial 2>warnings
grep -Fq 'omitted book-store.get_book' warnings
[[ $(<partial) == 'namespace hello.edge' ]]
client edge.json json --gateway closed >empty 2>warnings
[[ $(<empty) == 'namespace hello.edge' && ! -s warnings ]]
client prefix.json json --gateway edge >prefix 2>warnings
grep -Fq 'let path = "/api/shelves/"' prefix
grep -Fq 'let path = "/api/books"' prefix
generate gateway "$scratch/fixed.json" book-store "$scratch/books.json" hello.fixed --gateway edge >examples/hello/fixed.blood 2>warnings
if grep -Fq 'omitted' warnings; then exit 1; fi
grep -Fq 'pub fn Client.add_books' examples/hello/fixed.blood
generate internal "$scratch/edge.json" book-store "$scratch/books.json" hello.books | cmp - "$root/codegen/testdata/internal.golden"
generate recording "$scratch/edge.json" book-store "$scratch/books.json" hello.recording >examples/hello/recording.blood
blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=blood; fi
"$blood" --frozen build --dev hello.main -o app
start() {
    cp "$1" active.json
    ./app >stdout 2>stderr &
    pid=$!
    local deadline=$((SECONDS + 10))
    until curl -qfs --noproxy '*' "$SENKETSU_GATEWAY/readyz" >/dev/null; do
        if ! kill -0 "$pid" || (( SECONDS >= deadline )); then head stderr >&2; exit 1; fi
        sleep .05
    done
}
refused() {
    cp "$1" active.json
    local status=0
    timeout 4 ./app >stdout 2>stderr || status=$?
    [[ $status == "$2" ]]
}
request() {
    local code=$1 verb=$2 path=$3 result
    shift 3
    result=$(curl -qsS --noproxy '*' --path-as-is -X "$verb" -o body -w '%{http_code}' "$@" "$SENKETSU_GATEWAY$path")
    [[ $result == "$code" ]] || { printf '%s %s: %s not %s\n' "$verb" "$path" "$result" "$code" >&2; exit 1; }
}
start plan.json
request 200 GET /shelves/a/books/42
request 405 PATCH /shelves/a/books/42
request 404 GET /v2/42/a
stop
refused none.json 4
refused edge.json 4
export SENKETSU_GATEWAY_NAME=absent
refused edge.json 4
export SENKETSU_GATEWAY_NAME=closed
start edge.json
request 404 GET /shelves/a/books/42
request 404 POST /books
request 404 GET /v2/42/a
stop
export SENKETSU_GATEWAY_NAME=edge
refused conflict.json 3
refused unbound.json 3
refused unknown.json 3
refused verbs.json 2
start partial.json
request 200 GET /shelves/me/books/42
request 404 GET /shelves/a/books/42
stop
start prefix.json
request 200 GET '/api/shelves/a/books/42?x=1&x=%2f'
[[ $(<body) == 'book-store GET /shelves/a/books/42?x=1&x=%2f' ]]
request 404 GET /api
request 200 GET /api/
[[ $(<body) == 'book-store GET /' ]]
stop
start edge.json
./app call
./app redirect
request 404 POST /books
request 200 GET /books/
request 200 GET /books/8
[[ $(<body) == 'book-store GET /books/8' ]]
request 200 GET /books/8/photo
request 200 GET /books/latest
[[ $(<body) == 'other GET /books/latest' ]]
request 404 GET /shelves/a/books/42
request 404 GET /passthrough
request 400 GET /v2/42/a%2Fb
request 403 POST /v2/42/a -H 'X-Senketsu-Meta-Ctx-Tenant: denied'
request 200 POST '/uploads/alice?x=1&x=%2f&bare'
[[ $(<body) == 'book-store POST /books?x=1&x=%2f&bare' ]]
stop
start fixed.json
./app fixed
request 200 GET /books
request 200 GET /books/
request 200 GET /books/7
stop
unset SENKETSU_GATEWAY_NAME
export SENKETSU_RUNTIME=$scratch/workload.json
jq -n '{metadata:{app:"library",target:"self-hosted",workload:"api",environment:{name:"test",type:"test"}},
        hosted_gateways:["edge"],hosted_services:["book-store","other"],hosted_workers:[],
        service_grants:{"book-store":[],other:[]},service_discovery:{},colocated:[]}' >binding.json
jq '.hosted_gateways=[]' binding.json >workload.json
refused sole.json 4
jq '.hosted_services=["book-store"] | del(.service_grants.other)' binding.json >workload.json
refused sole.json 4
cp binding.json workload.json
export SENKETSU_DEV=1
start sole.json
./app call
request 200 GET /dev/catalog
jq -e '[.services[] | .name as $s | .routes[] | select(.public) | [$s,.method,.path]] ==
    [["other","POST","/books/latest"],["book-store","GET","/v2/{id}/{shelf}"],["book-store","PATCH","/v2/{id}/{shelf}"]]' body >/dev/null
request 200 GET /dev/traces
jq -e 'length == 2 and all(.[]; .service=="book-store" and .path=="/v2/{n}/{s}" and .status==200)' body >/dev/null
request 403 GET /v2/42/a -H 'Origin: https://unknown.invalid'
request 404 GET /passthrough
stop
export TEST_RECORDING=1
start plan.json
request 200 GET /shelves/canary-shelf/books/42
request 200 GET /passthrough
request 200 GET /dev/traces
jq -e 'length == 2 and .[1].spans[0].name=="get_book" and .[1].path=="/shelves/{shelf}/books/{id}"
    and .[0].spans[0].name=="GET" and .[0].path==""' body >/dev/null
if grep -Fq canary body stderr stdout; then exit 1; fi
stop
jq '.gateways[0].expose += [{service:"book-store",path:"/books-by-id/{id}/{shelf}",rewrite:"/shelves/{shelf}/books/{id}"}]' sole.json >record.json
start record.json
request 200 GET /books-by-id/42/canary-shelf
request 200 GET /v2/42/canary-shelf
request 200 POST /uploads/canary
request 200 GET /dev/traces
jq -e 'length == 3 and all(.[]; .service=="book-store") and
    .[2].spans[0].name=="get_book" and .[2].path=="/books-by-id/{id}/{shelf}" and
    .[1].spans[0].name=="GET" and .[1].path=="" and
    .[0].spans[0].name=="add_books" and .[0].path=="/uploads/{who}"' body >/dev/null
if grep -Fq canary body stderr stdout; then exit 1; fi
stop
echo 'Selected gateway metadata, generated clients and live Blood listeners agree'
