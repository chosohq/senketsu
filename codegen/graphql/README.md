# GraphQL service clients

Generate a Blood service client from a local SDL schema and **separate**
caller operations. Run from the checkout; paths resolve from its root.

```sh
bin/senketsu setup
bin/senketsu generate graphql schema.graphql operations.graphql hello.users examples/hello/users.blood
bin/senketsu generate graphql schema.graphql --raw hello.raw examples/hello/raw.blood
```

Arguments: `SCHEMA OPERATIONS NAMESPACE OUTPUT.blood [PATH]`. Pick a distinct
namespace inside the caller's package and a dedicated output file in an
existing directory. The optional last argument is a fixed path such as
`/internal/graphql` (default `/graphql`), never an origin. Generation replaces
the output atomically after validation. The Blood generator calls the existing
locked GraphQL.js validator and type emitter under Bun 1.5.0 (no lifecycle
scripts or auto-install), then compiles the recording schema. Neither Bun nor
GraphQL.js ships with the client. [Recording](recording.md) is opt-in and
never changes the request or the result.

Use [manifest selection](sources.md) for caller-relative files, directories,
globs, arrays or maps by GraphQL API name. For example,
`bin/senketsu generate graphql --client orders/service.json users/service.json graphql hello.users examples/hello/users.blood`.
One invocation targets one API. A string client entry, like `--raw`, produces
just `execute` and `subscribe`. Manifest clients reject a mismatched peer;
direct clients take the caller's choice of peer. In both modes create the
peer through the existing `Catalog` call edge. No gateway, endpoint,
authentication or authorization is generated.

For example, `schema.graphql`:

```graphql
type Query { user(id: ID!): User }
type Subscription { changed(id: ID!): User! }
type User { id: ID!, displayName: String! }
```

`operations.graphql`:

```graphql
query Lookup($userID: ID!) {
  user(id: $userID) { ...UserFields }
}
subscription OnChange($userID: ID!) {
  update: changed(id: $userID) { ...UserFields }
}
fragment UserFields on User { id displayName }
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

## Strict calls and subscriptions

Use `execute_lookup` instead of the compatibility `call_lookup` to return
decoded `LookupData` or raise a structured `senketsu.GraphqlCallError`.
Use `execute<T>` with a `senketsu.GraphqlDocument` for raw queries and
mutations. `T` is the entire `data` value, not the response envelope.

```blood
let call = senketsu.GraphqlCall { timeout_ms: 2000 }
let user = hello.users.execute_lookup(peer, mut ctx, mut call, hello.users.LookupVariables { user_id: "42" })?
let raw = hello.users.execute<std.json.Value>(peer, mut ctx, mut call,
    senketsu.GraphqlDocument { query: "query { user(id:\"42\") { id } }" })?
```

Subscriptions use a scoped callback. Its result becomes the call's result.
For production use the [OpenSSL client profile](../../sdk/routing/README.md#production-https-and-wss)
with `senketsu.ClientStreams`, `std.sys.Clock`, `std.sys.Random` and
`std.tasks.Tasks`. Select the generated `tls_call_` function explicitly.
For an operation `OnChange`:

```blood
let first = hello.users.tls_call_on_change(peer, mut ctx, mut call,
    hello.users.OnChangeVariables { user_id: "42" }) { stream =>
    try stream.message()
}?
let update = first?
```

The first `?` covers opening the session. The callback returns the captured
result of reading one message; `first?` propagates a stream error. `.None`
means completion. For multiple events, use `stream.next()` for an
`Option<Result<T, senketsu.GraphqlCallError>>` or iterate `for item in
stream.items()` and handle each `Result`. A terminal error appears once,
then the stream ends. Both reads and iteration consume the same queue.

For a raw subscription use `hello.users.subscribe_tls<T, R>(peer, mut ctx,
mut call, document) { stream => ... }` with result type `R`. Use
`std.json.Value` for `T` to inspect arbitrary JSON. In a raw document,
`variables` must be a JSON object (default or null means `{}`); optionally
set `operation_name: .Some("Name")` to select one of several operations.
The server, not a runtime SDL parser, validates raw documents.

The opening handshake requires the exact `graphql-transport-ws` subprotocol,
`connection_init`, and `connection_ack` before `subscribe` for ID `"1"`.
One scoped reader handles both WebSocket and protocol pings, filters IDs and
buffers at most 16 decoded events before applying backpressure. Returning
early (the Blood equivalent of dropping the stream) or calling `stream.close()`
wakes blocked senders and readers, sends `complete` on the active connection,
closes the WebSocket and joins the worker before returning from the call.
No reconnect or replay. Server completion is not echoed. Cleanup is best
effort on a broken transport, with a one-second close budget.

`GraphqlCall` holds reusable headers and timeout settings and a fresh
`response` (status and multi-value headers) on each execution, including
HTTP failures and WebSocket upgrades. Only discovered peers carry context
fields. Custom headers cannot override the host, transport controls or
Senketsu metadata. Pass a different `Catalog.client` peer for a local
fixture, not an arbitrary URL as the request path.

For HTTP queries and mutations, `peer.with_redirects()?` enables the
[service client's redirect policy](../../sdk/routing/README.md#service-clients)
for both typed and raw calls. `GraphqlCall.timeout_ms` applies to each hop,
and `response` captures the final response, not intermediate redirects.
Keep the underlying `http.Client` single-hop. Redirects remain off by default
and are never followed on subscription upgrades.

Strict operations treat nonempty GraphQL errors as terminal even with data.
`graphql_errors` preserves ordered objects, paths, locations, extensions and
other fields; `partial_data` preserves the accompanying JSON. Only the first
`extensions.code` determines `code`, case-insensitively (otherwise
`Unknown`). `status` is its HTTP mapping, overridden by a real HTTP error
status; a transport, timeout or decode failure has status zero. An abnormal
WebSocket close also exposes `close_code`. Messages and payloads may contain
private data. `Show` prints only the failure category. Translate errors
explicitly rather than exposing upstream content.

## Limits and trust boundary

HTTP uses the application's `http.Client`; use `senketsu.Https` for production
queries and mutations. `tls_call_*` and `subscribe_tls` use `http.WsClient`
for WebSocket framing over verified OpenSSL TLS, retaining upgrade metadata
and HTTP rejections. These calls require HTTPS origins, ignoring `allow_http`.
Non-global addresses require **both** `ClientTrust.allow_private_ips` and
`GraphqlCall.allow_private_ips`. A failed handshake never retries in cleartext.

**Development compatibility only:** `call_on_change` and `subscribe` still
use `http.Socket` with `std.sys.Host`, `std.tasks.PoolTasks` and `http.DnsLookup`
(or `http.LiteralLookup` for IP literals). They do not inherit `Https`.
The scheme follows the peer (`http` → WS, `https` → WSS); `allow_http` and
`allow_private_ips` are separate, default-off opt-ins. **Blood 0.0.25 TLS and
cryptography are unaudited**; see [deployment limits](../../docs/blood.md).
The default 5-second timeout covers opening through subscribe, not stream
lifetime. The production resolver bounds the caller's wait; the older path
cannot preempt a synchronous resolver. Zero budget fails immediately. Requests and
responses (per WS message) are capped at 1 MiB, upgrade headers at 16 KiB;
raw documents at 64 KiB.

- [Generated types](types.md) include named queries, mutations and subscriptions,
  aliases, named and inline fragments, merged field selections, interfaces,
  unions, enums, lists, custom scalar JSON and recursive input objects.
  The schema is checked independently, including unused types. Operations
  and fragments are validated together against that schema.
- Wire names are preserved; Blood fields and `call_` functions use snake case.
  Enum and input types have `Enum` and `Input` prefixes. Use `r#` to refer to
  a Blood keyword. Names mapped to identifiers must start with a letter and
  be at most 64 characters. Collisions fail generation.
- No executable directives except `@skip` and `@include`, introspection except
  `__typename`, custom scalar codecs or `@oneOf` input variables. This is
  not a GraphQL server or a gateway client.
- Limits: 1 MiB/32,768 tokens of SDL, 64 KiB/4,096 tokens of operations,
  32 operations, four nested list levels, 16 nested object selections, 128
  fields per record or variants per enum, and 1,024 generated record fields
  across the file. Use smaller operation documents and distinct namespaces
  for larger clients.

`bash tests/graphql.sh` checks invalid documents and destinations, stable
regeneration, local schema execution, frozen Blood checks and native calls
against `http.Client.Stub` and owned HTTP, WS and WSS loopback servers.
No external GraphQL service, cloud account or dashboard is required.

Comparison: [Rust clients](https://encore.dev/docs/rs/runtime/clients#graphqlsubscription),
[typed clients](https://encore.dev/docs/typed-clients#graphql-clients),
Encore v2.0.6 [subscription protocol](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/sdk/rs/encore/src/clients/generated/graphql_ws.rs),
[wire tests](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/sdk/rs/encore/tests/clients.rs#L571-L701),
[error handling](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/sdk/rs/encore/src/clients/generated/http.rs#L436-L472)
and [operation model](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_clientgen/src/graphql/model.rs).
