# GraphQL recording

Generating a client does **not** enable payload collection. When you need a
local trace with selected values, opt in on the request context:

```blood
let result = ctx.record_graphql { mut active =>
    hello.users.execute_lookup(peer, mut active, mut call, hello.users.LookupVariables { user_id: "42" })?
}?
```

The same scope covers generated `call_*`, `execute_*`, raw `execute`, and
typed or raw subscriptions over both socket profiles. A sensitive parent
stays sensitive. The scope suppresses free-form log text and custom span
details like other protected contexts. It restores the original recording
rule on return or failure, including nested scopes. Keep unrelated logging
and other protocols outside that scope. Reusing a `GraphqlCall` does not
carry a recording policy into the next invocation.

Generate from [service manifests](sources.md) for endpoint sensitivity:

```json
{"type":"graphql","schema":"schema.graphql","path":"/admin","name":"admin","sensitive":true}
```

This endpoint records **no** operation, variable, error count, request or
response payload. The generated client still sends the document and returns
the same data and errors. Direct file generation has no service declaration;
it compiles the field rules and does not infer endpoint sensitivity.

Declare the directive in the SDL consumed by your GraphQL server:

```graphql
directive @sensitive on FIELD_DEFINITION | INPUT_FIELD_DEFINITION | ARGUMENT_DEFINITION

input Search { note: String!, pin: String! @sensitive }
type Item { title: String!, secret: String! @sensitive }
type Query { lookup(token: String! @sensitive, filter: Search!): Item! }
```

For a query returning `hidden: secret`, the request event includes the
operation kind and name, variables with the token and `filter.pin` replaced
by `[REDACTED]`, and any supplied inline literals by selection/argument path.
The response event includes `errorCount` and `data` with `hidden` replaced
by `[REDACTED]` and `title` intact. No source document, comments, defaults,
headers, raw errors or extensions enter the copy. Marked arguments apply to
all variables used inside them, even if another use of that variable is
unmarked. A marked object or list masks the whole value. Named and inline
fragments, aliases, guards, merged selections, recursive inputs, nullable
items and partial responses are handled against the chosen operation.
Interface and implementation marks are combined conservatively; one marked
alternative masks a shared response key. Opaque custom scalar values and
block string literals are masked rather than guessed. Unmarked data,
including operation names and aliases, must be safe to retain.

## Recording inside a service

For an HTTP POST mount, attach `hello.users.recording().policy("users")` to
`Service.recording` on the service with the matching route. Combine its
`endpoints` with the other rules on that service before validation. In its
handler, use the **same generated module** on both sides of the exchange:

```blood
let exchange = hello.users.recording().request(mut ctx, req.body_bytes())
let reply = handle_query(req)
exchange.response(mut ctx, reply.body.as_bytes())
```

The existing gateway or peer binds the rule to the destination template.
An unmatched or sensitive endpoint suppresses content. Ordinary `ctx.log_json`
does not use GraphQL scope or infer an operation. Supply one complete,
uncompressed JSON envelope per direction. This helper does not install a
GraphQL server or add GET, multipart or streaming routes. The subscription
client records the subscribe payload after acknowledgement and matching
`next` or `error` messages. Copies are bounded in the worker and attached
when the callback exits and the worker joins. Control frames, unrelated IDs
and redirected HTTP replies from a different URL are not projected.

## Limits and comparison

The recording parser is **not** an execution validator. Raw documents still
go to the server. Missing or ambiguous selections, unsupported constructs,
cycles, wrong shapes, unknown projected fields, duplicate JSON keys and
malformed JSON yield `[WITHHELD]`, never an unfiltered fallback. Only the
selected fields are projected; missing properties are not validated. The
limits are 64 KiB per copy input, 32 JSON levels, 4,096 document tokens,
48 nested selection/input steps, 16,384 traversal units and 1,024 bytes per
saved event. Exhausting the existing 128-span budget stops recording.
The local journal retains safe details. Structural stdout, OTLP and
`Telemetry.Redacted` still omit them. Application logs and returned errors
outside the scope are the caller's responsibility.

The [tracing guide](https://encore.dev/docs/tracing#redacting-sensitive-data)
promises SDL masking. The [Rust API guide](https://encore.dev/docs/rs/primitives/apis#graphql)
describes endpoint sensitivity. The [v2.0.6 parser](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/queries.rs#L1352-L1377)
and [nightly parser](https://github.com/encoredev/encore/blob/60eb09d2ff79e6b3ffa8f5e5bea8af5480fc3f76/crates/encore_parser/src/queries.rs#L1379-L1385)
both pass the endpoint flag and explicitly leave SDL rules TODO. The
[route test](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/routes.rs#L914-L918)
expects no recording for an unmarked GraphQL endpoint; the
[gateway test](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_gateway/src/edge/tests.rs#L3672-L3723)
checks operation and error metadata suppression on a sensitive endpoint.
Selective copies here implement the documented extension, not an observed
stable Rust field-redaction path. Senketsu does not turn on unredacted
payload collection by default.

Regenerate the two test-only consumers and run the real listener tests:

```sh
bin/senketsu generate graphql --client tests/graphql/recording/client.json tests/graphql/recording/service.json graphql senketsu.graphql_probe sdk/graphql/generated_probe_tests.blood
bin/senketsu generate graphql --client tests/graphql/recording/client.json tests/graphql/recording/service.json admin senketsu.graphql_admin sdk/graphql/generated_admin_tests.blood
blood --frozen test -k 'GraphQL recordings' --all-reaching
```
