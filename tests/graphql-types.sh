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
generate() { bin/senketsu generate graphql "$schema" "$operations" hello.graphql "$client"; }

cat >"$schema" <<'SDL'
scalar Metadata
enum Role { ADMIN TEAM_MEMBER }
input Filter {
  authorID: ID!
  limit: Int! = 20
  and: [Filter!]
  not: Filter
  role: Role
  group: Group
}
input Group { parent: Filter }
interface Node { id: ID! }
interface Named implements Node { id: ID!, name: String! }
type User implements Named & Node {
  id: ID!, name: String!, avatar: String!, details: Metadata!, manager: User
}
type Post implements Node { id: ID!, title: String!, author: User! }
type Bot implements Node { id: ID! }
union Hit = User | Post | Bot
type Query {
  catalog(filter: Filter!, page: Int!): [Node!]!
  search: [[Hit]]!
  shared: Node
  user: User!
  tooDeep: [[[[[Int]]]]]
}
type Mutation { save(input: Metadata!, labels: [[String]!]!): Metadata! }
type Subscription { changed(authorID: ID!): Node!, deleted: ID! }
SDL
cat >"$operations" <<'GQL'
query Browse($filter: Filter!, $page: Int! = 2, $verbose: Boolean!) {
  ...Catalog
  search {
    __typename @include(if: $verbose)
    ... on User { label: name manager { name } }
    ... on Post { label: title author { name } }
  }
  shared { id }
  me: user {
    __typename
    id @skip(if: true)
    id
    ... on Node { ... on User { details } ... on Post { title } }
    ...Extra @include(if: $verbose)
  }
  me: user @include(if: $verbose) { name }
}
fragment Extra on User { avatar }
fragment Catalog on Query {
  rows: catalog(filter: $filter, page: $page) { ...Base kind: __typename }
}
fragment Base on Node {
  id
  ... on Named { displayName: name }
  ... on Post { title author { id } }
}
mutation Save($input: Metadata!, $labels: [[String]!]!) { save(input: $input, labels: $labels) }
subscription Changes($authorID: ID = "42") {
  event: changed(authorID: $authorID) { __typename ...Base ... on Post { author { name } } }
}
GQL
generate

(
    cd codegen/graphql
    bun --no-env-file --no-install - "$schema" "$client" <<'JS'
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { buildSchema, executeSync, getOperationAST, parse, subscribe, validate } from "graphql";
const schema = buildSchema(readFileSync(process.argv[2], "utf8"));
const source = readFileSync(process.argv[3], "utf8");
const user = { __typename: "User", id: "42", name: "Ada", avatar: "photo", details: { age: 31 } };
const post = { __typename: "Post", id: "43", title: "Notes", author: user };
const bot = { __typename: "Bot", id: "44" };
const rootValue = {
  catalog: ({ filter, page }) => {
    assert.equal(filter.limit, 20);
    assert.equal(page, 2);
    return [user, post, bot];
  },
  search: [[user, null, post], null, [bot]], shared: user, user,
  save: ({ input, labels }) => ({ input, labels }),
  async *changed({ authorID }) {
    assert.equal(authorID, "42");
    yield { changed: post };
  },
};
const variables = {
  Browse: { filter: { authorID: "42" }, verbose: false },
  Save: { input: [1, true], labels: [["tag", null], []] },
  Changes: {},
};
const seen = [];
console.log("namespace hello\n");
for (const [quoted] of source.matchAll(/"(?:query|mutation|subscription|fragment) (?:\\.|[^"\\])*"/g)) {
  const document = parse(JSON.parse(quoted).replaceAll("$$", "$"));
  assert.deepEqual(validate(schema, document), []);
  const op = getOperationAST(document);
  const name = op.name.value;
  const args = { schema, document, rootValue, variableValues: variables[name] };
  const result = op.operation === "subscription"
    ? await (await subscribe(args))[Symbol.asyncIterator]().next().then(event => event.value)
    : executeSync(args);
  assert.equal(result.errors, undefined);
  if (name === "Browse") {
    assert.equal(result.data.rows[0].__typename, "User");
    assert.equal(result.data.search[0][2].__typename, "Post");
    assert.deepEqual(Object.keys(result.data.shared), ["id"]);
  }
  console.log(`pub const ${name.toUpperCase()}: str = ${JSON.stringify(JSON.stringify(result.data))}`);
  seen.push(name);
}
assert.deepEqual(seen.sort(), Object.keys(variables).sort());
JS
) >"$app/responses.blood"

cat >"$app/main.blood" <<'BLOOD'
namespace hello

pub fn main() fails { std.json.Bad } {
    let browse = std.json.decode<hello.graphql.BrowseData>(BROWSE)?
    let .User(user) = browse.rows[0] else { assert false; return }
    assert user.display_name == "Ada" && user.id == "42" && user.kind == "User"
    let .Post(post) = browse.rows[1] else { assert false; return }
    assert post.author.id == "42" && post.title == "Notes"
    let .Bot(bot) = browse.rows[2] else { assert false; return }
    assert bot.id == "44"
    let .Some(row) = browse.search[0] else { assert false; return }
    let .Some(.User(hit)) = row[0] else { assert false; return }
    assert hit.label == "Ada" && hit.manager.is_none()
    assert row[1].is_none() && browse.search[1].is_none()
    let .Some(.Post(note)) = row[2] else { assert false; return }
    assert note.label == "Notes" && note.author.name == "Ada"
    let .Some(shared) = browse.shared else { assert false; return }
    assert shared.id == "42"
    assert browse.me.typename == "User" && browse.me.id == "42"
    assert browse.me.details.encode() == r#"{"age":31}"#
    assert browse.me.avatar.is_none() && browse.me.name.is_none()

    let event = std.json.decode<hello.graphql.ChangesData>(CHANGES)?
    let .Post(changed) = event.event else { assert false; return }
    assert changed.author.id == "42" && changed.author.name == "Ada"
    let unknown = std.json.decode<hello.graphql.ChangesData>(r#"{"event":{"__typename":"Future"}}"#)?
    let .Unknown(kind) = unknown.event else { assert false; return }
    assert kind == "Future"
    for invalid in ["{}", r#"{"__typename":null}"#, r#"{"__typename":"User","__typename":"Post"}"#,
        r#"{"__typename":"Post","title":"Missing author","id":"43"}"#] {
        assert (try std.json.decode<hello.graphql.ChangesDataEvent>(invalid)) is .Err(_)
    }
    let reordered = std.json.decode<hello.graphql.ChangesDataEvent>(r#"{"id":"44","__typename":"Bot"}"#)?
    assert reordered is .Bot(_)
    assert std.json.encode(reordered) == r#"{"__typename":"Bot","id":"44"}"#

    let variables = hello.graphql.BrowseVariables {
        filter: hello.graphql.InputFilter {
            author_id: "42",
            r#and: .Some([hello.graphql.InputFilter { author_id: "43", limit: .Some(0) }]),
            r#not: .Some(hello.graphql.GraphqlBox.new(hello.graphql.InputFilter {
                author_id: "44", role: .Some(.TeamMember),
            })),
        },
        verbose: false,
    }
    let encoded = std.json.encode(variables)
    assert encoded == r#"{"filter":{"authorID":"42","and":[{"authorID":"43","limit":0}],"not":{"authorID":"44","role":"TEAM_MEMBER"}},"verbose":false}"#
    assert std.json.encode(std.json.decode<hello.graphql.BrowseVariables>(encoded)?) == encoded
    let nested = r#"{"authorID":"42","group":{"parent":{"authorID":"43"}}}"#
    let outer = std.json.decode<hello.graphql.InputFilter>(nested)?
    let .Some(group) = outer.group else { assert false; return }
    let .Some(parent) = group.value().parent else { assert false; return }
    assert parent.value().author_id == "43" && std.json.encode(outer) == nested
    assert std.json.encode(hello.graphql.ChangesVariables {}) == "{}"
    let input = hello.graphql.SaveVariables {
        input: std.json.Value.parse("[1,true]")?, labels: [[.Some("tag"), .None], []],
    }
    let saved = std.json.decode<hello.graphql.SaveData>(SAVE)?
    assert std.json.encode(input) == saved.save.encode()
}
BLOOD

reject() {
    printf '%s\n' "$1" >"$operations"
    if generate 2>"$scratch/error"; then
        printf 'accepted invalid operation: %s\n' "$1" >&2
        exit 1
    fi
    grep -Fiq -- "$2" "$scratch/error" || { printf '%s\n' "$(<"$scratch/error")" >&2; exit 1; }
}
reject 'subscription Bad { x: deleted y: deleted }' 'only one'
reject 'query Bad { search { id } }' 'Cannot query field'
reject 'query Bad { search { ... on User { __typename: id } } }' 'Cannot alias'
reject "query Bad(\$x: String!) { user { id @include(if: \$x) } }" 'expecting type'
reject 'query Bad { user { ... on Node { ... on Post { typo } } } }' 'Cannot query field'
reject "subscription Bad(\$key: ID) { changed(authorID: \$key) { id } }" 'expecting type'
reject 'query Bad { tooDeep }' 'List nesting exceeds 4'
for i in {1..129}; do printf 'type Extra%s implements Node { id: ID! }\n' "$i"; done >>"$schema"
reject 'query Bad { shared { id ... on User { name } } }' 'Too many concrete types'

blood=${XDG_DATA_HOME:-"$HOME/.local/share"}/senketsu/blood-0.0.25/blood
if [[ ! -x $blood ]]; then blood=blood; fi
export BLOOD_TOOLCHAIN=local
cd "$scratch"
"$blood" --frozen check examples/hello
"$blood" --frozen lint examples/hello
"$blood" --frozen build hello.main -o "$scratch/caller"
"$scratch/caller"
printf 'GraphQL wire documents executed and their generated Blood types decoded\n'
