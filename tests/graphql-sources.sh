#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"

scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
shop=$scratch/shop
catalog=$scratch/catalog
consumer=$shop/consumer.json
target=$catalog/target.json
output=$scratch/client.blood
mkdir -p "$shop/queries/deep" "$shop/queries-old" "$shop/ops" "$catalog/sdl"
printf 'type Query { book: Book! ready: Boolean! }\ntype Book { title: String! }\ntype Mutation { rate: Boolean! }\n' >"$catalog/sdl/store.graphql"
printf 'type Query { count: Int! }\n' >"$catalog/sdl/admin.graphql"
printf 'query Lookup { book { ...Details } }\n' >"$shop/queries/a.graphql"
printf 'fragment Details on Book { title }\n' >"$shop/queries/deep/b.gql"
printf 'mutation Rate { rate }\n' >"$shop/queries/deep/c.gql"
printf 'query Status { ready }\n' >"$shop/custom.txt"
printf 'query Admin { count }\n' >"$shop/ops/admin.gql"
printf 'not a GraphQL document\n' >"$shop/queries/notes.txt"
touch "$shop/queries-old/not.graphql"
for skipped in node_modules .git build target dist encore_gen encore.gen .encore .venv env; do
    mkdir "$shop/queries/$skipped"
    touch "$shop/queries/$skipped/not.graphql"
done
touch "$shop/queries/env/pyvenv.cfg"
ln -s "$shop/ops" "$shop/queries/link"
ln -s "$shop/ops/admin.gql" "$shop/queries/link.graphql"
mkfifo "$shop/queries/pipe.gql"

store='{"type":"graphql","schema":"./sdl/store.graphql"}'
admin='{"type":"graphql","name":"admin","path":"/private/store-v2","schema":"sdl/admin.graphql","sensitive":true}'
specs() { printf '{"name":"catalog","api":{"specs":[%s]}}\n' "$1" >"$target"; }
clients() { printf '{"name":"shop","clients":[%s]}\n' "$1" >"$consumer"; }
select_docs() { clients "\"other\",{\"service\":\"catalog\",\"graphql\":$1}"; }
generate() { bin/senketsu generate graphql --client "$consumer" "$target" "${1-graphql}" hello.catalog "${2-$output}"; }
reject() {
    local message=$1
    shift
    if generate "$@" 2>"$scratch/error"; then
        printf 'accepted invalid input: %s\n' "$message" >&2
        exit 1
    fi
    grep -Fiq -- "$message" "$scratch/error" || { printf '%s\n' "$(<"$scratch/error")" >&2; exit 1; }
    cmp "$scratch/expected" "$output"
}

specs "{\"type\":\"http\",\"prefix\":\"/v1/web\"},$store"
select_docs '"./queries/"'
generate
grep -Fq 'GRAPHQL_PATH: str = "/graphql"' "$output"
grep -Fq 'pub fn call_lookup(' "$output"
grep -Fq 'fragment Details' "$output"
grep -Fq 'pub fn call_rate(' "$output"
cp "$output" "$scratch/expected"
for selection in '"queries/**/*.{graphql,gql}"' '"queries/*.{graphql,gql}"' \
    '["queries/deep/c.gql","./queries/a.graphql","queries\\deep\\b.gql"]' \
    '{"graphql":["queries/deep/[b-c].gql","queries/?.graphql","queries/?.graphql","queries"]}'; do
    select_docs "$selection"
    generate
    cmp "$scratch/expected" "$output"
done
select_docs '"custom.txt"'
generate graphql "$scratch/literal.blood"
grep -Fq 'pub fn call_status(' "$scratch/literal.blood"
select_docs '"*.txt"'
reject 'Syntax Error'
select_docs '"custom.*"'
generate graphql "$scratch/glob.blood"
cmp "$scratch/literal.blood" "$scratch/glob.blood"

specs "$store,$admin"
select_docs '{"graphql":"queries","admin":"ops/admin.gql"}'
generate
cmp "$scratch/expected" "$output"
generate admin "$scratch/admin.blood"
grep -Fq 'GRAPHQL_PATH: str = "/private/store-v2"' "$scratch/admin.blood"
grep -Fq 'pub fn call_admin(' "$scratch/admin.blood"
if grep -Eq 'call_lookup|call_rate' "$scratch/admin.blood"; then exit 1; fi
for raw in '"catalog"' '{"service":"catalog"}' '{"service":"catalog","graphql":{"graphql":"queries"}}'; do
    clients "$raw"
    generate admin "$scratch/raw.blood"
    grep -Fq 'pub fn execute<' "$scratch/raw.blood"
    grep -Fq 'pub fn subscribe<' "$scratch/raw.blood"
    grep -Fq 'GRAPHQL_PATH: str = "/private/store-v2"' "$scratch/raw.blood"
    if grep -Eq 'call_lookup|call_rate|call_admin' "$scratch/raw.blood"; then exit 1; fi
done

reject 'no GraphQL API named' unknown
select_docs '"queries"'
reject 'multiple GraphQL APIs'
select_docs '{"graphql":"queries","typo":"ops/admin.gql"}'
reject 'no GraphQL API named'
select_docs '{"graphql":"queries","admin":"ops/missing*.gql"}'
reject 'matched no files'
select_docs '{"graphql":"queries","admin":"queries"}'
reject 'Cannot query field' admin
specs "$store"
for selection in '""' '"."' '[7]' '["queries",null]' '{"graphql":{"nested":"queries"}}' \
    '"/etc/not-an-input"' '"C:\\queries"' '"C:queries"' '"\\queries"' '"queries/../queries"' '"queries\\..\\queries"'; do
    select_docs "$selection"
    reject 'relative'
done
select_docs '[]'
reject 'nonempty GraphQL operation selectors'
select_docs '{}'
reject 'nonempty GraphQL API map'
select_docs '{"":"queries"}'
reject 'nonempty GraphQL API name'
for invalid in 'queries/[a.gql' 'queries/[z-a].gql' 'queries/*.{gql,graphql'; do
    select_docs "\"$invalid\""
    reject 'Invalid GraphQL glob'
done
for missing in 'missing' 'queries/none*.graphql' 'queries/link.graphql' 'queries/link/admin.gql' \
    'queries/pipe.gql' 'queries/encore_gen/not.graphql' 'queries/env' 'queries/node_modules/*.graphql'; do
    select_docs "[\"queries\",\"$missing\"]"
    reject 'matched no files'
done
clients '"elsewhere"'
reject 'does not list'
clients '"catalog",{"service":"catalog"}'
reject 'repeat a target'
clients '"shop","catalog"'
reject 'cannot name itself'
clients '{"service":"catalog","documents":"queries"}'
reject 'client service name'
clients '{"service":"catalog","graphql":null}'
reject 'relative'
printf '{"clients": [\n' >"$consumer"
reject 'JSON manifest'
printf '{"clients":["catalog"],"unused":"\xff"}\n' >"$consumer"
reject 'JSON manifest'
truncate -s 1048577 "$consumer"
reject '1048576 bytes'
mv "$consumer" "$shop/other.json"
ln -s other.json "$consumer"
reject 'without symlinks'
rm "$consumer"

clients '"catalog"'
specs '{"type":"http","prefix":"/graphql"}'
reject 'no GraphQL API'
specs "$store,$store"
reject 'duplicate API name'
specs "$store,{\"type\":\"http\",\"prefix\":\"/graphql\"}"
reject 'duplicate API name'
specs '{"type":"graphql","name":"bad-name","schema":"sdl/store.graphql"}'
reject 'API identifier'
specs '{"type":"graphql","schema":"sdl/store.graphql","expose":["gateway"]}'
reject 'invalid GraphQL API declaration'
specs "$store,{\"type\":\"graphql\",\"name\":\"other\",\"schema\":\"sdl/admin.graphql\"}"
reject 'duplicate GraphQL mount'
for path in '' '/__encore/healthz' 'relative' '//host' '/a/../b' '/graphql?x=1' '/%2e'; do
    specs "{\"type\":\"graphql\",\"schema\":\"sdl/store.graphql\",\"path\":\"$path\"}"
    reject 'fixed service path'
done
specs '{"type":"graphql","schema":"../catalog/sdl/store.graphql"}'
reject 'relative path'
ln -s "$catalog/sdl" "$catalog/link"
for schema in 'sdl' 'sdl/missing.graphql' 'link/store.graphql'; do
    specs "{\"type\":\"graphql\",\"schema\":\"$schema\"}"
    reject 'local schema file'
done
specs "$store"
cp "$catalog/sdl/store.graphql" "$scratch/schema"
truncate -s 1048577 "$catalog/sdl/store.graphql"
reject '1048576 bytes'
cp "$scratch/schema" "$catalog/sdl/store.graphql"
printf 'query NotSchema { ready }\n' >>"$catalog/sdl/store.graphql"
reject 'executable definitions'
cp "$scratch/schema" "$catalog/sdl/store.graphql"

select_docs '"queries"'
printf 'query Lookup { ready }\n' >"$shop/queries/duplicate.gql"
reject 'only one operation'
rm "$shop/queries/duplicate.gql"
printf 'query Split {\n' >"$shop/queries/x.gql"
printf 'ready }\n' >"$shop/queries/y.gql"
reject 'Syntax Error'
rm "$shop/queries/"{x,y}.gql
truncate -s 65536 "$shop/queries/extra.gql"
reject '65536 bytes'
rm "$shop/queries/extra.gql"
mkdir "$shop/many"
touch "$shop/many/"{1..129}.gql
select_docs '"many"'
reject '128 GraphQL operation files'
select_docs '"queries"'
for source in "$consumer" "$target" "$catalog/sdl/store.graphql" "$shop/queries/deep/b.gql"; do
    ln "$source" "$scratch/alias.blood"
    if generate graphql "$scratch/alias.blood" 2>/dev/null; then exit 1; fi
    [[ $source -ef $scratch/alias.blood ]]
    rm "$scratch/alias.blood"
done
generate
cmp "$scratch/expected" "$output"
printf 'query Recovered { ready }\n' >"$shop/queries/extra.gql"
generate
grep -Fq 'pub fn call_recovered(' "$output"
printf 'GraphQL manifest selection, local discovery and recovery passed\n'
