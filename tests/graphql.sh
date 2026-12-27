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
schema=$scratch/schema.graphql
operations=$scratch/operations.graphql
client=$app/graphql.blood

generate() { bin/senketsu generate graphql "$schema" "$operations" hello.graphql "$client" "$@"; }

cat >"$schema" <<'SDL'
schema { query: Reads, mutation: Writes }
enum Visibility { PUBLIC PRIVATE }
input Profile { displayName: String!, visibleTo: Visibility!, tags: [String!], visits: Int! = 0 }
type User { id: ID!, name: String!, score: Float!, visibleTo: Visibility!, friends: [User]! }
"""Example: query Read { ready }"""
type Reads {
  user(id: ID!, limit: Int): User
  ready: Boolean!
}
type Writes { change(input: Profile!, note: String): Boolean! }
SDL
cat >"$operations" <<'GQL'
query LookupUser($userID: ID!, $limit: Int = 12) {
  profile: user(id: $userID, limit: $limit) {
    ...Identity
    score
    friends { id }
    friends { ... on User { name } }
  }
}
fragment Identity on User { id displayName: name visibleTo }
query Ready { ready }
mutation ChangeName($profile: Profile!) {
  change(input: $profile, note: "\"## ${bad}")
}
GQL

generate /internal/graph-v2
grep -Fq 'GRAPHQL_PATH: str = "/internal/graph-v2"' "$client"
generate
cp "$client" "$scratch/expected"
generate
cmp "$scratch/expected" "$client"

reject() {
    local expected=$1
    shift
    if generate "$@" 2>"$scratch/error"; then
        printf 'accepted invalid input: %s\n' "$expected" >&2
        exit 1
    fi
    grep -Fiq -- "$expected" "$scratch/error" || { printf '%s\n' "$(<"$scratch/error")" >&2; exit 1; }
    cmp "$scratch/expected" "$client"
}

for path in '' 'https://other' '//other' '/graphql?x=y' '/%2e%2e' '/x/../y' '/x#y' '/x\y' '"/'; do
    reject 'fixed service path' "$path"
done
if bash bin/graphql "$schema" "$operations" $'hello\npub fn injected() {}' "$client" 2>/dev/null; then exit 1; fi
ln -s "$client" "$scratch/symlink.blood"
if bash bin/graphql "$schema" "$operations" hello.graphql "$scratch/symlink.blood" 2>/dev/null; then exit 1; fi

cp "$schema" "$scratch/schema"
for executable in 'query Sneak { ready }' 'fragment Bits on Reads { ready }' '{ ready }'; do
    printf '\n%s\n' "$executable" >>"$schema"
    reject 'executable definitions'
    cp "$scratch/schema" "$schema"
done
printf 'type Query { ready: Missing }\n' >"$schema"
reject 'Unknown type'
printf 'type Query {\n' >"$schema"
reject 'Syntax Error'
printf 'type Query { ready(limit: Int = "wrong"): Boolean }\n' >"$schema"
reject 'invalid default value'
printf 'type Query { ready: String ready: Boolean }\n' >"$schema"
reject 'only be defined once'
printf 'type Other { ready: Boolean }\n' >"$schema"
reject 'Query root'
cp "$scratch/schema" "$schema"

bad_operation() {
    printf '%s\n' "$1" >"$operations"
    reject "$2"
}
bad_operation 'query Bad { unknown }' 'Cannot query field'
bad_operation 'query Bad { user(id: "1") }' 'selection'
bad_operation 'query Bad { user(id: "1") { typo } }' 'Cannot query field'
bad_operation "query Bad(\$id: Boolean!) { user(id: \$id) { name } }" 'expecting type'
bad_operation 'query Bad { ...Missing }' 'Unknown fragment'
bad_operation 'query Bad { ...A } fragment A on Reads { ...A }' 'within itself'
bad_operation 'query Bad { ready } query Bad { ready }' 'only one operation'
bad_operation 'query Bad { ready @skip(if: 1) }' 'Boolean'
bad_operation 'query Bad { __schema { queryType { name } } }' 'Introspection'
bad_operation 'query Bad { fieldId: ready field_id: ready }' 'Conflicting Blood name'
bad_operation 'query Bad { ready } type Extra { x: Int }' 'not executable'
bad_operation '{ ready }' 'named query'
bad_operation 'mutation Bad { change(input: {displayName: "Ada", visibleTo: UNKNOWN}) }' 'enum'
truncate -s 65537 "$operations"
reject '65536 bytes'
printf '\ntype Subscription { alerts: String } extend schema { subscription: Subscription }\n' >>"$schema"
bad_operation 'subscription { alerts }' 'named query'
bad_operation 'subscription Changes { unknown }' 'Cannot query field'
printf '\ndirective @unsupported on FIELD\n' >>"$schema"
bad_operation 'subscription Changes { alerts @unsupported }' 'Unsupported operation directive'
printf '\ninterface Entity { id: ID! } extend type Reads { entity: Entity }\n' >>"$schema"
bad_operation 'query Lookup { entity { name } }' 'Cannot query field'
printf '\nscalar Time extend type Reads { clock: Time }\n' >>"$schema"
bad_operation 'query Clock { clock { id } }' 'selection'
printf '\ninput Filter { next: Filter } extend type Reads { filtered(filter: Filter): Boolean }\n' >>"$schema"
cat >"$operations" <<'GQL'
query Skip { ready @skip(if: true) }
query Tag { __typename }
subscription Changes { alerts }
query Lookup { entity { id } }
query Clock { clock }
query Find($f: Filter) { filtered(filter: $f) }
GQL
generate
for symbol in call_skip call_tag call_changes call_lookup call_clock call_find GraphqlBox; do
    grep -Fq "$symbol" "$client"
done
cp "$scratch/expected" "$client"

cat >"$app/main.blood" <<'BLOOD'
namespace hello

pub fn main() fails { senketsu.CallError, std.os.Errno, std.json.Bad } {
    provide { std.sys.Clock.Live, std.sys.Random.Live, std.sys.Env.Test, http.Client.Stub(.empty()) } {
        let plan = senketsu.Catalog { app: "sample", services: [
            senketsu.Service { name: "api", calls: ["users"] },
            senketsu.Service { name: "users" },
        ] }
        std.sys.Env.Test.set("SENKETSU_SERVICE_USERS", "http://users")
        let peer = plan.resolve("api", "users")?
        let ctx = senketsu.Context.start(senketsu.RequestInfo { service: "api", method: "GET", pattern: "/" })?
        http.ClientStubCtrl.on_post("/graphql", 200,
            r#"{"data":{"profile":{"id":"42","displayName":"Ada","visibleTo":"PRIVATE","score":3.5,"friends":[null,{"id":"43","name":"Lin"}]}},"errors":[{"message":"gone","path":["profile","friends",0],"locations":[{"line":1,"column":2}],"extensions":{"code":"MISSING"}}],"extensions":{"cost":4}}"#)
        let response = hello.graphql.call_lookup_user(peer, mut ctx, hello.graphql.LookupUserVariables { user_id: "42" })?
        let .Some(result) = response.data else { assert false; return }
        let .Some(profile) = result.profile else { assert false; return }
        assert profile.id == "42" && profile.display_name == "Ada"
        assert profile.visible_to is .Private
        assert profile.score == 3.5
        assert profile.friends[0].is_none()
        let .Some(friend) = profile.friends[1] else { assert false; return }
        assert friend.name == "Lin" && friend.id == "43"
        assert response.extensions == r#"{"cost":4}"#
        assert response.errors[0].message == "gone"
        assert response.errors[0].extensions == r#"{"code":"MISSING"}"#
        assert response.errors[0].locations[0].column == 2
        assert std.json.encode(response.errors[0].path) == r#"["profile","friends",0]"#
        http.ClientStubCtrl.clear_routes()
        http.ClientStubCtrl.on_post("/graphql", 200, r#"{"data":{"change":true}}"#)
        let changed = hello.graphql.call_change_name(peer, mut ctx, hello.graphql.ChangeNameVariables {
            profile: hello.graphql.InputProfile { display_name: "Lin", visible_to: .Public, tags: .Some(["x"]) },
        })?
        let .Some(applied) = changed.data else { assert false; return }
        assert applied.change && changed.errors.is_empty()
        http.ClientStubCtrl.clear_routes()
        http.ClientStubCtrl.on_post("/graphql", 200, r#"{"errors":[{"message":"not ready"}]}"#)
        let failed = hello.graphql.call_ready(peer, mut ctx)?
        assert failed.data.is_none() && failed.errors[0].message == "not ready"
        let requests = http.ClientStubCtrl.requests()
        assert requests.len() == 3
        for req in requests {
            assert req.url == "http://users/graphql" && req.method == .Post
            assert req.body.default_content_type() == .Some("application/json")
            assert req.headers.get("traceparent").is_some()
        }
        let .Json { data: lookup } = requests[0].body else { assert false; return }
        let wire = std.json.Cursor.new(lookup)
        let query = wire.field("query")?.as_str()?
        assert query.contains(r#"query LookupUser($userID:ID!"#) && query.contains("fragment Identity")
        assert !query.contains("ChangeName") && !query.contains("Ready")
        assert wire.field("operationName")?.as_str()? == "LookupUser"
        assert wire.field("variables")?.field("userID")?.as_str()? == "42"
        assert wire.field("variables")?.get_field("limit")?.is_none()
        let .Json { data: mutation } = requests[1].body else { assert false; return }
        let change = std.json.Cursor.new(mutation)
        assert change.field("query")?.as_str()?.contains(r###"note:"\"## ${bad}""###)
        assert change.field("variables")?.field("profile")?.field("visibleTo")?.as_str()? == "PUBLIC"
        assert change.field("variables")?.field("profile")?.get_field("visits")?.is_none()
        let .Json { data: ready } = requests[2].body else { assert false; return }
        assert ready == r#"{"query":"query Ready{ready}","operationName":"Ready","variables":{}}"#
        for body in ["{}", r#"{"data":null}"#, r#"{"data":{"ready":"bad"}}"#, r#"{"data":{}}"#] {
            http.ClientStubCtrl.clear_routes()
            http.ClientStubCtrl.on_post("/graphql", 200, body)
            assert (try hello.graphql.call_ready(peer, mut ctx)) is .Err(.InvalidResponse)
        }
        http.ClientStubCtrl.clear_routes()
        http.ClientStubCtrl.on_post("/graphql", 503, "{}")
        assert (try hello.graphql.call_ready(peer, mut ctx)) is .Err(.Status(503))
        assert http.ClientStubCtrl.open_body_count() == 0
    }
}
BLOOD

blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=blood; fi
export BLOOD_TOOLCHAIN=local
cd "$scratch"
"$blood" --frozen check examples/hello
"$blood" --frozen lint examples/hello
"$blood" --frozen build hello.main -o "$scratch/caller"
"$scratch/caller"
printf 'GraphQL client generation and typed Blood calls passed\n'
cd - >/dev/null
bash tests/graphql-sources.sh
bash tests/graphql-types.sh
bash tests/graphql-wire.sh
