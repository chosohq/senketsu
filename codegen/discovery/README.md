# Compiler-backed resource discovery

`bin/senketsu discover ROOT` analyzes a Blood app **without running it**. It uses the locked compiler's workspace graph, type references and callers to identify bindings and SDK methods, then checks the corresponding source expressions. It emits one infrastructure catalog for `policy check --catalog` and `package plan`. Add `--locations` for package, service, declaration and call-site evidence. The tool requires Bun 1.5.0 and jq, not Docker or provider credentials.

```sh
bin/senketsu setup
bash tests/discovery.sh
bash tests/named.sh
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

`SENKETSU_SOURCES` enables static discovery during `check` and `build`. Discovery runs the compiler and the SDK selector parser, not the app.

`discover` emits a versioned `source` record with the local root and operation evidence. `discover ROOT --check CATALOG` checks the app, calls, declarations, options, owners and grants against a fresh analysis, then emits the checked catalog with PostgreSQL reader routing. The locations form additionally identifies the packages, binding symbols, source lines and individual operations. File names, line numbers and migration directories are not resource IDs.

The runner checks a source-backed catalog during `plan`, `run` (also on rebuild) and `test`, before starting infrastructure. `policy check`, `package plan`, `package permissions` and `package build` recheck their private input copy before projection. Keep the workspace present. Removing a use requires regenerating the catalog. An ordinary explicit catalog without `source` is still an offline input; **set `SENKETSU_SOURCES=ROOT` at the trusted build boundary** to require agreement even for a hand-written catalog or one stripped of metadata. This is consistency checking, not a signature. Only discovery is static: a compiled `plan` invokes trusted application code.

## Named resources

Declare a resource once. Use a separate zero-argument binding for each reference. Blood's `ResourceBindings` effect supplies the declaring service's validated options without requiring that service to be running. Use `Catalog.bindings(service)` locally, or `Workload.bindings(catalog, service)` for a checked, hosted service. Build the graph once at the boundary where the service is selected:

```blood
fn covers() -> senketsu.Bucket needs { senketsu.ResourceBindings } fails { senketsu.InvalidPlan } {
    senketsu.Bucket.named("book-covers")?
}

fn report(catalog: senketsu.Catalog) -> Vec<u8>
    needs { std.sys.Fs, std.sys.Env } fails { senketsu.InvalidPlan, senketsu.BucketError } {
    let graph = catalog.bindings("reports")?
    provide { senketsu.ResourceBindings.ForService(move graph) } {
        covers()?.download("poster")?
    }
}
```

| Declaration | Named reference | Operation and grant |
| --- | --- | --- |
| `Database { name: "books", migrations: "apps/books/migrations" }` | `Database.named("books")` (unchanged, no effect) | `read`/`read_primary` request a separate reader. `open`/`pool` request a writer. |
| `ClickHouse { name: "books", port: 8123 }` | `ClickHouse.named("books")?` | `query<T>` is read-only (`readonly=2`); `prepare`, when present in the SDK, also grants read. `exec` writes. Only the declaration configures migrations and the loopback port. |
| `Bucket { name: "book-covers", versioned: true }` | `Bucket.named("book-covers")?` | Read, write, list and delete remain separate. Versioning, retention, storage class and an optional HTTPS public base URL come from the declaration. |
| `Cache { name: "sessions" }` | `Cache.named("sessions")?` | `read` and `read_primary` return a linear `CacheRead`; close it after use. `connect` and `pool` grant both read and write. |
| `Topic.new<Event>("books.added")` | `Topic.named<Event>("books.added")?` | Direct publication grants publish; creating a subscription is **not** a publish grant. |
| `OrderedTopic.utf8("books.updated").exactly_once()` | `OrderedTopic.named_utf8("books.updated")?` | `publish(mut db, data, key)` requires a nonempty key. Every `publish_batch` item requires a key. The delivery mode comes from the declaration. |

Both topic types pair `new`, `raw`, `utf8` and `protobuf` with `named`, `named_raw`, `named_utf8` and `named_protobuf`. Match the same native payload type, codec and ordering. The ordinary type retains its legacy `publish_ordered` operation. Use `topic()?.subscription("notify")` on a fallible binding and perform the subscription's operations in its own service.

The [three-package example](named/) uses identical PostgreSQL and ClickHouse names, a shared reference library, a versioned bucket, separate Redis writer and reader, and two `notify` queues. [Its test](../../tests/named.sh) uses real local Docker services and the packaged workload JSON. It also checks moving a declaration between services, duplicate and wrong-kind references, stale grants, unauthorised provider actions and failure recovery.

### Grant and naming boundaries

Names match **exactly** by kind. Duplicate checks treat `-` and `_` alike. PostgreSQL retains underscore identifiers, cache and bucket use slugs, topics also admit interior dots and ClickHouse permits either separator internally. Discovery rejects reserved database prefixes. A reference takes only a literal and never creates a resource, owner or permission. Qualified Blood package paths and same-namespace function calls must be actual compiler targets; imported permission-bearing handles grant at the acquisition site, not in the helper. Raw aliases, method values, configuration chains, computed names and operations in unowned libraries fail.

The split runtime projection includes only each hosted service's used resources. Consuming a subscription includes the corresponding topic's metadata to decode messages, not a publish grant. A Redis `read` uses `SENKETSU_CACHE__READ_NAME`, including without a writer URL, falling back to the primary **only when absent**. `read_primary` uses `SENKETSU_CACHE_NAME`. Supply a restricted login at that endpoint for a read-only service. PostgreSQL `read` and `read_primary` use `SENKETSU_DB__READ_NAME` and `SENKETSU_DB__PRIMARY_NAME`. Never substitute a writer login. Optional provider bucket operations require the matching source method and provider mapping. Operations without a known bridge equivalent do not imply a provider grant.

See Encore's [PostgreSQL](https://encore.dev/docs/rs/primitives/databases#using-another-services-database), [ClickHouse](https://encore.dev/docs/rs/primitives/clickhouse#declaring-a-database), [bucket](https://encore.dev/docs/rs/primitives/object-storage#using-a-bucket-from-another-service), [Redis](https://encore.dev/docs/rs/primitives/redis#using-a-database-from-another-service) and [topic](https://encore.dev/docs/rs/primitives/pubsub#using-a-topic-from-another-service) references and the [v2.0.6 parser](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/rs/resources/named.rs). This is a Blood workspace implementation, not cross-language schema checking, a general Rust permission-trait system or managed provisioning. Senketsu deliberately requests only read for its read-only ClickHouse query, unlike the [Rust direct writer mapping](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/rs/uses.rs#L152-L163). Provision a secured ClickHouse endpoint or proxy separately. Restrict database roles, Redis ACLs, broker identities and filesystem permissions independently. A graph is not a sandbox for arbitrary code in the same process.

### Reusing a subscription name

The [alerts fixture](subscriptions/) binds `created().subscription("notify")` and `paid().subscription("notify")` to `orders.created` and `orders.paid`. The compiler's resolved **topic**, not the function or consumer service name, determines uniqueness. Repeating `notify` on one topic fails with both source locations. A different service may subscribe using the topic's binding; the subscription's own service must perform the consume operations.

Each subscription resource retains `name: "notify"` and the topic in `detail`. With a repeated name, the corresponding `ResourceUse.name`, policy selector, generated grants, provider keys and `QueueInspector.queue` callback use `orders.created.notify` or `orders.paid.notify`. Only the final period separates the subscription. A name declared on just one topic keeps its original short key. When introducing or removing a namesake, regenerate grants and review [provider address changes](../../deploy/README.md) before rollout. Bare references cannot select a shared name, even when a workload hosts just one receiver.

Run `bash tests/subscriptions.sh` with Docker to check the compiled catalog, source locations, policy, split and grouped plans, queue controls, delivery and replay on PostgreSQL. See [Encore's identity rule](https://encore.dev/docs/errors/ENC0005), [Rust subscriptions](https://encore.dev/docs/rs/primitives/pubsub#subscribing-to-messages) and the [v2.0.6 receive key](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/usage.rs#L1277-L1335). Handler registration remains explicit.

## Supported subset

- Use a top-level, zero-argument function with its explicit `senketsu` return type and a single literal constructor. In addition to the table above, `Secret`, `OptionalSecret`, `Job` and `topic().subscription` have direct forms. A topic's catalog detail records `json`, `raw` or `protobuf` plus `:standard` or `:confirmed` and `:ordered` for ordered topics. Keep settings literal. Use workspace-relative paths for migrations.
- Call operations directly on the binding: `covers()?.download(key)`, not `let b = covers()?`. The compiled catalog must still validate names and schedules.
- [Secret declarations](../../examples/alerts/mail/keys.blood) use a case-sensitive ASCII identifier of up to 63 bytes. Name the enclosing service for private keys. Omit `service` for `.Shared` or `.Global`; each app key must have one declaration. A direct `.resource()` contributes catalog metadata, not a read. `required_in` accepts literal selectors or `senketsu.env` constants on `OptionalSecret` only. A `///` description wins over `description` in discovery. `tags` are up to 32 unique `key:value` pairs; each part is up to 63 lowercase ASCII letters, digits, hyphens or underscores. Keys start with a letter and cannot start with `encore`; values can be empty. Never put sensitive text in metadata.
- Put test-only helpers in Blood's default test files (`tests.blood`, `*_tests.blood`, `*_spec.blood`). These files and inline `test` items do not add grants. A non-exported operation helper whose only direct callers are tests is also skipped. Other functions are analyzed even when unused; this isn't entry-point reachability analysis. Custom batch layouts are not supported.
- Literal `Catalog.resolve("reports", "catalog")` calls must match the caller and a declared edge. Unowned access, unresolved bindings, indirect lookup, duplicate resources and unsupported operations on recognized bindings produce errors. Simplify complex expressions, interpolation and shadowed names in these functions.
- This is not a general Blood parser or a proof of access control. It covers direct calls in local workspace packages, not downloaded packages, arbitrary wrappers, general dataflow through aliases, config paths, native drivers, provider handles or untracked APIs. The storefront uses explicit declarations for its pooled, shared and cloud resources. Review actual runtime identities and grants independently.
