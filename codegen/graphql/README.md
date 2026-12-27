# GraphQL service clients

Generate a Blood client from a local SDL schema and a **separate** caller
operation document. Run from the checkout; paths resolve from its root.

```sh
bin/senketsu setup
bin/senketsu generate graphql schema.graphql operations.graphql hello.users examples/hello/users.blood
```

Arguments: `SCHEMA OPERATIONS NAMESPACE OUTPUT.blood [PATH]`. Pick a distinct
namespace inside the caller's package and a dedicated output file in an
existing directory. The optional last argument is a fixed path such as
`/internal/graphql` (default `/graphql`), never an origin. Generation replaces
the output atomically after validation. It uses Bun 1.5.0 to install the locked
GraphQL.js parser with lifecycle scripts disabled, then runs the generator
without auto-install. Neither Bun nor GraphQL.js ships with the client.

For example, `schema.graphql`:

```graphql
type Query { user(id: ID!): User }
type User { id: ID!, displayName: String! }
```

`operations.graphql`:

```graphql
query Lookup($userID: ID!) {
  user(id: $userID) { id displayName }
}
```

The generated call uses the existing SDK transport, context and discovery.
For a caller with a declared `api` → `users` edge, in a scope providing
`std.sys.Env`, `http.Client` and `std.sys.Clock`:

```blood
let peer = plan.resolve("api", "users")?
let result = hello.users.call_lookup(peer, mut ctx, hello.users.LookupVariables { user_id: "42" })?
```

Inspect both `result.errors` and `result.data`: a successful HTTP response
can carry partial data and GraphQL errors together. Error messages, paths,
locations and raw JSON extensions are available; don't log them as trusted
text. Transport failures, non-2xx statuses, invalid JSON or unusable envelopes
fail with `senketsu.CallError`. The client POSTs only the named operation and
its referenced fragments, with a separate variables object. Pass values in
variables, not literals: operation literals are embedded in the generated source.

## Supported subset

- Named queries and mutations, aliases, named and inline fragments, merged
  field selections, concrete objects, enums, lists and acyclic input objects.
  The schema is checked independently, including unused types. Operations
  and fragments are validated together against that schema.
- `ID`/`String` → `str`, `Int` → `i32`, `Float` → `f64`, `Boolean` → `bool`.
  Nullable results and list items use `Option`; lists use `Vec`. Optional or
  defaulted input fields and variables use `Option`, where `.None` omits
  the key rather than sending explicit null. An operation without variables
  takes only the peer and context.
- Wire names are preserved; Blood fields and `call_` functions use snake case.
  Enum and input types have `Enum` and `Input` prefixes. Use `r#` to refer to
  a Blood keyword. Names mapped to identifiers must start with a letter and
  be at most 64 characters. Collisions fail generation.
- No subscriptions, executable directives, introspection, abstract result
  types, custom scalar codecs, recursive or `@oneOf` input variables, or
  automatic gateway exposure. This is not a GraphQL server or a gateway client.
- Limits: 1 MiB/32,768 tokens of SDL, 64 KiB/4,096 tokens of operations,
  32 operations, four nested list levels, 16 nested object selections, 128
  fields per record or variants per enum, and 1,024 generated record fields
  across the file. Use smaller operation documents and distinct namespaces
  for larger clients.

`bash tests/graphql.sh` checks invalid documents and destinations, stable
regeneration and a frozen Blood check, lint, native build and run against
`http.Client.Stub`. No service, cloud account or dashboard is required.
