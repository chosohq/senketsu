#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"

scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
cp -R sdk workspace.blood package.lock "$scratch/"
app=$scratch/examples/hello
mkdir -p "$app"
cp examples/hello/package.blood "$app/"
cp tests/graphql/caller.blood "$app/main.blood"
cp tests/graphql/production.blood "$app/"
bin/senketsu generate internal codegen/testdata/plan.json book-store codegen/testdata/books.json hello.books >"$app/books.blood"
cat >"$scratch/schema.graphql" <<'SDL'
schema { query: Query, mutation: Mutation, subscription: Feed }
type Query { ready: Boolean! }
type Mutation { save(id: ID!): Boolean! }
type Feed { tick(userID: ID!, limit: Int): Tick! }
type Tick { id: ID!, count: Int!, note: String }
SDL
cat >"$scratch/operations.graphql" <<'GQL'
query Ready { ready }
mutation Save($id: ID!) { save(id: $id) }
subscription OnTick($userID: ID!, $limit: Int = 3) {
  update: tick(userID: $userID, limit: $limit) { ...Details }
}
fragment Details on Tick { id count note }
GQL
bin/senketsu generate graphql "$scratch/schema.graphql" "$scratch/operations.graphql" hello.feed "$app/feed.blood" /gql
printf '{"name":"users","api":{"specs":[{"type":"graphql","schema":"schema.graphql","path":"/gql"}]}}\n' >"$scratch/users.json"
printf '{"name":"api","clients":["users"]}\n' >"$scratch/consumer.json"
bin/senketsu generate graphql --client "$scratch/consumer.json" "$scratch/users.json" graphql hello.raw "$app/raw.blood"
blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=blood; fi
export BLOOD_TOOLCHAIN=local
fixture=$PWD/tests/graphql/server.py
cd "$scratch"
openssl req -new -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:P-256 -days 1 \
    -subj /CN=fixture-root -addext basicConstraints=critical,CA:true -keyout ca.key -out ca.pem 2>/dev/null
openssl req -new -nodes -newkey ec -pkeyopt ec_paramgen_curve:P-256 -subj /CN=localhost \
    -keyout server.key -out server.csr 2>/dev/null
printf 'subjectAltName=IP:127.0.0.1,DNS:api.test\nbasicConstraints=CA:false\nextendedKeyUsage=serverAuth\n' >ext
openssl x509 -req -in server.csr -CA ca.pem -CAkey ca.key -CAcreateserial \
    -out server.pem -days 1 -extfile ext 2>/dev/null
"$blood" --frozen check examples/hello
"$blood" --frozen lint examples/hello
"$blood" --frozen build hello.main -o caller
python3 "$fixture"
