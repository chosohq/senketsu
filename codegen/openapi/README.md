# Private service clients

The native generator has two intentionally different inputs. The four
[checkout commands](../README.md) still validate the strict compatibility
profile and use the legacy ABI. The internal consumer projection accepts
each service's own bundled 3.x document, not a published gateway document
or a route catalog pretending to carry types.

`openapi_gen.consumer_modules(plan, caller, module, specs)` takes a checked
`senketsu.Catalog`, the caller's service name, a Blood namespace and a list of
`openapi_reader.ServiceDocument { service, name, document }`. `name` defaults
to `openapi`; read `document` with `openapi_reader.document(file, bytes)`.
All typed entries of each declared target are selected. Returned
`PrivateModule` values contain `module`, relative `file` and `source`, sorted
by file. No files are written on this path. Supply the entire snapshot in
one call so normalized service and entry collisions are detected before
publishing anything. A failed generation returns `openapi_reader.Invalid`;
the caller retains the previous modules. Filesystem ownership, watching,
build invalidation and client synchronization belong to the daemon.

For example, `orders` calling `catalog` imports
`orders.clients.catalog.openapi` from `clients/catalog/openapi.blood` within
the consumer package. The package uses the existing `senketsu` and `http`
dependencies. Calls are deferred until `send(mut ctx)`:

```blood
let info = senketsu.clients.ResponseInfo.new()
defer info.close()
let client = clients.catalog.openapi.Client.new().header("X-Tenant", "a")
let users = client.list_users().limit(10).tags(["a b", "c"])
    .timeout(2000).response_info(info).send(mut ctx)?
let status = info.status()
let headers = info.headers()
let found = senketsu.clients.unless_not_found(try clients.catalog.openapi.get_user(7).send(mut ctx))?
```

Each metadata binding resets the capture and prevents a late earlier reply
from replacing it. `headers().get_all(name)` retains duplicates; HTTP
trailers are empty. For a scoped `fork`, bind the call before forking and
pass a clone of the caller's context into the worker. [orders.blood](orders.blood)
exercises that ownership pattern, cancellation and error handling.

## Model and wire contract

- The private projection keeps all declared models. Inline objects and
  string enums become named Blood types. Sorted names and independent
  symbol pools keep generated names distinct from reserved words, client
  methods and one another. Wire keys and enum values remain unchanged.
- A bare recursive field uses `senketsu.clients.Boxed<T>`; arrays and maps
  already provide indirection. For a named primitive or container alias
  Blood uses a JSON-transparent record with one `value` field. Optional
  object fields omit absent values. Required nullable fields encode absence
  as `null`. Overlapping `oneOf`/`anyOf`, free-form values and unmergeable
  `allOf` use `std.json.Value`, not guessed variants. This is the Rust
  projection subset, not validation of arbitrary JSON Schema constraints.
- Path parameters come in template order, required query and header
  parameters in declaration order, then the body. Optional values have
  setters. Path-item parameters are overridden by `(name, in)`. Direct
  query arrays repeat; form values use `+` for space and structured values
  use JSON. Cookies are skipped. JSON media wins over raw uploads; raw
  uploads carry the selected media type. Responses use the lowest declared
  `2..`, then `default`, and the same decoder for **all** successful HTTP
  statuses. An event stream is raw bytes, as in the Rust HTTP client.
- The generated default binds the selected app, caller and target. It
  resolves the service through the launcher environment on send, including
  in a native service process with no `SENKETSU_CATALOG` variable. A supplied
  catalog must also authorize the call. `Client.resolve(plan, caller, redirects)`
  performs explicit resolution. No spec server or security scheme becomes an
  address or credential. An explicit local `base_url` to a distinct origin
  gets no automatic trace or request fields; it cannot override an external
  security provider. A service-only test with no discovery data may supply
  an explicit peer for its declared edge.
- Pass a shared `http.Client` layer. `http.Client.Reactor` exposes headers
  before reading the body and honors native task cancellation. A buffering
  transport cannot report headers it hasn't returned. SDK-owned spans end
  at the terminal headers, not after decoding. `senketsu.clients.CallError`
  retains the code, message, status and a sanitized cause for local failures;
  `error()` intentionally drops response metadata.

Senketsu keeps its protected defaults: no automatic redirects unless opted
in with `.Some([])` for the service or explicit permitted destination bases,
at most ten hops, no downgrade or service-prefix escape, no credential,
trace or metadata forwarding on an origin change. No-timeout resets a
call's override to the service safety ceiling (5 seconds per hop), not an
unbounded socket. Responses are limited to 1 MiB, targets to 8,192 bytes
and path parameter inputs to 2,048 bytes; traversal and encoded path
separators remain invalid. Invalid bindings and missing services fail
explicitly rather than generating invalid code or panicking. The reader's
1 MiB and depth limits still apply, as do the projection's expansion and
output bounds.

## Replay

With Blood 0.0.25 on `PATH`, from the checkout root:

```sh
bin/senketsu setup
BLOOD_NO_VERDICT_CACHE=1 blood --frozen run --dev openapicheck.main
BLOOD_NO_VERDICT_CACHE=1 blood --frozen test -k 'openapi_gen.' -k 'proof openapiclient-' --all-reaching
bash tests/codegen.sh
```

The first driver creates a private temporary workspace with the real SDK,
the locked dependencies, the emitted source and a separate `orders`
package. It runs the compiled tests against ephemeral loopback peers and
removes the workspace. No daemon state, launch command, checked-in client
snapshot, public gateway or external service is required.
