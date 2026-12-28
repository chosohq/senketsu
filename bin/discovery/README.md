# Native application discovery

This is the compiler-backed path for a Blood app using `senketsu.pubsub`
or [`senketsu.cron`](../../examples/cron/README.md).
It does not invoke the app, provision a database, connect to a broker, create
an HTTP route or replace the existing discovery commands for other resources.
The application needs the canonical SDK and a checked workspace.

Run `.senketsu/bin/senketsu discover examples/cron --locations` to inspect
the three job constants in the HTTP example. Each `cron` resource includes
its checked declaration: service, original service-relative path, schedule,
position, optional doc, title and `runIn`, domain and tags. The constructor
must be a direct module-level `senketsu.cron.Job.new` constant initializer
with literal arguments. The compiler identifies callers; a matching string
or a function with a similar name isn't a declaration. Jobs add no usage
grant, subscription or synthetic handler.

Run from the checkout root with the pinned Blood 0.0.25 compiler. For the
signup application (supplied with the Pub/Sub runtime):

```text
blood --frozen build --dev discovery.main -o /tmp/discover
/tmp/discover blood examples/signups --locations > /tmp/signups.json
/tmp/discover blood examples/signups --check /tmp/signups.json
/tmp/discover blood --verify-source /tmp/signups.json
```

From a native tool in the same workspace, add `Dep { name: "discovery" }`.
`discovery.discover(compiler, root, locations, catalog)` takes an optional
**JSON string**, not a path. `discovery.verify_source(compiler, catalog)`
reads the source root from the required provenance and performs a new
comparison. Both return JSON text, need `std.sys.Fs`, `std.sys.Env` and
`std.sys.Process`, and fail with `discovery.Error` (`message`).

`senketsu.app.json` identifies the app and the service roots. A package can
alternatively supply its own `senketsu.service.json`. Source attribution uses
the nearest unambiguous declared service, never the importer's package name.
Keep the topic and subscription in zero-argument bindings with literal names
and explicit `senketsu.pubsub.Topic<Event>` / `Subscription<Event>` return
types. Call `topic().publish(event)` or `topic().publish_with(event, attrs)`
directly. The subscription constructor takes `topic()` and the channel name.
Pass the service literal, subscription binding and named, typed callback to
`senketsu.pubsub.run` in the package entrypoint. The callback must belong to
the consuming service.

The output is a single catalog:

- `resources` and `uses` use the existing topic and subscription shapes.
  A real publication grants publish; declaring the subscription grants its
  service consume. Registration, journal inspection and tests add no grants.
  For a repeated channel name the grant uses the resolved `topic.channel`.
- `source.registrations` binds each topic/channel pair to its service,
  subscription symbol, handler, entry and payload type. Deadlines, retention
  and backoff are **milliseconds**. No concurrency override or payload capture
  schema is inferred. `--locations` adds `packages`, `components`, `bindings`,
  `sites` and `starts`. Lines and byte columns are one-based.
- `--check` and `--verify-source` validate exactly the selected projection,
  including grants, source root, registrations and any location evidence.
  They reject duplicate JSON fields and emit only the fresh result on success.
  At launch use the trusted checkout and set `SENKETSU_ROOT` (absolute),
  `SENKETSU_SOURCES` (checkout-relative) and `SENKETSU_ENTRY` for the selected
  app. Do not use an inherited `SENKETSU_CATALOG` to select an app. The
  analyzer ignores it. The result is capped at 120 KiB including the CLI
  newline, manifests at 1 MiB, each compiler response at 32 MiB.

The [Rust guide](https://encore.dev/docs/rs/primitives/pubsub) and
[v2.0.6 parser](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/rs/resources/pubsub_subscription.rs)
use a three-argument constructor and link-time registration. Here the typed
callback is passed at startup rather than stored on the subscription. The
[receive edge](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_parser/src/usage.rs#L1307-L1335)
still comes from the declaration. An attached producer can publish without
running its own subscription. No signup route or service-test journal is
required to publish.

The frozen compiler provides type identities and caller pairs, not every
call-site span ([blood#1254](https://github.com/anomalyco/blood/issues/1254)).
Discovery inspects compiler-returned bodies to locate direct calls and
literal options. This is not general dataflow, a sandbox, or proof the
subprocess actually ran. The present scope is direct JSON declarations,
default policy and the main service entrypoint, not a migration of legacy
flat types, workers, filters, custom retry plans or arbitrary source aliases.
