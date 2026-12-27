# OpenAPI clients for Blood

Generate a module for one service at a time. Pass a validated `bin/senketsu plan` snapshot and a local OpenAPI document. Neither command contacts a server. Output is Blood source on stdout; use a temporary file before replacing a checked-in module.

```sh
bin/senketsu generate internal codegen/testdata/plan.json book-store codegen/testdata/books.json hello.books
bin/senketsu generate gateway codegen/testdata/plan.json book-store codegen/testdata/books.json hello.public_books
```

Use a distinct namespace under the consuming package and declare dependencies on `senketsu` and `http` as in `examples/hello/package.blood`. For example, inside a handler with a validated `plan` and mutable `ctx`:

```blood
let books = hello.books.Client.resolve(plan, "shop")?
let query = hello.books.Query_get_book { details: true, tag: .Some("a & b") }
let book = books.get_book(mut ctx, "fiction", 42, query)?
```

Generation requires an exact method and path entry in `SERVICE`'s catalog routes for every operation. Specifying an operation does not publish it. `internal` emits all operations; `gateway` emits only operations marked `public: true`, and only models used by their signatures. Undocumented routes such as `/passthrough` don't get methods. No wildcard matching, rewrites, or inferred exposure. Regenerate after changing routes or schemas.

Both clients require a declared caller → service edge. Resolve once under `std.sys.Env`; calls need `http.Client` and `std.sys.Clock`, and fail with `senketsu.CallError`. `internal` uses `Catalog.resolve` (`SENKETSU_SERVICE_BOOK_STORE` here) and forwards request fields. `gateway` is for the **local profile only** and uses `Catalog.client` with the operator-set `SENKETSU_GATEWAY` origin. It forwards trace context but not request fields. No operation accepts a URL or reads a server address from OpenAPI. Don't take origins or caller identities from request input. Use a non-redirecting transport. See [runtime](../docs/runtime.md) for limits and [the loopback example](testdata/main.blood) for local transport wiring.

## Supported subset

- One JSON object per file (≤1 MiB, depth ≤32, unique keys). OpenAPI `3.0.x` or `3.1.x` with `info.title`, `info.version`, `paths`, and optional `components.schemas`. No external files, YAML, `servers`, or security-scheme generation.
- GET without a body; POST, PUT, PATCH and DELETE with a required `application/json` body. Exactly one documented 200–203 JSON response. `Client.call` decodes successful 2xx responses into that type; non-2xx returns `CallError.Status`, not a typed error body. No stream or empty response support.
- Unique `operationId`, parameter and field names: ASCII identifiers starting with a letter, up to 63 characters, excluding reserved words. Operation IDs cannot be `resolve`, `copy` or `clone`. Model names start with an uppercase letter; generated `Client` and `Query_…` names are reserved.
- Literal unreserved path segments and whole `{name}` segments. Path and operation parameters may be combined without overrides. At most 16 required path arguments, in URL order. Query parameters form `Query_<operationId>` with optional fields defaulting to `.None`. Parameters are strings, booleans, or integers. String path values must be nonempty, at most 2,048 bytes, and not dot segments or contain slashes, backslashes or ASCII controls. Path segments and query values are percent-encoded; the rendered target is limited to 8,192 bytes.
- JSON values: strings, booleans, integers (`i64`, or `i32` for `int32`), numbers (`f64`, or `f32` for `float`), arrays, and literal `{"$ref":"#/components/schemas/Name"}` references to nonrecursive object models. Models have 1–128 properties; optional properties use `Option<T>` and omit `.None` on write. No inline objects, polymorphism, custom codecs or general JSON Schema validation.

`bash tests/codegen.sh` checks deterministic snapshots, invalid documents, compiler checks, unit tests and real calls to separate loopback listeners. It needs Bash, jq, Clang, OpenSSL development headers and `bin/senketsu setup`; no Docker or cloud account.
