# Compiler-backed resource discovery

`bin/senketsu discover ROOT` analyzes one Blood package **without running the app**. It uses the locked compiler's type and caller information to identify bindings and SDK methods, then checks the corresponding source expressions. It emits an infrastructure catalog for `policy check --catalog` and `package plan`. Add `--locations` for declaration and call-site evidence. The tool requires Bun 1.5.0 and jq, not Docker or provider credentials.

```sh
bin/senketsu setup
bash tests/discovery.sh
```

The test stages the [example](fixture/) as `examples/library` in a disposable workspace. It discovers a `books` database, a second source binding in `reports` and one `covers` bucket. Moving the declaring file leaves the inferred model unchanged. It also compiles a consumer, checks the resulting policy and workload grants, and rejects a changed permission in the compiled catalog.

## Opt in

Create a strict `senketsu.app.json` at the root of a workspace member. Each service owns an existing, non-overlapping directory relative to that package. Set `calls` to the other services it can call. See the [manifest](fixture/senketsu.app.json). Keep `package.blood` and unowned helpers outside service directories.

```blood
fn books() -> senketsu.Database {
    senketsu.Database { name: "books", migrations: "examples/library/catalog/migrations" }
}
```

In a different service, `fn ledger() -> senketsu.Database { senketsu.Database.named("books") }` creates another binding, not another resource. `ledger().read()` requires reader access at the call site. A library can accept the resulting `DatabaseReader` handle. `books().open()` and `books().pool(4)` request writer access; the analyzer does not classify SQL strings. Database names resolve by logical name. A `named` binding alone has no migrations. The explicit SDK by itself does not check whether `named` resolves.

For your own member, replace the directory and entry below:

```sh
bin/senketsu discover examples/library --locations
bin/senketsu discover examples/library > catalog.json
bin/senketsu policy check policy.json --catalog catalog.json
SENKETSU_SOURCES=examples/library SENKETSU_ENTRY=library.main bin/senketsu plan
```

`SENKETSU_SOURCES` checks app and service identity, service calls, resource ownership, subscriptions, cron schedules and grants against the compiled catalog during `plan`, `run` (also on rebuild) and `test`. A mismatch prevents the runner from starting infrastructure. Only `discover` is static: a compiled `plan` still invokes trusted application code. The runner does not apply IAM or automatically rewrite your application. Keep route metadata and application validation in the SDK.

## Supported subset

- Use a top-level, zero-argument function with its explicit `senketsu` return type and a single literal constructor. `Database` (including `.named`), `Cache`, `Bucket`, private `Secret`, `Job`, `Topic.new`, `Topic.raw`, `Topic.utf8` and `topic().subscription` have direct forms. A topic may end in `.exactly_once()`; its catalog detail records `json` or `raw` plus `:standard` or `:confirmed`. Keep settings literal. Use workspace-relative paths for migrations.
- Call operations directly on the binding: `covers().download(key)`, not `let b = covers()`. Cache connections are read/write. Separate bucket read, write, list and delete grants; topic publishes and subscription consumption are distinct. Tests do not add grants. The compiled catalog must still validate names and schedules.
- Literal `Catalog.resolve("reports", "catalog")` calls must match the caller and a declared edge. Unowned access, unresolved bindings, indirect lookup, duplicate resources and unsupported operations on recognized bindings produce errors. Simplify complex expressions, interpolation and shadowed names in these functions.
- This is not a general Blood parser or a proof of access control. It covers a restricted syntax within the selected package. It does not infer general dataflow through aliases, other packages, arbitrary wrappers, config paths, native drivers, provider handles or untracked APIs. The storefront uses explicit declarations for its pooled, shared and cloud resources. Review actual runtime identities and grants independently.
