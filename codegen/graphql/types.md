# Reading generated GraphQL types

The generator checks the complete operation document against the SDL. Each
named query, mutation or subscription gets a separate `OperationData` type.
Only its own operation and transitively referenced fragments go on the wire.
There is an `OperationVariables` record only when variables are declared.
The schema alone generates no operation types.

## Selections

For example, suppose `Node` has two implementations, `User` and `Post`:

```graphql
subscription Changes($authorID: ID!) {
  event: changed(authorID: $authorID) {
    id
    ... on User { displayName: name }
    ... on Post { title }
  }
}
```

If `changed` returns `Node!`, the `event` field of `ChangesData` has type
`ChangesDataEvent`. Match the result of decoding an event:

```blood
match data.event {
    .User(user) => user.display_name,
    .Post(post) => post.title,
    .Unknown(kind) => kind,
}
```

Both known variants carry `id`. For a selection with subtype-specific
fragments, the generator requests an unconditional `__typename`, even when
the caller only requested an alias of it or made it conditional. The tag
chooses a variant for **each** possible concrete type, including ones with
only common fields. A new, unrecognized typename decodes as `.Unknown(kind)`
without its fields. A missing, duplicate or non-string tag, or a malformed
known variant, fails decoding. An actual GraphQL type named `Unknown` uses
`.UnknownType`.

An interface or union selection that applies uniformly to all possible
types is a record, not an enum. On records, explicitly selected `__typename`
is `typename: str` unless aliased or conditional. Other introspection fields
and aliases of other fields to `__typename` are rejected.

Aliases determine both JSON keys and Blood field names. Repeated selections
merge by response key, including nested selections and fragments. `@include`
and `@skip` can omit a field or fragment, so fields reached only conditionally
use `Option` even when non-null in SDL. An unconditional duplicate preserves
the declared type. The generator doesn't evaluate directive expressions;
the server does. Other executable directives aren't supported.

## Values and variables

`ID` and `String` become `str`, `Boolean` becomes `bool`, `Int` becomes `i32`,
and `Float` becomes `f64`. Custom scalars are `std.json.Value`; the server
defines their meaning. Enums use `Enum`-prefixed types with the original
wire spellings. `Vec` represents each list level, and `Option` represents
nullability independently at each level. For example, `[[String]!]!` becomes
`Vec<Vec<Option<str>>>`.

A non-null variable or input field without a default is required. A nullable
or defaulted one has a single outer `Option` defaulting to `.None`, which
omits the key so the server can apply its default. `.Some(false)`, `.Some(0)`
and `.Some([])` are sent. A nullable list item set to `.None` encodes as
`null`. Use raw variables when a nullable input key itself must be sent as
explicit null.

Input records have an `Input` prefix. Cyclic fields not already behind a
list use `GraphqlBox<T>` to keep their layout finite. For example, with
`input Filter { text: String, not: Filter, and: [Filter!] }`:

```blood
let exclude = hello.graphql.InputFilter { text: .Some("draft") }
let filter = hello.graphql.InputFilter {
    r#not: .Some(hello.graphql.GraphqlBox.new(move exclude)),
    r#and: .Some([hello.graphql.InputFilter { text: .Some("public") }]),
}
```

`box.value()` borrows the inner record. The box adds no wrapping JSON key.
`@oneOf` inputs are rejected. The [generator limits](README.md) apply to
generated variant records too, including their private tag field. A
polymorphic selection supports up to 128 concrete types.

`bash tests/graphql-types.sh` executes generated documents against a local
GraphQL.js schema, then compiles and runs a Blood consumer of those results.
The test checks the type and wire contract, not the network transport.
