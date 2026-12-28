# Compiler-backed resource discovery

`bin/senketsu discover ROOT` analyzes a Blood app **without running it**. It uses the locked compiler's workspace graph, type references and callers to identify bindings and SDK methods, then checks the corresponding source expressions. It emits one infrastructure catalog for `policy check --catalog` and `package plan`. Add `--locations` for package, service, declaration and call-site evidence. The tool requires Bun 1.5.0 and jq, not Docker or provider credentials.

```sh
bin/senketsu setup
bash tests/discovery.sh
```

The test stages the [single package](fixture/) at `examples/library` and the [three-package app](workspace/) at `apps` in one disposable workspace. It runs native Blood tests, compiles catalog consumers, checks policy and split/grouped workload grants, and verifies that moving a declaration and migrations preserves resource identity while renaming the logical database changes it.

## Opt in

Put a strict `senketsu.app.json` in a workspace member or a common directory of members. `ROOT` is that directory, not a service name or entry point. Register the packages in `workspace.blood` as usual. Each service owns a non-overlapping directory subtree. `calls` lists other services it can call. There are two ways to declare a service:

- Include `{"name":"catalog","root":"books"}` in the app's `services` array. Paths are relative to `ROOT`. This also works for [two subdirectories of one package](fixture/senketsu.app.json).
- Put `{"name":"reports","calls":["catalog"]}` in [senketsu.service.json](workspace/views/senketsu.service.json) beside a member's `package.blood`. That member directory is the service root. Omit the app's `services` array if every service has its own file.

Both forms contribute to the same namespace. A duplicate name, overlapping directory or unknown call target fails discovery. Neither a Blood namespace nor a dependency creates a service. `blood --frozen check` checks the whole workspace; `pkg info` selects local members at or below `ROOT` and follows their local dependencies. A local library outside the app does not acquire a service by being imported. Other apps in the workspace are not dependencies merely because they compile together. Use one directory per app.

```blood
fn books() -> senketsu.Database {
    senketsu.Database { name: "books", migrations: "examples/library/catalog/migrations" }
}
```

In a different service, `fn ledger() -> senketsu.Database { senketsu.Database.named("books") }` creates another binding, not another resource. `ledger().read()` requires reader access at the call site. A library can accept the resulting `DatabaseReader` handle. `books().open()` and `books().pool(4)` request writer access; the analyzer does not classify SQL strings. Database names resolve by logical name. A `named` binding alone has no migrations. The explicit SDK by itself does not check whether `named` resolves.

The [shared package](workspace/support/bindings.blood) can both name the database and receive a reader, without owning the database or getting a grant. In [reports](workspace/views/reports.blood), `support.reader_key(support.books().read())?` grants `reports` the read. In `--locations`, the binding's `service` is `null` for shared code and `resource.service` identifies the owning `catalog` service. Qualified calls like `inventory.covers().download(key)?` stay distinct from a local `covers().upload(...)` even in the same function. Passing the whole resource or creating the reader in unowned code is rejected.

For the [three-package app](workspace/), copy the directory to `apps` in a fresh checkout and add `"apps/*"` to `workspace.blood`'s `members`. Run:

```sh
bin/senketsu discover apps --locations
bin/senketsu discover apps > catalog.json
SENKETSU_SOURCES=apps SENKETSU_ENTRY=analytics.main bin/senketsu plan
```

`SENKETSU_SOURCES` enables static discovery during `check` and `build`. It also checks app and service identity, calls, resource ownership, secret scopes and selectors, subscriptions, cron schedules and grants against the compiled catalog during `plan`, `run` (also on rebuild) and `test`. A mismatch prevents the runner from starting infrastructure. Discovery runs the compiler and the SDK's selector parser, not the application. A compiled `plan` still invokes trusted application code. The runner does not apply IAM or automatically rewrite your application. Keep route metadata and application validation in the SDK.

### Reusing a subscription name

The [alerts fixture](subscriptions/) binds `created().subscription("notify")` and `paid().subscription("notify")` to `orders.created` and `orders.paid`. The compiler's resolved **topic**, not the function or consumer service name, determines uniqueness. Repeating `notify` on one topic fails with both source locations. A different service may subscribe using the topic's binding; the subscription's own service must perform the consume operations.

Each subscription resource retains `name: "notify"` and the topic in `detail`. With a repeated name, the corresponding `ResourceUse.name`, policy selector, generated grants, provider keys and `QueueInspector.queue` callback use `orders.created.notify` or `orders.paid.notify`. Only the final period separates the subscription. A name declared on just one topic keeps its original short key. When introducing or removing a namesake, regenerate grants and review [provider address changes](../../deploy/README.md) before rollout. Bare references cannot select a shared name, even when a workload hosts just one receiver.

Run `bash tests/subscriptions.sh` with Docker to check the compiled catalog, source locations, policy, split and grouped plans, queue controls, delivery and replay on PostgreSQL. See [Encore's identity rule](https://encore.dev/docs/errors/ENC0005), [Rust subscriptions](https://encore.dev/docs/rs/primitives/pubsub#subscribing-to-messages) and the [v2.0.6 receive key](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/usage.rs#L1277-L1335). Senketsu keeps direct binding functions and explicit operation-based grants; this is not a general `Topic::named` resolver or automatic handler registration.

## Supported subset

- Use a top-level, zero-argument function with its explicit `senketsu` return type and a single literal constructor. `Database` (including `.named`), `Cache`, `Bucket`, `Secret`, `OptionalSecret`, `Job`, `Topic.new`, `Topic.raw`, `Topic.utf8`, `Topic.protobuf` and `topic().subscription` have direct forms. A topic may end in `.exactly_once()`; its catalog detail records `json`, `raw` or `protobuf` plus `:standard` or `:confirmed`. Keep settings literal. Use workspace-relative paths for migrations.
- [Secret declarations](../../examples/alerts/mail/keys.blood) use a case-sensitive ASCII identifier of up to 63 bytes. Name the enclosing service for private keys. Omit `service` for `.Shared` or `.Global`; each app key must have one declaration. A direct `.resource()` contributes catalog metadata, not a read. `required_in` accepts literal selectors or `senketsu.env` constants on `OptionalSecret` only. A `///` description wins over `description` in discovery. `tags` are up to 32 unique `key:value` pairs; each part is up to 63 lowercase ASCII letters, digits, hyphens or underscores. Keys start with a letter and cannot start with `encore`; values can be empty. Never put sensitive text in metadata.
- Call operations directly on the binding: `covers().download(key)`, not `let b = covers()`. Cache connections and pools are read/write. Cache [scan readers](../../sdk/jobs/REDIS.md#cursor-scans) and database readers grant only `read` for both `read()` and `read_primary()`; the sites distinguish operations, but the catalog does not select a primary-only connection. Separate bucket read, write, list and delete grants; topic publishes and subscription consumption are distinct. The compiled catalog must still validate names and schedules.
- Put test-only helpers in Blood's default test files (`tests.blood`, `*_tests.blood`, `*_spec.blood`). These files and inline `test` items do not add grants. A non-exported operation helper whose only direct callers are tests is also skipped. Other functions are analyzed even when unused; this isn't entry-point reachability analysis. Custom batch layouts are not supported.
- Literal `Catalog.resolve("reports", "catalog")` calls must match the caller and a declared edge. Unowned access, unresolved bindings, indirect lookup, duplicate resources and unsupported operations on recognized bindings produce errors. Simplify complex expressions, interpolation and shadowed names in these functions.
- [Typed config](../../sdk/storage/CONFIG.md) declarations return `senketsu.TypedConfig<Type>` from a top-level function. The type must derive `ConfigType`; discovery reads its compiler-expanded schema, not application files or values. Direct `.open`, `.deployed` and `.access` calls contribute private and shared config reads, including their secret dependencies. Global declarations have no per-service use. See [configured](../../examples/configured).
- This is not a general Blood parser or a proof of access control. It covers direct calls in local workspace packages, not downloaded packages, arbitrary wrappers, general dataflow through aliases, legacy config paths, native drivers, provider handles or untracked APIs. The storefront uses explicit declarations for its pooled, shared and cloud resources. Review actual runtime identities and grants independently.
