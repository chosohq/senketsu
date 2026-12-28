# OpenAPI clients for Blood

Generate a module for one service at a time. Pass a validated `bin/senketsu plan` JSON snapshot and a local OpenAPI document in JSON or YAML. Run `bin/senketsu setup` first to fetch the locked Blood dependencies. The [native generator](openapi/generate/main.blood) runs offline. It validates the entire input before writing stdout; use a temporary file before replacing a checked-in module. Warnings and errors go to stderr. Exit codes are 2 for usage, 1 for failed route inspection and 5 for invalid generation input.

```sh
bin/senketsu generate internal codegen/testdata/plan.json book-store codegen/testdata/books.json hello.books
bin/senketsu generate gateway codegen/testdata/plan.json book-store codegen/testdata/books.yaml hello.public_books
```

Use a distinct namespace under the consuming package and declare dependencies on `senketsu` and `http` as in `examples/hello/package.blood`. For example, inside a handler with a validated `plan` and mutable `ctx`:

```blood
let books = hello.books.Client.resolve(plan, "shop")?
let query = hello.books.Query_get_book { details: true, tag: .Some("a & b") }
let book = books.get_book(mut ctx, "fiction", 42, query)?
```

Generation requires an exact method and service path entry in `SERVICE`'s catalog routes for every operation. Specifying an operation does not publish it. `internal` emits all operations at their service paths. `gateway` emits only complete public mappings and the models used by their signatures. Undocumented routes such as `/passthrough` don't get methods. Regenerate after changing routes or schemas.

For [named gateways](../sdk/routing/README.md#named-gateways), select the same name as the listener. Omit `--gateway` only if the catalog has one gateway, or for a legacy catalog without `gateways` that uses method-specific `public: true`. A named path publishes all methods, independent of the legacy flags. Point `SENKETSU_GATEWAY` at the selected listener.

```sh
bin/senketsu generate routes plan.json --gateway api
bin/senketsu generate gateway plan.json catalog openapi.yaml shop.catalog --gateway api
```

`routes` writes local inspection JSON, **not a public document**. It includes service names, original methods and paths, `public_path` (empty if not generated), `omitted` and unmatched gateway rules. A hidden route has no public path and `omitted: false`. A partial mapping such as `/books/me` for `/books/{id}`, or `/import/{tenant}` rewritten to `/books` without `tenant`, still forwards but lacks a complete inverse. The client generator warns on stderr and leaves that method out. Unknown services, conflicting claims and unbound rewrite captures fail without source output. An unmatched destination on a service with declared routes warns without blocking forwarding.

The [Blood projection](../sdk/routing/exposure.blood) reverses a full mapping using the operation's own parameter names. Function arguments stay in service path order, even when the public URL swaps them. If several mappings suffice, the first complete candidate in public template sort order wins. Senketsu conservatively omits a candidate overlapping a higher-priority different service or rewrite, rather than generating calls that can land on a different target. See [the Rust guide](https://encore.dev/docs/rs/primitives/apis#generated-gateway-clients), [ENC0068](https://encore.dev/docs/errors/ENC0068) and [v2.0.6 inversion](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/expose.rs#L389-L442).

Both clients require a declared caller → service edge. Resolve once under `std.sys.Env`; calls need `http.Client` and `std.sys.Clock`, and fail with `senketsu.CallError`. `internal` uses `Catalog.resolve` (`SENKETSU_SERVICE_BOOK_STORE` here) and forwards request fields. `gateway` is for the **local profile only** and uses `Catalog.client` with the operator-set `SENKETSU_GATEWAY` origin. It forwards trace context but not request fields. No operation accepts a URL or reads a server address from OpenAPI. Don't take origins or caller identities from request input. Use a non-redirecting transport. See [runtime](../docs/runtime.md) for limits and [the loopback example](testdata/main.blood) for local transport wiring.

Both default to one hop. `hello.books.Client.resolve(plan, "shop", .Some([]))?` enables [bounded redirects](../sdk/routing/README.md#service-clients) within the service prefix. A nonempty list explicitly authorizes external destinations to receive the request **body**, not service metadata. For generated GraphQL HTTP calls pass a `senketsu.Client` configured with `with_redirects` instead. This does not affect gRPC or WebSocket handshakes.

## Input formats

The plan is always JSON. As in [Encore Rust's OpenAPI docs](https://encore.dev/docs/rs/primitives/apis#openapi-3x) and [v2.0.6 parser](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/apispec/openapi.rs#L49-L90), a spec path ending in lowercase `.json` selects JSON. All other names, including `.yaml` and `.yml`, select YAML. There is no retry with a different parser. Both feed the same validator and generator; an invalid operation fails the whole command, even if it is internal and the requested client is for a gateway.

- Each file must be one local document (object root, at most 1 MiB, depth 32). Duplicate keys are errors, not overrides.
- The [Blood YAML reader](../sdk/internal/openapi/yaml.blood) uses [YAML 1.2 Core](https://github.com/anomalyco/blood/tree/v0.0.25/pkg/yaml). Use UTF-8, string keys and finite numbers. Plain decimal status keys `100`–`599` also work; `200` and `"200"` in the same map collide. Quote string values that look like numbers, booleans or null (for example `version: "1.0"`). Quote references such as `$ref: '#/components/schemas/Book'` because `#` starts a comment.
- For bounded, unambiguous conversion, the reader rejects anchors, aliases, explicit tags, merge keys and collection keys. It limits the parsed document to 131,072 nodes, decoded scalar storage to 1 MiB and normalized JSON to 4 MiB. It never loads referenced files or URLs.

## Supported subset

These are compatibility constraints of the four checkout commands, **not**
general OpenAPI validity rules. As in [Encore's storage decision](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/docs/adr/0001-native-api-spec-storage.md),
the [internal reader](../sdk/internal/openapi/document.blood) keeps the service
document separately from the catalog and the derived types. It retains the
source, file name and compact JSON with sorted object keys and ordered arrays.
Syntax diagnostics use line and column; schema diagnostics use escaped JSON
pointers into either format. Input follows local links to regular files, not
URLs. The [strict validator](../sdk/internal/openapi/compatibility.blood)
and [typed emitter](../sdk/internal/openapi/client.blood) do not edit the
document, publish a spec, watch files or discover consumers. A gateway module
is a Senketsu local compatibility feature, not an Encore Rust frontend target.

- OpenAPI `3.0.x` or `3.1.x` with `info.title`, `info.version`, `paths`, and optional `components.schemas`. No external files, `servers` or security-scheme generation.
- GET without a body; POST, PUT, PATCH and DELETE with a required `application/json` body. Exactly one documented 200–203 JSON response. `Client.call` decodes successful 2xx responses into that type; non-2xx returns `CallError.Status`, not a typed error body. No stream or empty response support.
- Unique `operationId`, parameter and field names: ASCII identifiers starting with a letter, up to 63 characters, excluding reserved words. Operation IDs cannot be `resolve`, `copy` or `clone`. Model names start with an uppercase letter; generated `Client` and `Query_…` names are reserved.
- Literal unreserved path segments and whole `{name}` segments. Path and operation parameters may be combined without overrides. At most 16 required path arguments, in URL order. Query parameters form `Query_<operationId>` with optional fields defaulting to `.None`. Parameters are strings, booleans, or integers. String path values must be nonempty, at most 2,048 bytes, and not dot segments or contain slashes, backslashes or ASCII controls. Path segments and query values are percent-encoded; the rendered target is limited to 8,192 bytes.
- JSON values: strings, booleans, integers (`i64`, or `i32` for `int32`), numbers (`f64`, or `f32` for `float`), arrays, and literal `{"$ref":"#/components/schemas/Name"}` references to nonrecursive object models. Models have 1–128 properties; optional properties use `Option<T>` and omit `.None` on write. No inline objects, polymorphism, custom codecs or general JSON Schema validation.

## Recording policy for a service

Use the same validated plan and spec to generate a **server-side** module. Generating an `internal` or `gateway` client validates annotations but does not install a policy, change the wire types or publish any routes.

```sh
bin/senketsu generate recording codegen/testdata/plan.json book-store codegen/testdata/books.yaml hello.recording
```

Attach the generated policy to the matching `senketsu.Service` before `senketsu.configure` or `plan.validate()` (see the [loopback fixture](testdata/recording.blood)). Propagate generation, decoding and validation errors; never substitute an unprotected service on failure.

```blood
let books = senketsu.Service {
    name: "book-store", routes: move routes,
    recording: .Some(hello.recording.policy()?),
}
```

- Write `x-encore: { sensitive: true }` on a document, path item or operation to withhold endpoint payloads. The nearest explicit boolean wins, including `false`; the default is false. `x-encore: {}` inherits, as in the [v2.0.6 annotation tests](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_api_annotations/src/lib.rs#L131-L164). Unknown extension keys, misplaced blocks and non-booleans fail generation, even for hidden operations and unused schemas. See [ENC0044](https://encore.dev/docs/errors/ENC0044).
- On a JSON schema the same mark masks that node in an [explicit log copy](../sdk/export/README.md#openapi-recording). Every use of a repeated reference and every array item gets its own matching path. A marked object or array is masked whole. A false mark on a reference does not unmark the referenced schema. `format: password` on strings and scalar `writeOnly` are not marks. Review **every** unmarked field before logging.
- Path/query parameter and schema marks are accepted. Recording mode also accepts scalar header parameters and response headers (up to 32 per response, ASCII letters, digits, `_` and `-`, 1–63 characters); typed clients still reject headers. Senketsu omits **all** raw headers, parameter values and query strings from framework telemetry; it never emits an unmarked subset.
- Recording includes private operations but does not alter visibility. It requires the client subset's JSON signatures and acyclic model graph. At most 128 operations, 128 KiB compact policy, 256 projected nodes per direction including the root, depth 16 and 256 bytes per projected path. Excess expansion fails rather than dropping later marks. Responses with distinct documented JSON body schemas get **no** response projection; missing bodies have no shape.

`bash tests/codegen.sh` compares [JSON](testdata/books.json) and [YAML](testdata/books.yaml) against the same internal and gateway snapshots, rejects invalid documents, checks and tests generated code and makes real calls to client and policy-bound loopback listeners. It needs Bash, jq, Clang, OpenSSL development headers and `bin/senketsu setup`; no Docker or cloud account.
