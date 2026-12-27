#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

bash tests/gateways.sh

scratch=$(mktemp -d)
pids=()
cleanup() {
    for pid in "${pids[@]}"; do
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    done
    rm -rf -- "$scratch"
}
trap cleanup EXIT

fixtures=codegen/testdata
plan=$fixtures/plan.json
spec=$fixtures/books.json
package=$scratch/examples/hello
mkdir -p "$package"

generate() { bin/senketsu generate "$@"; }
reject() {
    local expected=$1
    shift
    if generate "$@" >"$scratch/out" 2>"$scratch/error" || [[ -s $scratch/out ]] ||
        ! grep -Fq "$expected" "$scratch/error"; then
        printf 'Expected rejection (%s) for generate %s\n' "$expected" "$*" >&2
        head "$scratch/error" >&2
        exit 1
    fi
}
invalid() {
    jq "$1" "$spec" >"$scratch/bad.json"
    reject "$2" gateway "$plan" book-store "$scratch/bad.json" hello.books
    { printf '%s\n' '---'; jq -c . "$scratch/bad.json"; } >"$scratch/bad.yaml"
    reject "$2" gateway "$plan" book-store "$scratch/bad.yaml" hello.books
}
invalid_yaml() {
    printf '%s\n' "$1" >"$scratch/bad.yml"
    reject "$2" internal "$plan" book-store "$scratch/bad.yml" hello.books
}

jq -S '.paths["/shelves/{shelf}/books/{id}"].parameters |= reverse' "$spec" >"$scratch/reordered.json"
cp "$fixtures/books.yaml" "$scratch/books.yml"
for mode in internal gateway; do
    name=books
    if [[ $mode == gateway ]]; then name=public_books; fi
    file=$package/$name.blood
    generate "$mode" "$plan" book-store "$spec" "hello.$name" >"$file"
    diff -u "$fixtures/$mode.golden" "$file"
    generate "$mode" "$plan" book-store "$spec" "hello.$name" | cmp "$file" -
    generate "$mode" "$plan" book-store "$scratch/reordered.json" "hello.$name" | cmp "$file" -
    generate "$mode" "$plan" book-store "$fixtures/books.yaml" "hello.$name" | cmp "$file" -
    generate "$mode" "$plan" book-store "$scratch/books.yml" "hello.$name" | cmp "$file" -
done
grep -Fq 'pub fn Client.restock(' "$package/books.blood"
if grep -E 'Inventory|restock|PATCH' "$package/public_books.blood" ||
    grep -F 'passthrough' "$package"/*.blood; then exit 1; fi
jq '.paths = {}' "$spec" >"$scratch/empty.json"
generate internal "$plan" book-store "$scratch/empty.json" hello.empty >"$package/empty.blood"
[[ $(<"$package/empty.blood") == 'namespace hello.empty' ]]
jq '.services[2].routes |= map(if .method == "POST" then .method = "PUT"
    elif .method == "PATCH" then .method = "DELETE" else . end)' "$plan" >"$scratch/other-plan.json"
jq '.openapi = "3.0.3" | .paths["/books"] |= {put: .post}
    | .paths["/shelves/{shelf}/books/{id}"] |= {parameters, delete: .patch}
    | .components.schemas.Inventory.properties.price = {"type":"number","format":"float"}' \
    "$spec" >"$scratch/other.json"
generate internal "$scratch/other-plan.json" book-store "$scratch/other.json" hello.other >"$package/other.blood"
grep -Fq '"PUT", path, body' "$package/other.blood"
grep -Fq '"DELETE", path, body' "$package/other.blood"

reject 'usage:' unknown "$plan" book-store "$spec" hello.books
reject 'invalid Blood namespace' internal "$plan" book-store "$spec" ''
reject 'invalid Blood namespace' internal "$plan" book-store "$spec" 'hello.books$'
reject 'unknown or duplicate service' gateway "$plan" missing "$spec" hello.books
jq '.services[2].routes[1].public = "false"' "$plan" >"$scratch/bad-plan.json"
reject 'invalid catalog route' gateway "$scratch/bad-plan.json" book-store "$spec" hello.books
jq '.services[2].routes |= . + [.[0]]' "$plan" >"$scratch/bad-plan.json"
reject 'duplicate catalog route' gateway "$scratch/bad-plan.json" book-store "$spec" hello.books
jq 'del(.services[2].routes[0])' "$plan" >"$scratch/bad-plan.json"
reject 'undeclared catalog route' gateway "$scratch/bad-plan.json" book-store "$spec" hello.books
printf '%s\n' '{"paths":{"/books":{"get":{}}},"paths":{}}' >"$scratch/duplicate.json"
reject 'duplicate JSON key' gateway "$plan" book-store "$scratch/duplicate.json" hello.books
printf '%s\n' '{"paths":{}}' '{"paths":{}}' >"$scratch/multiple.json"
reject 'multiple documents' internal "$plan" book-store "$scratch/multiple.json" hello.books
cp "$fixtures/books.yaml" "$scratch/yaml.json"
reject 'expected a plan and an OpenAPI document' internal "$plan" book-store "$scratch/yaml.json" hello.books
printf '%s\n' 'services: [{name: book-store, routes: []}]' >"$scratch/plan.yaml"
reject 'expected a plan and an OpenAPI document' internal "$scratch/plan.yaml" book-store "$scratch/empty.json" hello.books
minimal=$'openapi: 3.0.3\ninfo: {title: Books, version: "1.0"}\npaths: {}'
for name in books books.JSON; do
    printf '%s\n' "$minimal" >"$scratch/$name"
    generate internal "$plan" book-store "$scratch/$name" hello.empty | cmp "$package/empty.blood" -
done
invalid_yaml 'paths: [' 'invalid YAML'
invalid_yaml '# no spec' 'empty YAML input'
invalid_yaml "$minimal"$'\n---\n'"$minimal" 'multiple YAML documents'
invalid_yaml "$minimal"$'\n---' 'multiple YAML documents'
invalid_yaml "$minimal"$'\n"\\u0070aths": {}' 'duplicate mapping key'
invalid_yaml "info: {200: ok, '200': other}" 'duplicate YAML key'
invalid_yaml 'info: {true: yes}' 'quote non-string YAML keys'
invalid_yaml 'info: {[a, b]: yes}' 'scalar YAML key'
invalid_yaml 'info: {<<: {title: ok}}' 'merge keys'
invalid_yaml 'info: &a [*a]' 'aliases, anchors'
invalid_yaml 'info: !include other.yaml' 'explicit tags'
invalid_yaml 'info: {version: .inf}' 'non-finite YAML number'
invalid_yaml $'openapi: 3.1.0\ninfo: {title: Books, version: 1.0}\npaths: {}' 'info.title/version'
invalid_yaml "$minimal"$'\ncomponents: {schemas: {Book: {$ref: "./model.yaml#/Book"}}}' 'invalid local reference'
invalid_yaml "${minimal% \{\}}"$'\n  /books:\n    post: {operationId: bad-name}' 'operationId'
truncate -s 1048577 "$scratch/large.yaml"
reject 'at most 1 MiB' internal "$plan" book-store "$scratch/large.yaml" hello.books
reject 'local file' internal "$plan" book-store "$scratch/missing.yaml" hello.books
invalid '.openapi = "2.0"' 'expected OpenAPI'
invalid '.servers = [{"url":"https://untrusted.invalid"}]' 'unsupported OpenAPI'
invalid 'del(.paths[].patch.operationId)' 'operationId'
invalid '.paths["/books"].post.operationId = "restock"' 'duplicate operationId'
invalid '.paths["/books"].post.operationId = "name\n"' 'operationId'
invalid '.paths["/books"].post.operationId = "fn"' 'operationId'
invalid '.paths["/books"].post.operationId = "resolve"' 'operationId'
invalid '.paths["/books"].trace = {}' 'unsupported path item'
invalid '.paths["/partial-{id}"] = {}' 'invalid path'
invalid '.paths["/foo/../bar"] = {}' 'invalid path'
invalid '.paths["//untrusted"] = {}' 'invalid path'
invalid ".paths[\"/bad/\$origin\"] = {}" 'invalid path'
invalid '.paths["/shelves/{shelf}/books/{id}"].parameters[0].required = false' 'invalid path or query'
invalid '.paths["/shelves/{shelf}/books/{id}"].parameters[0].name = "key"' 'must match template'
invalid '.paths["/shelves/{shelf}/books/{id}"].parameters |= . + [.[0]]' 'duplicate parameter'
invalid '.paths["/shelves/{shelf}/books/{id}"].get.parameters[0].in = "header"' 'invalid path or query'
invalid '.paths["/shelves/{shelf}/books/{id}"].get.requestBody = {}' 'GET cannot'
invalid '.paths["/books"].post.requestBody.required = false' 'required JSON request'
invalid '.paths["/books"].post.responses["204"] = {"description":"empty"}' 'one JSON success'
ref=".components.schemas.Book.properties.authors.items.\"\$ref\""
invalid "$ref = \"https://untrusted.invalid/author\"" 'invalid local reference'
invalid "$ref = \"../author.json\"" 'invalid local reference'
invalid "$ref = \"#/components/schemas/Missing\"" 'invalid local reference'
invalid "$ref = \"#/components/schemas/Book\"" 'recursive schema'
invalid '.components.schemas.Book.properties.authors.items.type = "string"' 'invalid local reference'
invalid ".components.schemas.Book.properties[\"x\$bad\"] = {\"type\":\"string\"}" 'invalid property name'
invalid '.components.schemas.Book.required += ["unknown"]' 'invalid required properties'
invalid '.components.schemas.Book.properties.title.type = "unknown"' 'unsupported scalar'
invalid '.["x-encore"] = {"sensitive":"true"}' 'invalid x-encore at #/x-encore'
invalid '.components.schemas.Unused = {"x-encore":{"extra":true}}' 'invalid x-encore at #/components/schemas/Unused'
invalid '.paths["/books"].post["x-encore"] = {"expose":false}' 'invalid x-encore at #/paths/~1books/post/x-encore'
invalid '.paths["/books"].post["x-encore"] = false' 'invalid x-encore'
invalid '.paths["/books"].post.requestBody["x-encore"] = {"sensitive":true}' 'unsupported requestBody'
invalid '.paths["/shelves/{shelf}/books/{id}"].parameters[0]["x-encore"] = {"sensitive":null}' 'invalid x-encore'

jq '
  .["x-encore"].sensitive = true
  | .paths["/shelves/{shelf}/books/{id}"] |= (
      .parameters[0]["x-encore"].sensitive = true
      | .get["x-encore"] = {}
      | .get.parameters[0].schema["x-encore"].sensitive = true
      | .patch["x-encore"].sensitive = false)
  | .paths["/books"] |= (
      .["x-encore"].sensitive = false
      | .post.parameters = [{in:"header", name:"X-Pin", schema:{type:"string"},"x-encore":{sensitive:true}}]
      | .post.responses["201"].headers["X-Pin"] = {schema:{type:"string","x-encore":{sensitive:true}}}
      | .post.responses["201"].content = .post.requestBody.content)
  | .components.schemas.Book.properties |= (
      .authors = {type:"array",items:.authors}
      | .sponsor = .authors.items.items
      | .title += {format:"password",writeOnly:true})
  | .components.schemas.Author.properties.name["x-encore"].sensitive = true
' "$spec" >"$scratch/marked.json"
{ printf '%s\n' '---'; jq -c . "$scratch/marked.json"; } >"$scratch/marked.yaml"
recording() { generate recording "$plan" book-store "$1" hello.recording; }
recording "$scratch/marked.json" >"$package/recording.blood"
recording "$scratch/marked.yaml" | cmp "$package/recording.blood" -
for service in portal library; do
    generate recording "$fixtures/privacy-plan.json" "$service" "$fixtures/$service.yaml" "senketsu.${service}_policy" \
        | cmp "sdk/export/${service}_policy_tests.blood" -
done
grep -Fq '"name":"restock","method":"PATCH","path":"/shelves/{shelf}/books/{id}","sensitive":false' "$package/recording.blood"
jq '.["x-encore"].sensitive = true | .paths["/books"].post["x-encore"].sensitive = false
    | .components.schemas.Book.properties.authors.items["x-encore"].sensitive = true' "$spec" >"$scratch/ref-mark.json"
generate internal "$plan" book-store "$scratch/ref-mark.json" hello.books | cmp "$package/books.blood" -
recording "$scratch/ref-mark.json" >"$scratch/ref-mark"
grep -Fq '{"path":"/*/authors/*","kind":"mask"}' "$scratch/ref-mark"
jq '.paths["/books"].post.responses.default = {description:"error",content:{"application/json":{schema:{type:"string","x-encore":{sensitive:true}}}}}' \
    "$scratch/marked.json" >"$scratch/mixed.json"
recording "$scratch/mixed.json" >"$scratch/mixed"
grep -Fq '"response":[]},{"name":"get_book"' "$scratch/mixed"
jq '.components.schemas |= (reduce range(1;12) as $i (.;
      (if $i == 1 then "Author" else "Pair\($i-1)" end) as $ref
      | .["Pair\($i)"] = {type:"object",properties:{a:{"$ref":"#/components/schemas/\($ref)"},b:{"$ref":"#/components/schemas/\($ref)"}}}))
    | .components.schemas.Book.properties.authors.items = {"$ref":"#/components/schemas/Pair11"}' "$spec" >"$scratch/fan.json"
reject 'too many recording fields' recording "$plan" book-store "$scratch/fan.json" hello.recording
jq '.components.schemas.Book.properties.title |= (reduce range(18) as $i (.; {type:"array",items:.}))' "$spec" >"$scratch/deep.json"
reject 'recording path limit' recording "$plan" book-store "$scratch/deep.json" hello.recording
jq '.components.schemas.Book.properties.authors.items = {"$ref":"#/components/schemas/Book"}' "$spec" >"$scratch/cycle.json"
reject 'recursive schema' recording "$plan" book-store "$scratch/cycle.json" hello.recording
jq '.services[2].routes = [range(129) | {method:"POST",path:("/books/"+tostring)}]' "$plan" >"$scratch/many-plan.json"
for count in 128 129; do
    jq --argjson count "$count" '.paths["/books"].post as $op
        | .paths = (reduce range($count) as $i ({}; .["/books/\($i)"] = {post:($op + {operationId:"book\($i)"})}))' \
        "$spec" >"$scratch/many.json"
    if (( count == 128 )); then
        generate recording "$scratch/many-plan.json" book-store "$scratch/many.json" hello.recording >"$scratch/bound"
        jq '.components.schemas.Author.properties += (reduce range(30) as $i ({}; .["extra\($i)"] = {type:"string"}))' \
            "$scratch/many.json" >"$scratch/oversize.json"
        reject 'recording policy exceeds' recording "$scratch/many-plan.json" book-store "$scratch/oversize.json" hello.recording
    else
        reject 'too many recording operations' recording "$scratch/many-plan.json" book-store "$scratch/many.json" hello.recording
    fi
done

cp -R sdk workspace.blood package.lock "$plan" "$scratch"
cp examples/hello/package.blood "$fixtures/main.blood" "$package"
cp "$fixtures/recording.blood" "$package/capture.blood"
cd "$scratch"
export BLOOD_TOOLCHAIN=local SENKETSU_SECURITY_PROFILE=local SENKETSU_TARGET=self-hosted
blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=blood; fi
"$blood" --frozen check examples/hello
"$blood" --frozen lint examples/hello
BLOOD_NO_VERDICT_CACHE=1 "$blood" --frozen test examples/hello/main.blood
"$blood" --frozen build hello.main -o app

for mode in internal gateway; do
    ./app "$mode" >"$mode.port" &
    pids+=("$!")
    deadline=$((SECONDS + 10))
    until [[ -s $mode.port ]]; do
        kill -0 "${pids[-1]}"
        (( SECONDS < deadline )) || exit 1
        sleep .05
    done
    [[ $(<"$mode.port") =~ ^[1-9][0-9]{0,4}$ ]]
done
SENKETSU_SERVICE_BOOK_STORE="http://127.0.0.1:$(<internal.port)" \
    SENKETSU_GATEWAY="http://127.0.0.1:$(<gateway.port)" ./app
"$blood" --frozen build hello.capture.main -o capture
./capture >capture.port 2>capture.log &
pids+=("$!")
deadline=$((SECONDS + 10))
until [[ -s capture.port ]]; do
    kill -0 "${pids[-1]}"
    (( SECONDS < deadline )) || exit 1
    sleep .05
done
origin="http://127.0.0.1:$(<capture.port)"
post() {
    local target=$1 body=$2 verb=${3:-POST}
    curl -qfsS --noproxy '*' -X "$verb" -H 'Content-Type: application/json' -H 'X-Pin: canary-header' \
        --data-binary "$body" -D headers -o reply "$origin$target"
    grep -iq '^x-pin: canary-header' headers
    printf '%s' "$body" | cmp - reply
}
post '/books?tag=canary-query' '[{"title":"visible","authors":[[{"name":"canary-one"},{"name":"canary-two"}],[]],"sponsor":{"na\u006de":"canary-three"}}]'
post '/books' '[{"title":"canary-trailing"}] broken'
post '/shelves/canary-path/books/7?tag=canary-tag' 'canary-whole' GET
post '/passthrough' 'canary-unknown' GET
curl -qfsS --noproxy '*' "$origin/observations" >journal
if grep -Fq 'canary-' journal capture.log capture.port; then exit 1; fi
jq -e '
    length == 4 and all(.[]; .status == 200 and .duration_us >= 0 and .service == "book-store")
    and .[0].spans[0].name == "GET" and .[0].path == "" and .[1].spans[0].name == "get_book"
    and .[1].path == "/shelves/{shelf}/books/{id}" and .[1].method == "GET"
    and all(.[0:2][].spans[]; .detail == "" and .resource == "")
    and ([.[2].spans[].detail | select(. == "[WITHHELD]")] | length == 2)
    and .[3].spans[0].name == "add_books"
    and ([.[3].spans[] | select(.detail != "") | (.detail | fromjson)] ==
        ([{"title":"visible","authors":[[{"name":"[REDACTED]"},{"name":"[REDACTED]"}],[]],"sponsor":{"name":"[REDACTED]"}}] as $safe | [$safe,$safe]))
' journal >/dev/null
echo 'Generated Blood clients passed validation, snapshots and live loopback calls'
