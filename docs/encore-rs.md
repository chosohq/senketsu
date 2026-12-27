# Encore.rs behavior reference for Senketsu

[Runtime comparison and evidence](runtime-comparison.md) follows the relevant Rust methods through their upstream tests to the current Senketsu behavior. It distinguishes local matches, deliberate safety differences and remaining gaps.

**Research snapshot: 2026-12-27.** This is a target specification for a Blood implementation, not an inventory of implemented Senketsu features. Identifiers and commands below belong to Encore. The proposed tests are specifications, not test results.

The important contract is that **the same source-derived application model drives local infrastructure, test isolation, access grants, routing, generated clients and deployment**. An ordinary HTTP application can use that model without handing its router to Encore. A library of database and queue wrappers alone would miss that contract; conversely, an annotation-driven HTTP framework is not required for Rust parity.

| Question | Start here |
|---|---|
| Which release and which language? | [Version boundary](#version-boundary) |
| How does source become infrastructure? | [Application model](#application-model) · [Services and processes](#services-and-processes) |
| Which requests can reach which code? | [Exposure and gateways](#exposure-and-gateways) · [Discovery and request context](#discovery-and-request-context) |
| What does a resource operation guarantee? | [Data stores](#data-stores) · [Messaging and schedules](#messaging-and-schedules) · [Secrets and configuration](#secrets-and-configuration) |
| What happens while running, testing or stopping? | [Runtime lifecycle](#runtime-lifecycle) · [Observability](#observability) · [Local tooling](#local-tooling) · [Testing](#testing) |
| Who operates what? | [Provisioning and deployment](#provisioning-and-deployment) · [Self-hosting](#self-hosting) |
| How would we verify parity? | [Acceptance tests](#acceptance-tests) |

## Version boundary

The [Rust landing page](https://encore.dev/rs) highlights six primitives. The [Rust guide](https://encore.dev/docs/rs), [runtime index](https://encore.dev/docs/rs/llms.txt) and [crate root](https://encore.dev/docs/rs/runtime/encore-dev) cover a larger surface, including ClickHouse, configuration, workers and telemetry. Use the landing page to identify product scope, not to settle defaults such as local cron scheduling.

This reference targets the **v2 Cloud SDK**. The stable comparison point is [Encore v2.0.6](https://github.com/encoredev/encore/releases/tag/v2.0.6) and [the published Rust 2.0.6 library](https://docs.rs/encore-dev/2.0.6/encore/). Unversioned web docs move. Links to tagged code below pin implementation observations, not promises for later releases. The [crate version index](https://index.crates.io/en/co/encore-dev) also lists `2.1.0-nightly.20261224`. Notably, [the live secrets guide](https://encore.dev/docs/rs/primitives/secrets) includes `OptionalSecret` and environment predicates; compare the [stable module](https://docs.rs/encore-dev/2.0.6/encore/secrets/) with the [nightly module](https://docs.rs/encore-dev/2.1.0-nightly.20261224/encore/secrets/). Do not silently include those APIs in a 2.0.6 compatibility claim.

| Signal | Meaning |
|---|---|
| Nearest manifest is `encore.app` without `encore.app.json` | v1. CLI 2.x can delegate to a pinned v1 component. An implicit gateway, `global_cors`, `encore.service.ts`, `//encore:api` or `encore.dev/...` imports are not the Rust model. There was no v1 Rust SDK. |
| `encore.app.json` | Cloud SDK. Multiple languages can coexist **in one v2 app**, not as a mixture of v1 and v2 services. New Go and TypeScript apps can also bring their own frameworks. Their respective SDKs are `sdk.encore.dev/v2` and `@encore.dev/sdk`. |
| `"type": "encore-api"` | Optional [TypeScript](https://encore.dev/docs/ts/primitives/apis) and [Go](https://encore.dev/docs/go/primitives/apis) framework support for existing or migrated endpoints. These frameworks can derive routes/types from code. Rust can *call* described services, but has no equivalent endpoint annotations, implicit request validation, auth handler, error mapper or generated server main. |
| Rust package `encore-dev`, library `encore` | A normal Rust binary with an async runtime and a chosen server. It links the shared Rust SDK core directly, unlike the C ABI or N-API bindings. `encore` is also the name expected by its macros. Do not install a different package named `encore`. |

Sources: [migration and version selection](https://encore.dev/docs/migrate-from-v1), [manifest design](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/docs/adr/0003-infra-sdk-only.md), [Rust exports and integration](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/lib.rs).

## Application model

### Parse, resolve, then provision

1. **Discover components.** The app root is the directory containing `encore.app.json`. Discover service, gateway, frontend, domain and system-test manifests below it. An app may be unlinked: `id` is the Platform identity, not a local prerequisite. The root accepts comments and trailing commas. Use strict JSON for service files: [ENC0010](https://encore.dev/docs/errors/ENC0010) and the [service parser](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/src/service.rs#L75-L105) are more specific than the general manifest design note.
2. **Collect declarations without running the program.** The documented Rust form is a module-level `static` initialized directly by a `const` constructor with literal arguments and chained literal options. A local binding, conditional initializer, arbitrary wrapper, or duplicate single-valued option is not an equivalent declaration. Repeated tags have distinct keys. The [2.0.6 constructor walker](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/src/rs/parseutil.rs#L350-L396) also inspects module `const` items; that alone does not make every resource legal or usable as a Rust `const`.
3. **Resolve bindings.** A resource has a kind, scoped logical name, declaration location and settings. A source binding is a name referring to it. `Database::named("ledger")`, for example, introduces another binding, *not* a second database. It takes no options. Resolve it to the existing kind and name even if declared in another language. Do not turn an unresolved reference into an implicit declaration. Renaming a source variable is not renaming the logical resource.
4. **Record uses.** Resolve actual SDK imports, module paths and method calls; do not identify infrastructure by searching for text like `Database::new`. For each tracked use, retain the source location, enclosing service, target and operations. A service owns its directory subtree. A direct tracked call in an unowned library has no service to grant and is rejected. Passing the resource itself to arbitrary code, storing it under an alias or taking a method instead of calling it loses attribution. SDK-recognized arguments such as `Subscription::new(&TOPIC, …)` and test helpers are special cases.
5. **Grant where a handle is created.** `DB.read()` and `FILES.reference::<perms::Uploader>()` are themselves uses. The library gets a restricted handle; it does not have to be a service. Grant the permissions explicitly requested, even if the library uses only a subset. Keep per-operation uses, not just a Boolean “depends on resource.” Policies and cloud roles need the difference between reading, listing, writing and deleting.
6. **Validate before deployment.** Resolve worker placement, subscriptions, API specs, routes, target services, configuration types and permissions across files. Report both locations for duplicate definitions. `encore run`, `encore test` and `encore build` parse the application; a successful host-language compile is not evidence of a valid model. Provisioners consume the validated model plus environment settings, not an execution trace.

This distinction matters for Blood: the representation of a declaration may differ, but static resource identity, callable operations, restricted handles and source-level diagnostics are independently testable. A method such as `Subscription::max_attempts` [can return `self` unchanged](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/pubsub.rs#L1163-L1207) precisely because the [parser has already extracted the policy](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/src/rs/resources/pubsub_subscription.rs). Copying only the runtime methods would lose the policy.

Sources: [application model](https://encore.dev/docs/understanding-encore), [app structure](https://encore.dev/docs/app-structure), [usage rules](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/docs/adr/0004-usage-tracking.md), [named bindings and handles](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/docs/adr/0006-named-binds-and-references.md), [Rust parser pipeline](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/src/rs/mod.rs), [Rust use-to-operation table](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/src/rs/uses.rs).

### Identity and diagnostics

| Entity | Validation and scope |
|---|---|
| Service, standalone gateway, frontend | One component namespace. 1–63 ASCII lowercase letters, digits or hyphens; start with a letter; no trailing or consecutive hyphens. `all` and `shared` are reserved. Lookup uses the exact spelling; generated identifiers may map `-` to `_`. A service-hosted gateway inherits its service name. |
| Postgres, ClickHouse, Redis, bucket, topic, cron job, subscription | Stable parser: 1–63 lowercase ASCII letters, digits, `_` or `-`, first a letter, last alphanumeric; topics also allow `.`. Unique by kind across the app except subscription names, which are scoped to a topic. For duplicate checks `a-b` and `a_b` collide. Different kinds may share a name. Postgres and ClickHouse reserve `encore_` and `encore-`. |
| Request Context field | App-wide, 1–63, lowercase letter first, alphanumeric last, internal hyphens allowed, no underscores or `encore-` prefix. |
| Secret or configuration | Identifier starting with a letter or `_`, followed by letters, digits or `_`. A service-local name can recur in another service. Do not mix local and app-wide scopes for the same name and kind. |
| Metric | Exported name, including any service prefix, 1–255 characters, letter first, then letters, digits, `_`, `.`, `-` or `/`. Avoid built-in instrument names. |

Some primitive guides show narrower naming conventions, e.g. underscores for SQL and hyphens for buckets. The table follows [the tagged validator](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/src/validate.rs#L1961-L2059), [character checks](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/src/validate.rs#L3566-L3639) and [component naming decision](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/docs/adr/0017-component-names-are-dns-labels.md). [ENC0006](https://encore.dev/docs/errors/ENC0006) also reserves the two database prefixes for Redis, whereas the tagged Redis validator supplies an empty prefix list. Avoid both prefixes for portable declarations; test the difference with the chosen release. See also [duplicate scopes](https://encore.dev/docs/errors/ENC0005).

Useful categories in the [error catalog](https://encore.dev/docs/errors): constructor/binding `ENC0003–0004`, duplicate/name `0005–0006`, missing migrations directory `0011`, overlapping roots `0020`, gateway route conflict `0029`, illegal use/no service/unknown resource/invalid reference/component lookup `0034–0038`, subscription filter `0051`, unknown worker `0052`, worker-only mismatch `0053`, invalid lifecycle `0056`, invalid expose rule `0068`. Verify diagnostic category and source range separately from wording.

### Architecture policies

[Policies](https://encore.dev/docs/rs/develop/policies) are CEL expressions in `encore.app.json` or `encore.domain.json`, not per-request authorization. The app is the root domain (`""`); nested domain IDs follow declared names. Subjects include services, resources, endpoints, domains and links. A `resource_link` describes the operations a service needs on one resource; a `service_link` captures calls. This permits a rule such as “only the billing domain may write resources tagged `data=pci`” without inspecting SQL at runtime.

`match` selects subjects, `require` must hold, `effect` defaults to `deny` rather than `warn`. An evaluation error counts as a violation. `encore run` reports policy findings without stopping the app; `encore policy check` fails on a deny violation or unreadable policy. Distinguish malformed policy (`ENC0060`) from a violation (`ENC0061`). Up to 32 tags per entity; keys start with a lowercase letter, cannot start with `encore`, and use lowercase letters, digits, `_` and `-`, up to 63 characters. Values use the same alphabet and length limit but may be empty. Missing tag reads return `""`; use `has` for presence. See [tag validation](https://encore.dev/docs/errors/ENC0059) and [separate policy reporting](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/src/queries.rs#L800-L837).

## Services and processes

The unit of code ownership is a service, not a process, host, package workspace or container. A Rust service has `encore.service.json` beside `Cargo.toml`. Services cannot nest. Cargo workspace members and path dependencies can be shared; a change to a path dependency can rebuild several services without moving ownership of the library's source files.

| Service setting | Semantics |
|---|---|
| `name`, `lang` | Required; `"lang": "rust"` selects the Rust strategy. `description` and `tags` are metadata. |
| `api` absent / object / `false` | Absent means no declared API on a main process, not “disable the main process.” An object may contain `specs` and/or `expose`. `false` means no main process, only workers. A normal main must accept connections for local readiness. |
| `bin`, `args`, `start` | Pick a `[[bin]]` explicitly for an ambiguous package; otherwise use `default-run` or the sole applicable non-worker binary. `args` append to a derived command, not a custom `cmd` or `start`. `start` replaces the release launch command. |
| `dev`, `test`, `build` | Defaults: build then run the binary, `cargo test`, `cargo build --release`, respectively. A phase `cmd` is an argument vector, not a shell command. `before` and `after` are shell hooks, optionally with an environment; a failing `before` aborts the phase. `after` follows process exit, a passed test or a completed release, respectively. A custom image build command needs a `start`. `build.docker.base_image` overrides the base image. |
| `clients`, `gateway`, `frontend`, `workers` | Client-generation inputs, a service-hosted gateway, a service-hosted frontend, or a map of named background processes. These are not aliases for public API routes. |

The CLI selects `local` for derived development/test builds and cloud provider features for releases through the direct SDK dependency (including a workspace dependency). `local` is also the SDK default. A custom command does not get the CLI's feature injection. `aws` and `gcp` add the corresponding storage and messaging providers; Postgres, ClickHouse, Redis, config and secrets need no provider feature. `gateway` and `chromiumoxide` expose gateway and browser helpers. The guide asks for `protobuf` for Protobuf messages; [2.0.6 Cargo metadata](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/Cargo.toml#L13-L39) retains it as an empty compatibility feature because generated gRPC already needs Prost. ClickHouse and workers are no longer experimental app flags.

**Workers.** `workers.<name>` names a separate binary or custom command, addressed as `<service>.<worker>`. It has its service's resources, credentials and grants, and no HTTP listener. `instances` defaults to `"any"`; `"one"` asks the deployer to stop the old instance before starting the new one, **not** a distributed lock. `shutdown_timeout` otherwise follows the deployment. `dev`, `args` and `start` customize launch. Only the process named by a subscription's `.worker("mailer")` consumes it; without that option consumption belongs to the main process. Workers must link the module registering the handler.

A worker-only service cannot declare API routes, a gateway, frontend, cron job or main-process launch settings; each subscription must select an existing worker. Locally workers start with their service, are not individually idled, count as started after 250 ms of uptime, and a crash leaves them down until rebuild. Deployment placement matters: co-located workers scale with their service and need CPU between requests.

Sources: [services](https://encore.dev/docs/rs/primitives/services), [workers](https://encore.dev/docs/rs/primitives/workers), [service schema](https://encore.dev/schemas/service.schema.json), [app schema](https://encore.dev/schemas/app.schema.json), [runtime entry points](https://encore.dev/docs/rs/runtime/encore-dev).

## Exposure and gateways

### Description is not publication

`api.specs` tells the catalog, redactor and generators what the server implements. `api.expose` and the gateway's own `expose` determine public routing. Both lists are optional. No gateway is created implicitly. A service can have documented internal endpoints and undocumented public routes. The web framework still implements the handlers, validates input, chooses allowed methods and maps errors.

| `api.specs[].type` | Inputs and consequences |
|---|---|
| `http` | `prefix` starts with `/` and cannot contain `..`. Describes that path and descendants; does not strip the prefix. `name` defaults to the last segment and must be an identifier, so set it for `/` or a non-identifier segment. `methods` defaults to DELETE, GET, HEAD, OPTIONS, PATCH, POST, PUT, TRACE. No typed operations inferred. |
| `openapi` | `spec` is a service-relative self-contained OpenAPI 3.x JSON or YAML file. No Swagger 2, external references or partial-segment path parameters. Internal references work. Each operation needs an identifier `operationId`, used as its endpoint name. `x-encore` supports `sensitive`, not exposure. |
| `grpc` | `protos` is a service-relative directory. Optional nonempty `services` selects fully qualified services, otherwise those defined directly under that root, not shared imports. Additional include roots come from app `api.protos`; each import must resolve unambiguously. |
| `graphql` | `schema` is a service-relative SDL type-system document, not executable operations. Default `path` is `/graphql`. Caller operation documents are separate. |

Spec paths must stay inside their allowed roots. Typed entry names default to the protocol name; give additional entries unique identifiers. Multiple operations cannot reuse an endpoint name within a service. See [exposing Rust APIs](https://encore.dev/docs/rs/primitives/apis).

### Build one route table per gateway

An `encore.gateway.json` with `name` declares a built-in gateway. It may live alongside a service manifest or in a separate directory, not in a subdirectory or ancestor of a service. A standalone gateway is not an infrastructure-owning service. Alternatively a service's `gateway` section uses the same settings without `name`; that process runs gateway middleware, not its own API or cron endpoints. Unknown gateway keys, including the old `default`, are rejected. Tools omitting a target can use the **sole** gateway; that is not an implicit default rule.

Merge service rules naming `gateway` and gateway rules naming `service`. Each has one of these shapes:

| Form | Example and effect |
|---|---|
| `path` | `/books/{id}` forwards the same path. Whole-segment `{id}` consumes one segment; final `{*tail}` consumes the rest. `/books/{*tail}` matches `/books/` but **not** `/books`; `/{*tail}` includes `/`. |
| `src`, `dst` | `/store/{id}` → `/books/{id}` reuses captures and keeps the query string. No new parameters in `dst`, no catch-all into a single segment, no identical source and destination. |
| `grpc` | A list such as `catalog.v1.Books` or `catalog.v1.Books.Get` expands declared services or methods at their canonical paths. No rewrite onto a gRPC method. |

Route selection is by path, **not** by the framework's method filters. Literal beats parameter beats catch-all. Identical rules collapse; two different targets for `/books/{id}` and `/books/{slug}` conflict even if their specs list different methods. Unknown destinations are errors. A rule outside existing specs can warn without preventing forwarding. An unexposed path gets 404 at the gateway but remains callable internally. A broad passthrough therefore exposes handlers added later under it. Internal calls never execute gateway auth; enforce business authorization in the owning service.

Sources: [gateways](https://encore.dev/docs/rs/primitives/gateways), [gateway schema](https://encore.dev/schemas/gateway.schema.json), [exposure decisions and precedence](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/docs/adr/0020-exposure-is-routes-named-in-config.md).

### Edge checks and middleware

- **Path validation precedes forwarding and middleware.** Reject malformed escapes, invalid UTF-8, control characters, backslashes, dot segments and percent-encoded unreserved characters with `400 invalid_argument`. `paths.encoded_slashes` and `paths.duplicate_slashes` independently default to `"reject"`; `"normalize"` decodes encoded slash separators before dot-segment and duplicate-slash checks, or collapses repeated separators, respectively. Match the decoded path case-sensitively. Under defaults, preserve other valid escapes on forwarding.
- **CORS.** Omitted or `{}` permits any non-credentialed origin. Cookies or `Authorization` require a credentialed origin allowlist or a frontend listing this gateway. A bare `*` is not allowed for credentials; one embedded wildcard can be used. Exposed OpenAPI request/response headers are automatically allowed/exposed by default. Local runs also allow loopback and the listen interface. WebSocket upgrades check the handshake origin. `cors: false` delegates origins and preflights to the service, not the CSRF decision.
- **CSRF.** On by default. GET, HEAD, OPTIONS and `Sec-Fetch-Site: same-origin` or `none` pass. A browser's unsafe cross-site **or same-site** request needs a trusted origin or an explicit bypass path; otherwise `403 permission_denied`. Without Fetch Metadata, an absent Origin or a matching host passes. Trust comes from `csrf.trusted_origins` or CORS permission for that request's credential state. With CORS off, only explicit trusted origins confer cross-origin trust. `insecure_bypass_patterns` uses exact decoded paths or trailing-slash subtrees, not route placeholders. `csrf: false` opts out.
- **Service-hosted middleware.** With the `gateway` feature, `gateway::serve` takes `register(name, hooks, middleware)` registrations. Matchers inspect the original validated request, not earlier middleware's mutations. They support method, service, path, prefix, glob, route, header, query, cookie and logical combinations. `on_request` runs in registration order; it can proceed, edit headers, set context, reject or return a custom response. `on_response` unwinds consenting middleware in reverse. Body hooks observe chunks; `on_complete` is off the request path, including rejections. These synchronous hooks must not block. `on_finish` disposes of request state.
- **Failure handling.** Request and response hooks default to 5 s timeouts. Request-hook failure defaults to `FailClosed`: 503 on overload/timeout, 500 on an unhandled failure. `FailOpen` allows the request through unchanged, unsuitable for required authentication. Reserved Encore, trace, framing and CORS header edits are not allowed. Middleware sees routed public requests, not unexposed paths, internal calls, Pub/Sub or gateway-handled preflights.

Sources: [edge policies](https://encore.dev/docs/rs/primitives/gateways), [gateway runtime](https://encore.dev/docs/rs/runtime/gateway), [matcher functions](https://encore.dev/docs/rs/runtime/gateway-match), [authentication guide](https://encore.dev/docs/authentication).

## Discovery and request context

### Resolve names, not hostnames

The caller's `clients` list selects generated clients. A direct call to `clients::ServiceClient::new("catalog")` or `env::service("catalog")` also records a dependency without requiring a generated client. The parser requires a service-local call and a literal target, not a function pointer or a computed string. `env::gateway` and `env::frontend` similarly reference named public components. An unknown name is a model error; metadata lookup with no runtime address panics.

The runtime receives a discovery table. Local addresses point to local processes via the daemon; the Platform supplies deployed routes; a self-hosted deployment supplies `service_discovery` for remote services. A base URL may contain a **path prefix** and lacks a trailing slash. `ServiceClient` caches the resolved base on first use, shares an HTTP pool and appends relative paths with one slash. With base `http://internal:8000/catalog`, both `items` and `/items` become `/catalog/items`, not `/items`. An absolute URL with a scheme is used directly. A request builder does not send until `.send().await`; the result is a `reqwest` response or transport error. Check HTTP status separately. In 2.0.6 the manual client's redirect limit is ten; its request timeout applies to each hop. Context forwarding is reevaluated at each hop.

For typed calls, `encore gen clients` or the running daemon produces Rust modules under the caller's `src/encore_gen/`, referenced as `encore_gen::clients::<service>::<entry>::<operation>`. Operations return awaitable builders, with header, metadata and timeout options. A module `Client` shares defaults and can override the base URL. `CallError` maps to `encore::Error` retaining the code; `UnlessNotFound` converts a not-found outcome into `Ok(None)`. HTTP passthrough alone supplies no operation signatures.

- OpenAPI generates operations from the document. GraphQL typed operations require caller-side named query/mutation/subscription files selected by the `clients` entry. Validate them against SDL, including fragments; subscriptions use `graphql-transport-ws`. GraphQL errors remain available on `CallError`.
- Generated gRPC clients support unary, client/server streaming and bidirectional calls over HTTP/2, sharing a channel per base URL. HTTP implies h2c; HTTPS uses TLS. A timeout covers connect and the entire stream. Bidirectional streaming does not wait for response headers before allowing the first client message. Preserve unknown protobuf fields on re-encoding and expose error details.
- A frontend's gateway client is different: it covers reachable endpoints at **public** paths. A rewrite that cannot be inverted, e.g. a dropped source parameter, can route successfully but be omitted from client generation with a warning. A frontend listing a gateway also participates in credentialed CORS.

Sources: [service-to-service communication](https://encore.dev/docs/service-communication), [typed clients](https://encore.dev/docs/typed-clients), [Rust client reference](https://encore.dev/docs/rs/runtime/clients), [URL and redirect logic](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/clients.rs#L254-L476), [local internal listener](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_cli/src/daemon/workspace/docs/adr/0011-services-call-each-other-on-a-listener-of-their-own.md).

### Three kinds of context

| Lifetime | Source | What travels |
|---|---|---|
| Process | `env::app_meta()` | A cached `AppMeta`: app ID and slug (empty if unlinked), environment name/type/cloud, build revision and deployment ID/time, hosted services and optional worker. Local run is name `local`, type `Development`, cloud `Local`; test name `test`. Public component metadata includes `origins` and a canonical first-origin URL. No single app-wide base URL. |
| Trace | OpenTelemetry context | W3C `traceparent`/`tracestate` join spans across instrumented services. This correlates work; it does not authenticate a user. |
| Request | `reqctx::Field<T>` | Typed metadata such as tenant or user. Declare once with `Field::new`, bind with `Field::named`. Fields grant no infrastructure permission. `get()` returns `Option<T>`; failed decoding warns once and yields `None`. `scope(&value, future)`, `context`, `without` and their explicit-context counterparts change the context for nested work, not global state. |

`encore::run` installs incoming instrumentation. A custom server needs `telemetry::http::layer()` or an equivalent extracted context active while polling the handler. Spawned tasks do not automatically inherit it: the Rust pattern is `future.with_current_context()`. SDK clients and `PropagateLayer` propagate context to discovered app origins. Never inject Request Context into an external request, including after a redirect.

Each `x-encore-meta-ctx-<name>` value is base64url-encoded JSON. Limits are on **encoded** values at set time: 4 KiB per field, 8 KiB total, 1 KiB per field declared with `.pubsub()`. Encoding or size violations return a `reqctx::Error` at the setter. `.pubsub()` explicitly opts a field into message attributes (`encore_ctx_<name>`); `.trace()` independently records `encore.ctx.<name>` on spans. Both are opt-in.

**Trust is bounded.** Public entry points strip supplied context; signed inter-container calls cover metadata. Local service calls are unsigned and co-located services trust loopback. An app service may set a field itself. Message attributes are not independently signed; who may publish is the trust boundary for message context. Context is not proof of entitlement to modify a particular row.

Sources: [metadata](https://encore.dev/docs/rs/develop/metadata), [env module](https://encore.dev/docs/rs/runtime/env), [Request Context API](https://encore.dev/docs/rs/runtime/reqctx), [wire format and trust model](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/docs/adr/0009-request-context.md), [HTTP instrumentation](https://encore.dev/docs/rs/runtime/telemetry-http).

## Data stores

### PostgreSQL

`storage::postgres::Database::new("ledger").migrations("./migrations")` describes a pool, not a connection. A named binding inherits its settings. The optional migration path is relative to the **declaring source file's directory** and must exist. With no migration directory there is no application schema to install.

- **Migration state.** Order `<number>_<description>.up.sql` numerically, allowing leading zeros. Other names do not run as up migrations; matching `.down.sql` is for explicit rollback. `schema_migrations` records the current version; only higher versions run. Editing an applied file is not an upgrade. Local initial provisioning applies migrations; newly added migrations during a live run can remain pending until `encore postgres migrate --database ledger --up`. Managed deploys migrate before starting the new code, so old code may need to tolerate the new schema.
- **Failure.** Each file is a batch. Failed changes roll back unless the file commits independently. The failed version is marked dirty; migration cannot continue until an operator verifies the actual state, repairs it and sets the recorded version appropriately. `--set` changes bookkeeping, not the schema. Reset discards local data. Do not run an ORM's independent migrator over the same files.
- **Query behavior.** Bind `$1`, `$2`, … through `ToSql`; decode via `FromSql`. `query` collects rows; `query_raw` streams. `query_one` gives `NoRows` or `TooManyRows` unless there is exactly one. `query_opt` allows zero but not many. `execute` returns affected rows. Typed variants accept explicit parameter types. `simple_query` and `batch_execute` use the simple protocol without bind parameters. `Row::get` may panic on a bad column/type; `try_get` returns an error. Nullable columns use `Option`.
- **Session behavior.** `acquire()` pins a connection; dropping/closing releases it. Prepared statements belong to that connection. COPY uses a sink or stream. `transaction()` pins a connection, supports explicit commit/rollback and rolls back if dropped uncommitted. `build_transaction()` sets isolation, access mode and deferrability. A `DatabaseRef`, `Connection` or `Transaction` can implement the same `Queryable` interface.
- **Permissions.** A direct `DB.query("SELECT …", …)` still records **read and write**, as do `DB.write()` and direct `connection_string()`. `read()` is read-only and may use a replica; `read_primary()` is read-only on primary. A write through a read-only connection fails (`ReadOnlyTransaction`, SQLSTATE `25006`). `admin()` adds ownership/DDL. The service uses its highest requested role; database roles `db_<name>_reader`, `_writer`, `_admin` are cumulative. Migrations own objects through the admin role. Grants to `encore_services` can broaden access beyond this baseline.
- **Integration.** `connection_string()` allows an external driver; on a read handle it remains read-only, and under tests it names the test database. The runtime may use a Unix-socket `host` parameter, not a conventional TCP authority. A driver outside the SDK does not automatically supply the SDK's query instrumentation. Match database errors by code/constraint, not a rendered error string.

Sources: [Postgres guide](https://encore.dev/docs/rs/primitives/databases), [runtime](https://encore.dev/docs/rs/runtime/storage-postgres), [conversion traits](https://encore.dev/docs/rs/runtime/storage-postgres-types), [access tests](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/tests/postgres_access.rs), [transaction tests](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/tests/postgres_transactions.rs).

### ClickHouse is not a second Postgres dialect

`storage::clickhouse::Database` has `new`, `named`, file-relative migrations and `read`/`write`/`admin` handles. Direct operations use writer access. Read allows SELECT/SHOW with `readonly=2`; write adds INSERT and mutation/delete operations; admin adds DDL, TRUNCATE and OPTIMIZE. Each call is an independent HTTP request. `SET` and temporary tables do not persist across calls; use per-query `.setting(k, v)`. No multi-statement transaction contract.

`query` uses server-bound `{name:Type}` parameters and `.param(name, value)`. `fetch_all`, `fetch_one`, `fetch_optional` and streaming `fetch` distinguish cardinality and materialization; dropping a read-only stream cancels its server query. `exec` is for no-row statements and `insert` sends a slice as `JSONEachRow`. External drivers can use `connection_string()` without automatic Encore query traces.

Numbered migrations execute **statement by statement**, with `mutations_sync=1` and `alter_sync=1`. `schema_migrations` tracks version, dirty and sequence. A later failure can leave earlier DDL applied: use idempotent changes and reconcile persisted state, not a Postgres-style rollback assumption. Local startup is per app and namespace on first query; the documented default is native on macOS/Linux and Docker on Windows.

Sources: [ClickHouse guide](https://encore.dev/docs/rs/primitives/clickhouse), [runtime](https://encore.dev/docs/rs/runtime/storage-clickhouse).

### Object storage

`objects::Bucket::new("scans")` starts private, unversioned, standard storage. `.public()`, `.versioned()`, `.storage_class(...)`, `.lifecycle(...)`, `.retention(...)` and `.object_retention()` change the declaration, not an individual request. A separately bound bucket uses `Bucket::named`.

| Operation | Observable contract |
|---|---|
| `upload(key, body)` | Await the builder for `ObjectAttrs`. Supports bytes, an async reader or chunk stream, content and cache headers, metadata and optional retention. Failed input streaming must not publish a partial object. `.not_exists()` is create-only. |
| `download(key)` | Returns a `Download` at response headers or `NotFound`. Inspect revision, size, content type and modified time before consuming the body once via `bytes`, `bytes_stream` or `into_async_read`. Select a version, byte range or last N bytes. Empty ranges are `InvalidArgument`. |
| `attrs`, `exists`, `list`, `list_versions` | Metadata/existence are not content reads. Listings are iterable streams; prefix, limit and delimiter support key grouping. Common prefixes are not objects. Versioned overwrites and logical deletes retain prior versions. A specified version can be fetched or removed. |
| `upload_if_match`, `remove_if_match`, `update_attrs(...).if_match(...)` | Compare a **content revision**, not a timestamp or arbitrary application version. Stale or absent contents fail conditional replacement/deletion with `PreconditionFailed`; a metadata-only change does not invalidate the content revision. S3 metadata updates can create a new version. |
| `public_url`, `signed_upload_url`, `signed_download_url` | Public URL construction is synchronous and rejects private buckets. Signed URLs grant possession-based access to one object, default one hour, maximum seven days. Upload uses PUT. Platform-managed public buckets get a CDN; self-hosting needs public access and a base URL configured separately. |

Bucket references take explicit permission types, including tuples. `Uploader`, `Downloader`, `Lister`, `Attrser`, `Remover`, `AttrsUpdater`, `IfMatchUploader`, `IfMatchRemover`, `SignedUploader`, `SignedDownloader` and `PublicUrler` distinguish operations. `ReadWriter` includes everything **except** `PublicUrler`. A service that can upload is not thereby entitled to issue signed upload URLs. On AWS, revision-matched replacement/removal requires additional read permission.

**Lifecycle and retention.** Up to 100 nonempty rules, optional prefix, whole day/count arguments 1–36,500. Infrequent transition at least 30 days after creation; cold at least 30 days after infrequent when both occur. Delete strictly after transitions and not before retention expires. Noncurrent cleanup requires versioning. `Auto` tiering disallows manual transitions. Rules also affect existing objects. Per-object retention can be extended but not shortened. `Retained` differs from a stale revision; S3 may instead create a new version/delete marker while preserving the retained version. R2 does not support per-object retention or conditional removal.

Sources: [object storage](https://encore.dev/docs/rs/primitives/object-storage), [operation reference](https://encore.dev/docs/rs/runtime/storage-objects), [permissions](https://encore.dev/docs/rs/runtime/storage-objects-perms), [lifecycle validation](https://encore.dev/docs/errors/ENC0056), [provider-specific operations](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/objects.rs#L957-L1073).

### Redis

`storage::redis::Database::new("sessions")` describes an evictable cache unless `.persistent()` requests restart persistence and no eviction. That setting is not an atomicity or replication guarantee. The pool is lazy. The SDK adds a per-database key prefix and removes it from returned keys; a non-SDK client using `connection_string()` bypasses that naming translation. Tests also isolate channels.

- **Command surface.** `DB.string().get`, `DB.generic().del` and the hash, list, set, sorted-set, bitmap, HyperLogLog, geo, stream and Pub/Sub groups record access by operation family. The group and command must be in one expression; storing `DB.string()` is not a tracked use. Replies are typed (`Option<T>` for missing, `Json<Option<T>>` for JSON null). `set_ex`, `expire` and `set_options` cover TTL/conditional SET. Blocking operations use a dedicated connection closed on cancellation.
- **Handles.** `read()` permits reads, subscriptions and read-only scripts across groups, routing to a replica if available. `read_primary()` avoids replica lag. `write()` grants read/write across groups. Direct `pipeline`, `transaction`, `acquire`, `watch`, `script` and `connection_string` also record broad access. Read-only handles do not expose transaction/pipeline/watch.
- **Batching.** [Pipeline preflight](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_sdk_core/src/cache/command.rs#L582-L628) rejects an invalid queued command before sending any command. Once sent, the batch permits interleaving and server errors do not stop later commands. Rust [`Pipeline::exec`](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/storage/redis/mod.rs#L633-L699) uses `execute_all`, returning ordered replies or one aggregate error, not the core's `execute_each`. `transaction()` queues locally until `exec` sends MULTI/EXEC without interleaving. Drop or `discard` before `exec` sends nothing. This does not promise SQL-style rollback of command errors. `watch(keys, closure)` reruns the closure after contention; 2.0.6 gives up after **64 attempts** with `Aborted`. Avoid irreversible external effects in that closure. Manual watched `exec` can return `None` on conflict.
- **Escape hatches.** Scripts consume keys only through `KEYS`; mark keys with `.key(...)`, non-keys with `.arg(...)`. `command` requires a literal name and key annotations. It rejects operations such as FLUSHALL, KEYS, MULTI, SUBSCRIBE, EVAL and SCAN; use dedicated APIs where provided. Scan count is a hint and results may repeat. Redis Pub/Sub delivers only to current listeners, unlike durable Encore topics.
- **Errors.** A refused raw command is `InvalidArgument`, direct wrong type or conversion `Internal`, contention `Aborted`, unreachable server `Unavailable`. Caveat: [redis-rs 1.3.0](https://docs.rs/crate/redis/1.3.0/source/src/errors/redis_error.rs) reports a pipeline whose first error is `WRONGTYPE` as `Extension` without a code, falling through to `Unavailable` in [Encore's mapper](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/storage/redis/mod.rs#L1041-L1060). [Senketsu](../sdk/jobs/REDIS.md#pipelines) retains indexed `WrongType`, not a transport error.

Sources: [Redis guide](https://encore.dev/docs/rs/primitives/redis), [database and command group index](https://encore.dev/docs/rs/runtime/storage-redis), [reply types](https://encore.dev/docs/rs/runtime/storage-redis-types), [Redis channels](https://encore.dev/docs/rs/runtime/storage-redis-pubsub), [watch loop](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/storage/redis/mod.rs#L501-L524).

## Messaging and schedules

### Pub/Sub

**Topology.** A `pubsub::Topic<T, E>` is a typed fan-out channel. `Json` (Serde) is the default, `Raw` uses `Vec<u8>`, `Protobuf` uses a Prost message. A cross-language `named` binding asserts payload and encoding compatibility; it is not proof of wire compatibility. Each matching subscription gets the message independently; one subscription's backlog does not serialize another. Success of `publish(&event)` returns a topic-scoped ID, not completion of any handler. `publish_with` adds string attributes. `reference::<perms::Publisher>()` grants publishing, not subscribing.

**Delivery.** Unordered, at least once by default. `.exactly_once()` requests reduced redelivery, not transactional processing: acknowledgements can be lost and independent publishes are not deduplicated. `OrderedTopic` requires a nonempty ordering key after the message. Serialize deliveries within a key until the preceding message succeeds or is given up; allow other keys to proceed. Releasing a dead letter places it at the back of that key's queue. A database commit and publication are not atomic. Where both must survive failure, an application can commit an outbox record with the change and make consumers idempotent.

`publish_batch` accepts `BatchMessage` or `OrderedBatchMessage`. Empty input is a no-op. Maximum **1,000** entries per SDK call, not a promise of one provider request. Oversize, a bad encoding or an empty ordering key fails before sending anything. Otherwise a batch is **not atomic**: IDs are in input order on success; `BatchError` contains individual outcomes. After an ordered failure later messages for that key are not published. Retry only unresolved work, not a successful prefix blindly.

**Consumption.** `Subscription::new(&TOPIC, "index", handler)` binds to its declaring service. The async handler receives `Message<T>` with `id`, decoded `data`, encoded `raw_data`, `attributes`, `publish_time`, `delivery_attempt` starting at 1 and optional `ordering_key`. It returns `Result<(), encore::Error>`. `#[encore::pubsub::register]` arranges start on `run`, `run_worker` or `start`; otherwise supply a boxed-future handler and call the subscription's `start()` manually. A declaration alone does not start a consumer. Failed decoding or handler failure causes retry with backoff, then dead-lettering at the attempt limit. A GCP redelivery caused by another message on the same key need not advance this message's attempt count.

| Declaration option | Default and bounds |
|---|---|
| `ack_deadline` | 30 seconds. Pull consumers automatically extend the lease while processing for up to one hour or the deadline if longer. For push it is the delivery timeout. |
| `message_retention` | Seven days for undelivered messages. |
| `min_backoff`, `max_backoff` | 10 seconds, 10 minutes. Not a promise of a precise delay sequence. |
| `max_attempts` | 100 **including the first delivery**, valid 1–100. `1` means no retry, except GCP's minimum of five. No `retry_forever` or `max_retries` in this interface. |
| `max_concurrency` | Absent in the model unless set. The guide says provider default; the 2.0.6 runtime fallback is 100 per instance. Valid explicit values 1–2,147,483,647. Unordered Cloud Run push concurrency is controlled by GCP. |
| `filter`, `worker` | All messages, main process. Each may be set once, as a literal. Duration options use literal `Duration::from_secs` or `from_millis` calls. |

The portable CEL filter subset operates on **attributes**, not the body: equality, inequality, string membership, `startsWith`, presence, logical operators and parentheses. Missing reads as `""`, so `attrs.kind != "draft"` also matches an absent `kind`. Require `has(attrs.kind)` when absence should fail. Invalid filters are `ENC0051`, not a fallback to unfiltered delivery. The [filter design](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/docs/adr/0013-subscription-filters.md) limits rendered GCP filters to 256 bytes and SNS to five attributes and 150 combinations. Attribute names and values have further portability constraints.

The [Pub/Sub guide](https://encore.dev/docs/rs/primitives/pubsub) quotes AWS 300 messages/s/topic for ordered or exactly-once topics, GCP 1 MB/s/ordering key and at least 3,000 messages/s region-wide for exactly-once. These are **guide planning figures**, not SDK rate limits or throughput promises. Check the actual [AWS](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/quotas-messages.html) and [GCP](https://cloud.google.com/pubsub/quotas) quotas for the deployment.

Sources: [Pub/Sub runtime](https://encore.dev/docs/rs/runtime/pubsub), [permissions](https://encore.dev/docs/rs/runtime/pubsub-perms), [subscription extraction](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/src/rs/resources/pubsub_subscription.rs), [batch and concurrency constants](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_sdk_core/src/pubsub/mod.rs), [batch behavior](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/pubsub.rs#L459-L499).

### Cron

`cron::Job::new(name, path, schedule)` declares an app-unique job owned by the HTTP service containing it. `.title` is display text; moving a declaration without changing the name preserves identity. The service implements **POST with no body** at the absolute `Job::path()`, not an SDK callback or a worker method. No public exposure is needed.

- `Schedule::Every("1h30m")` is aligned to midnight UTC, not process startup. The interval must be a positive whole number of minutes no longer than 24 hours and divide 1,440 evenly. `45m` and `8h` work; `50m` and `7h` do not.
- `Schedule::Cron` uses five UTC fields: minute, hour, day of month, month, weekday. Ranges, lists, steps and case-insensitive month/day names are supported; Sunday is 0.
- No automatic scheduling in tests or by default in local runs. `.run_in_local(true)` enables it during a local session; MCP `cron_set` can override it per checkout. `encore cron trigger <name> --execution-id <id>` exercises a manual replay.
- Encore-triggered requests carry `x-encore-cron-execution` (`IDEMPOTENCY_KEY_HEADER`, constant across retries of a run) and `x-encore-cron-trigger` (`TRIGGER_HEADER`, `scheduled` or `manual`). Public gateways strip these headers. Duplicate invocations remain possible. Self-hosted images provide neither the scheduler nor an authenticated execution-ID contract; supply scheduling, access control and deduplication separately.

Sources: [cron rules](https://encore.dev/docs/rs/primitives/cron-jobs), [runtime](https://encore.dev/docs/rs/runtime/cron), [self-host responsibilities](https://encore.dev/docs/self-host/build).

## Secrets and configuration

Keep **credentials**, **typed application settings**, **process environment**, **CLI settings** and **deployment bindings** distinct. They have different consumers, precedence and update semantics.

### Scope and secret values

`secrets::Secret::new("ProviderKey")` and `config::Config<T>::new("limits")` are service-local by default. `.shared()` means one app value with access tracked for each consuming service; `.global()` makes the value available everywhere without those usage records. Do not turn `global` into an automatic fallback for a mis-scoped local declaration.

| Source | Resolution |
|---|---|
| Local run | `encore secret set <service>.<Name>` reads from stdin into the gitignored, plaintext **app-root** `secrets.user.toml`. The table is `[<service>]`, or `[shared]` for app-wide names. Local values override synced Platform local values; the local file is not uploaded. |
| Service tests, highest priority first | `testing::set_secret` for this test → `secrets.test.user.toml` → `secrets.test.toml` → local run values. Commit only fake placeholders. Test isolation is not automatic isolation from real fallback credentials. |
| Platform | A named environment overrides its type. A change may require a staged config commit and takes effect in a cloud environment at its next deploy. `secret list --missing` reports missing required entries without presenting their values. |
| Self-host | Supply `secrets` at runtime, preferably as environment references backed by the operator's secret store. This is not the managed secret-sync mechanism. |

In 2.0.6 the supported secret type is `String`. `value()` returns a cheap `Value<String>` handle; formatting the handle for debug hides the value, dereferencing it does not. The runtime reads once on first access and keeps that process value until restart. An unset required secret reads as `""` locally or in tests; deployed missing values and invalid UTF-8 panic on read. Distinguish these SDK outcomes from a deployment system refusing to deploy missing inputs.

**Newer than stable:** `OptionalSecret::value()` returns `None` if absent and `Some` for a configured empty string. `.required_in(...)` restricts the environments where deployment must supply it. The [nightly environment API](https://docs.rs/encore-dev/2.1.0-nightly.20261224/encore/env/) and [live guide](https://encore.dev/docs/rs/primitives/secrets) describe statically checked environment sets: environment types, `deployed`, `all`, `none`, `type(...)`, `name(...)`, union, intersection, complement and difference.

Sources: [stable secret reads](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/secrets.rs#L30-L100), [live runtime](https://encore.dev/docs/rs/runtime/secrets), [staged configuration](https://encore.dev/docs/platform/deploy/config-changes).

### Typed configuration

`Config<T>` names its type at declaration. Serde `Deserialize`, `ConfigType` and field attributes describe a JSON Schema, including renames/defaults, named fields, supported enum tagging, optional and collection types, constraints and descriptions. Common constraints include `min`/`max`, `min_len`/`max_len`, `pattern` and `min_items`/`max_items`. Unsupported types such as tuples, borrowed strings, untagged enums and `std::time::Duration` are not arbitrary JSON escapes. `config::Duration` accepts units `ns`, `us`/`µs`, `ms`, `s`, `m`, `h`, including compound and fractional durations. This grammar is **not** cron's `Every` grammar.

Value files sit beside the service manifest for a local config, or the app manifest for a shared/global config. Resolve these layers from lowest to highest, with `.toml` or `.json` files:

1. Code defaults (including `None` for absent options).
2. `limits.config.toml`.
3. `limits.<type>.config.toml`, where type is `local`, `test`, `development`, `preview` or `production`.
4. `limits.@<environment-name>.config.toml`.
5. Applicable Platform overrides for deployment, or `limits.user.config.toml` for the developer's `encore run` only. The latter is gitignored and never a test or production layer.

JSON Merge Patch merges objects recursively, replaces scalars and arrays, and deletes a field on JSON `null`, allowing its code default to apply. Validate each partial layer and then the complete result. A `#[config(secret = "Name")]` field points to a separately declared secret of matching scope, never a credential literal in a config file; secret fields cannot live inside lists, maps or enums. Keep the newer optional-secret forms version-gated.

Invalid startup configuration prevents startup. `get()` returns a coherent snapshot, not a live mutable reference. Under `encore run` valid edits refresh without a restart; old snapshots retain old values. Invalid updates leave the last good value in place. `on_change` gets new snapshots; fast changes may coalesce, so it is not an audit log. Contrast this with a secret read fixed for the process lifetime. `encore config list`, `show`, `schema`, `validate`, `set`, `unset` and `link` inspect or manipulate these layers. On the stable CLI, `set` and `unset` default to the user override.

Sources: [Rust configuration](https://encore.dev/docs/rs/develop/config), [module](https://encore.dev/docs/rs/runtime/config), [resolution and live-update design](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/docs/adr/0007-app-config.md#L90-L141).

### Environment variables

For local CLI-run services precedence is app `.env` → app `.env.local` → service `.env` → service `.env.local` → invoking shell. Expansion uses earlier file assignments, **not** the host environment. Changes restart affected processes; modifying shell variables needs a fresh session. Committed `.env` defaults can appear in build metadata. Never treat them as a secret store. `ENCORE_*` and `PORT` are reserved.

`${secret:<name>}` resolves at service startup and can add a shared-secret usage edge. An undeclared secret reference is a parse error. Secret-dependent values are omitted for nonservice commands such as raw `exec`, custom raw test commands and static frontend dev servers. Platform deployment can apply app-wide and then service-specific environment overrides. Self-hosted service `env` entries are runtime settings; `--build-env` is a separate build-only input.

Sources: [environment variables](https://encore.dev/docs/env-vars), [build inputs](https://encore.dev/docs/self-host/build).

## Runtime lifecycle

The Rust application supplies its own Tokio runtime. `tokio_handle()` refers to the SDK core's runtime for background work. Resource constructors do not provision remote resources. On first use the core initializes from runtime configuration, or test/exec orchestration. A plain unconfigured `cargo run` is not `encore run`: [2.0.6 writes initialization failure to stderr and exits 1](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/runtime.rs#L62-L84). An address fallback does not supply infrastructure.

| Entry point | What the SDK owns |
|---|---|
| `run(service).await` | Binds a compatible Tower service such as an Axum router or tonic routes over HTTP/1.1 and cleartext HTTP/2. `listen_addr()` reads `ENCORE_LISTEN_ADDR` (`host:port`), else `0.0.0.0:$PORT` with fallback 8080. Handles incoming spans/context, subscriptions, signals and draining. |
| `run_worker().await` | Same background startup and shutdown responsibilities, no HTTP server. Use in a worker binary, not as a substitute for a main process that must pass a connection probe. |
| `start()` | Initializes runtime, logging, tracing and registered subscriptions. Does **not** own the server or signals. The host must bind the assigned address, instrument incoming calls and coordinate shutdown. |
| `builder()` | `without_logging`, `without_tracing`, `without_signals`, `without_subscriptions` opt out before launch. Repeated `start` can start deferred subscriptions; the first global subscriber installation decides the log/trace layer combination. `initialize` and `run_blocking` are deprecated. |

**Graceful shutdown.** Register `shutdown::signal()` at startup for cooperative handling of SIGTERM/SIGINT. On notification stop accepting HTTP work and fetching messages; let in-flight HTTP/2 streams, requests and handlers finish while infrastructure is still reachable. Custom hosts then call `drained()` (equivalently `finish()`), which can initiate shutdown itself. `begin(true)` starts cooperative shutdown programmatically; `watch_signals()` installs watchers explicitly. Close infrastructure, flush queued logs, final metrics and spans. Default deadline is **5 s** unless configured, with up to another **5 s** for telemetry after timeout. `ShutdownResult::Success` maps to 0, `Timeout` and `Failed` to 1. A cooperative host that never reports drained risks forced exit. SDK signal handling is not installed under tests; do not await an OS signal in a normal service test.

**Errors.** The common `Error { code: ErrCode, message: String }` uses gRPC-style codes. Generated `CallError` and `BatchError` can convert into it. Postgres, ClickHouse, object and Request Context errors need explicit mapping. A Rust HTTP handler owns its public status and safe response body; an SDK failure does not itself choose them. Distinguish parser errors, failed startup, rejected HTTP requests, failed resource operations and failed message deliveries.

Sources: [root runtime API](https://encore.dev/docs/rs/runtime/encore-dev), [builder and address behavior](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/runtime.rs#L86-L275), [error codes](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/error.rs), [shutdown sequence](https://encore.dev/docs/rs/develop/shutdown), [shutdown API](https://encore.dev/docs/rs/runtime/shutdown).

## Observability

| Signal | Contract and limits |
|---|---|
| Traces | Gateway, instrumented incoming request, service client, Postgres query/transaction, ClickHouse query/insert, Redis command, object operation, publish and subscriber delivery all have instrumentation. Infrastructure spans parent to the current OpenTelemetry context, otherwise start their own trace. Subscription delivery activates a context. With tracing enabled startup replaces any previously registered global tracer provider and text-map propagator once, **not** the global meter provider. |
| Client spans | Manual and generated clients starting at a discovered origin with a sampled active parent produce one `encore.sdk` CLIENT span unless `traceparent` was supplied. HTTP ends at headers, gRPC at completion/drop, including streams and deadlines. A manually layered tonic client reports HTTP outcomes. The SDK client span itself does not name the destination service. |
| Logs | Startup installs a `tracing` subscriber and `LogTracer`. Structured `tracing` and `log` records include active span/trace IDs. App default is info, warn, error; SDK runtime filters use `RUST_LOG` or `ENCORE_RUNTIME_LOG`. Custom subscribers can compose `layer`, `logs_layer` or `traces_layer`; standalone loggers must flush. Avoid keeping an entered span guard across an await. |
| Metrics | `Counter` increments/adds (default `u64`), `UpDownCounter` also decrements (`i64`), `Gauge` sets (`f64`), `Histogram` records (`f64`). Explicit histogram upper bounds are finite, strictly increasing, at most 1,000; include the bound itself and an overflow bucket. No explicit bounds uses OpenTelemetry defaults. Typed groups use `#[derive(Labels)]` and `.with(&labels)`; each distinct combination creates a series. Keep cardinality bounded. |
| Scope | Service metrics export as `<service>.<name>`; shared/global ones use raw names. Shared recording is tracked; a global metric can be used from library code. Named bindings must agree on kind and labels and inherit units/buckets. Use `metrics::meter_provider()` explicitly for OpenTelemetry metrics. Recording where no metrics exporter exists, including ordinary `encore test`, is a no-op. |

**Redact telemetry copies, not live data.** With deployed redaction a sensitive endpoint retains method, route, name, status and timing, not headers, bodies, query values or path parameter values. `http`/`graphql` entries can mark the whole endpoint; OpenAPI `x-encore.sensitive` can be on document, path or operation (nearest wins), and individual schemas, parameters and headers. `format: password` or `writeOnly` alone is not a redaction annotation. Protobuf uses `debug_redact` for fields and `(encore.sensitive)` on methods. GraphQL has `@sensitive`. Rust `#[derive(encore::Schema)]` registers `#[encore(sensitive)]` without changing Serde serialization. The `redaction` API distinguishes absent, captured/truncated and withheld payloads. No annotation scrubs arbitrary text written by the application. Local traces capture payloads by default; test with `--redact` on `run`, `test` or `exec` and synthetic values only.

Sources: [tracing guide](https://encore.dev/docs/rs/observability/tracing), [telemetry](https://encore.dev/docs/rs/runtime/telemetry), [tracing layers](https://encore.dev/docs/rs/runtime/tracing), [client spans](https://encore.dev/docs/rs/runtime/clients), [logging](https://encore.dev/docs/rs/observability/logging), [logger API](https://encore.dev/docs/rs/runtime/log), [metrics](https://encore.dev/docs/rs/observability/metrics), [metric instruments](https://encore.dev/docs/rs/runtime/metrics), [bucket-bound validation](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/src/validate.rs#L3540-L3564), [redaction rules](https://encore.dev/docs/tracing), [redaction API](https://encore.dev/docs/rs/runtime/redaction).

## Local tooling

`encore app new <name> --template hello-world-rust` creates a starter; `encore app init` adopts a directory and `encore service new --lang rust` adds a service. These are local operations, not cloud deployment. The open-source CLI and SDK support local use without a Platform account. Each checkout has a daemon-owned session; which state a command uses matters more than whether it starts a new process.

| Operation | State and side effects |
|---|---|
| `encore run` | Attach or create. Default service selection `all()` starts and keeps those services up while attached; `--services` selects a subset, `""` starts none eagerly. Other services start on demand on a request, message or cron trigger. Infrastructure starts as needed. `--watch` defaults true; `--json` streams NDJSON. |
| `run attach`, `list`, `stop`, `new`; `status --json` | Quitting detaches, not stops. `attach` requires an existing session. `stop` stops it; `new` replaces it with current flags/shell environment. Stopping keeps database data, not in-flight messages or cache state. Idle unpinned services wind down after 15 min; a clientless session with nothing running closes after 30 min. |
| App and dashboard ports | App port defaults to loopback 4000. Reuse the checkout's last free port, then configured port, then next available; conflicting flags on an open session fail. `<name>.localhost:<port>/path` preserves the path; `localhost:<port>/<name>/path` strips the component prefix. Named service access includes internal paths. For a service-hosted gateway the hostname denotes the gateway, the path form its service. Dashboard normally uses 9400. Keep local ports private. |
| `encore exec <command>` | Opens/joins the session; one-off SDK programs see the same data and live consumers. Preserves command exit status. Does not inject `DATABASE_URL`; use `postgres conn-uri` for an external driver. |
| `encore check` | Stable CLI smoke check, not a static typecheck. Boots a separate instance on OS-assigned ports **using checkout data**. Default startup timeout 60 s. A spec is one or more `curl /path` commands against the gateway; status ≥400 fails unless `--no-fail`. No spec checks boot only. Outputs results separately from logs; exit 0 on success, 1 on failure. Assert response contents and effects separately. |
| `encore test` | Test-specific resources, not the developer's session data. Select a service set, `kind(suite)` or an explicit runner command. See below. |

**Worktrees and settings.** Git worktrees and Jujutsu workspaces have separate sessions, ports and infrastructure namespaces. The main namespace is `default`. With the default native Postgres driver and `namespaces.fork=true`, first use forks default Postgres data, Redis and objects copy-on-write; Pub/Sub starts empty. Independent changes then diverge. `namespace empty` keeps a namespace empty instead of re-forking. Deleting one does not delete existing forks. Do not infer this copy contract for arbitrary external databases.

`encore settings` governs CLI behavior, unlike application `encore config`. TOML precedence is built-ins, user `settings.toml`, sorted `settings.d/*.toml`, app `.encore/settings.toml` (shallow table merge). `ENCORE_SETTINGS` replaces the user paths. Local remapping can substitute external Postgres, S3 or NSQ for named resources. Remapped Postgres is not created or migrated by Encore. Worktrees using the same external resource share it; NSQ remaps do not preserve ordered-topic semantics. `encore test` ignores these resource remaps. That does not isolate non-SDK connections made directly by application code.

**Inspection.** `encore debug meta --format json` exposes discovery; `encore gen clients` regenerates clients. `postgres list/version/query/shell/proxy`, `clickhouse shell`, `pubsub queue/history/show/pause/resume/release`, `cron trigger`, `logs`, `trace list/get` and `metrics list/get` let tests observe more than HTTP responses. The dashboard adds the architecture graph, API catalog, infrastructure explorers and traces. `encore mcp` uses stdio; local tools select a checkout by app path and can open a session. Platform tools require separate authorization. The dashboard's `/mcp` HTTP endpoint provides local tools only.

Sources: [CLI reference](https://encore.dev/docs/cli/cli-reference), [session model](https://encore.dev/docs/local-development), [service-set selectors](https://encore.dev/docs/cli/service-sets), [settings and drivers](https://encore.dev/docs/cli/config-reference), [namespaces](https://encore.dev/docs/infra-namespaces), [dashboard](https://encore.dev/docs/dev-dash), [MCP](https://encore.dev/docs/mcp), [stable Rust CLI guidance](https://github.com/encoredev/encore/blob/v2.0.6/rs_llm_instructions.txt#L165-L195).

## Testing

`encore test` derives a command per selected service, frontend and suite. Rust defaults to `cargo test` in the package with `local`; parallelism defaults to CLI settings or CPU count. An explicit command without `--services` runs once in the current directory, with it once per selected service directory. Direct Cargo, nextest and IDE tests can start the daemon and discover the app; `ENCORE_TEST=0` disables that integration. Direct runners do **not** automatically load `.env`. CLI reporting flags do not imply native Rust report support: [test statistics](https://encore.dev/docs/platform/test-statistics) and [coverage](https://encore.dev/docs/platform/test-coverage) explicitly exclude Rust reports and measured lines in this snapshot.

| | Service test | System suite |
|---|---|---|
| Scope | Normal Rust test in a service. No peer processes. | Crate outside services marked by `encore.systest.json`. Not a deployed service. May bind existing resources, not declare new ones. Peers start on demand; `start` can request eager startup. |
| Calls | Peer metadata resolves but HTTP calls return `501 Not Implemented` naming target/path. Exercise a router in process or use a mock server. | Calls hit real services. A test ID follows requests and publications across services, selecting isolated state. |
| Data | Lazy migrated Postgres/ClickHouse clones, empty bucket and Redis namespace, private recorded topic per test. `connection_string()` selects the test database. | `data` defaults to `per-test`. Unrelated worker loops operate on shared session state. `data: "shared"` makes tests share that data and each other's mutations. |
| Delivery | Nothing automatically consumes. `testing::published` returns messages in publish order. `deliver(&SUB)` drains that subscription serially, including matching newly published messages. It applies filters/context, stops on the first error and retries that item on the next explicit call with an incremented attempt. No production deadlines, backoff or DLQ policy. | Subscriptions run automatically. `published` and manual `deliver` are not the API for system assertions. Use `testing::system::settled()` then read state and telemetry. Cron is not an automatic test clock. |
| Overrides | `set_secret` and schema-checked `set_config` affect only the current test. | Running services read their own test values; use test files rather than per-test process-local overrides. |

`#[test]` and `#[tokio::test]` associate calls through the harness thread and test runtime, including spawned Tokio work. `#[encore::test]` registers before execution, supports Tokio flavor/thread settings and module fixtures. For custom threads or shared runtimes, propagate `testing::current()` via `TestScope::enter` or `scope(future)`; an unrelated thread must not silently access another test's infrastructure. Resource lifetime follows the test and held scope.

`fixture!` defines a named setup snapshot. Load **before first resource use**; later loads of a new starting state fail. Copies cover databases, buckets and Redis, not credentials, config or published messages. Concurrent first users wait for one setup. Fixtures can extend another or be selected for a module; nearest module wins. Plain Tokio tests in such a module must load or explicitly opt out. An unchanged app may reuse fixtures between runs, except those whose setup used Redis.

`settled()` waits up to **30 s** for tracked in-flight requests and queued, active or retrying deliveries with the current test ID. `settled_with` changes the timeout. The [v2.0.6 daemon](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_cli/src/daemon/test/system.rs#L45-L59) sleeps 10 ms between polls and requires 60 ms of observed quiet. It [ignores paused subscriptions](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_cli/src/daemon/test/system.rs#L1696-L1745) and [can fail early](https://github.com/encoredev/encore/blob/31b2a0f537f8e9f6ff5349627692371ae14608b8/crates/encore_cli/src/daemon/test/system.rs#L1816-L1851) after 2 s with only stuck work. Shared mode waits across the app. Detached work after a response is not tracked; a dropped propagation context can route work to shared state and evade the wait. Inspect `system::telemetry` for lost context. An optional managed Chromium session supports frontend tests. The [stable unit-delivery guard](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_sdk_core/src/test_scope.rs#L129) limits one `deliver` to 10,000 messages, not an infrastructure throughput limit.

Sources: [Rust testing guide](https://encore.dev/docs/rs/develop/testing), [test scopes and fixtures](https://encore.dev/docs/rs/runtime/testing), [manual delivery](https://github.com/encoredev/encore/blob/v2.0.6/sdk/rs/encore/src/testing/mod.rs#L121-L177), [suite discovery](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_parser/docs/adr/0016-system-test-suites.md), [system helpers](https://encore.dev/docs/rs/runtime/testing-system), [browser integration](https://encore.dev/docs/rs/runtime/testing-chromiumoxide).

## Provisioning and deployment

The SDK describes **logical** resources. The local daemon supplies development implementations. The optional Encore Platform operates a separate control plane: it combines the model with environment choices such as provider, region, network, capacity and backup policy. A self-hosted image consumes runtime configuration; it does not create a cloud account, database, queue or IAM role.

| Capability | Local development | Managed deployment in the user's cloud | Self-host |
|---|---|---|---|
| Compute | Native app processes, daemon and local gateway | AWS ECS/Fargate or EKS; Google Cloud Run or GKE | Operator runs and scales service images and workers |
| PostgreSQL | Bundled native server by default; Docker/external options | RDS/Aurora, Cloud SQL, or Neon integration | Supply servers, permissions, schema migrations and backup policy |
| ClickHouse | Local on-demand server | [Local validation guide](https://encore.dev/docs/local-validation) names ClickHouse Cloud; do not infer a native RDS or Cloud SQL option | Supply the ClickHouse HTTP endpoint, database and users |
| Messaging | Embedded broker; explicit NSQ remapping is different | AWS SNS topic and SQS queue per subscription, or Google Cloud Pub/Sub | Provision topics, subscription mappings, policy and credentials |
| Objects | Local emulator backed by disk | S3/CloudFront, Cloud Storage/Cloud CDN, or [Cloudflare integration](https://encore.dev/docs/platform/infrastructure/cloudflare) | GCS, S3 or compatible endpoint; operator configures release policy, bucket permissions and CDN |
| Redis | Embedded implementation | ElastiCache or Memorystore | External Redis or configured in-memory option, with the corresponding durability trade-offs |
| Cron | Manual or explicit local opt-in | Encore Platform scheduler, not a timer inside each replica | External scheduler and private authenticated delivery |
| Secrets | Local file and optional synced values | AWS Secrets Manager or GCP Secret Manager | Operator-supplied runtime references |

**Managed-only workflow.** `encore platform link` associates the app. A configured branch push, manual trigger or `encore deploy new` can build, run tests, reconcile resources and grants, wait for optional infrastructure approval, then roll out. Failed tests prevent deployment. Removing a declaration does not authorize destroying production data: stateless resources can be cleaned up; unused stateful resources require confirmation. The Platform documents drift detection against provider state before reconciling pending changes. Connecting a cloud account is distinct from [importing existing resources](https://encore.dev/docs/platform/infrastructure/aws/import-sns-topic).

**Actual enforcement boundary.** The Platform grants permissions to workload identities, not abstract source files. Services sharing a workload can share the union of grants. Database roles apply inside Postgres, with container credentials carrying the necessary memberships. AWS and GCP IAM and networking differ; for example, Memorystore has no equivalent of ElastiCache's per-user control. A metadata graph by itself is neither an IAM policy nor proof of runtime isolation.

**Plans and availability.** Local and self-host workflows do not require managed deployment. The Platform's own hosted development option is subject to usage/fair-use limits and does not promise business-critical persistent-storage reliability. Own-account deployment requires a paid plan (Pro or Enterprise in the snapshot) plus provider charges and delegated IAM access. Eligible GitHub PR previews on those plans use Encore Cloud by default and are torn down on close/merge; own-cloud previews are documented as Enterprise. Managed build/test history, deployment approvals, provisioned IAM, cloud previews, secret replication and the Platform Dashboard require control-plane services; they do not appear merely by installing the Rust crate. Already deployed services are designed to run independently of control-plane availability. Do not extend that statement to triggering new deployments or new managed cron invocations.

Sources: [infrastructure by environment](https://encore.dev/docs/platform/infrastructure/infra), [connecting a cloud account](https://encore.dev/docs/platform/deploy/own-cloud), [managed build and rollout](https://encore.dev/docs/platform/deploy/deploying), [IAM](https://encore.dev/docs/platform/infrastructure/iam), [drift, deletion and control-plane separation](https://encore.dev/docs/platform/infrastructure/managing-infrastructure), [preview environments](https://encore.dev/docs/platform/deploy/preview-environments).

## Self-hosting

### Build artifact versus runtime environment

The CLI's [build guide](https://encore.dev/docs/self-host/build) and [CI guide](https://encore.dev/docs/self-host/ci-cd) describe a two-stage handoff:

```sh
encore build docker --tag 'shelf-{name}:candidate' --metadata-out ./build-meta
encore build infracfg ./build-meta --output 'infra.{image}.json'
```

1. **Build.** The CLI compiles on the host for the selected platform (default `linux/<host-arch>`). Docker output defaults to one image per service and includes workers. Use `{name}` for multiple tags. `encore.build.toml` can group compatible services sharing a base image; `--group-by-base-image` groups automatically. `--native` avoids buildx assembly, `--push` targets a registry instead of loading locally. `build oci` emits OCI layouts; `build dist` emits release artifacts and static frontends. `--include` controls optional runtime integrations (`all` by default, `none`, `cloud:aws`, `cloud:gcp`). Configuring a provider later cannot add missing compiled support.
2. **Configure.** `build infracfg` consumes one or more metadata directories. It assembles route tables, hosted components, environment metadata, service discovery, auth, applicable app config and environment variables. `--env` defaults to `self-hosted`, `--env-type` to `production`; `preview` selects preview overlays but maps to `ephemeral` in runtime metadata. `--service-url` defaults to `http://{image}:8080`, `--auth-key-env` to `ENCORE_SERVICE_AUTH_KEY`. Set actual origins and external resource bindings before launch.
3. **Launch.** Mount JSON via `ENCORE_INFRA_CONFIG_PATH`, or supply encoded runtime config through `ENCORE_RUNTIME_CONFIG`/`ENCORE_RUNTIME_CONFIG_PATH`. The entrypoint is `/encore/bin/supervisor`. The container edge chooses `ENCORE_LISTEN_ADDR`, then `PORT`, then 8080. Child processes get assigned addresses and their runtime configuration. The supervisor orchestrates startup, readiness, restarts and reverse-order shutdown. A single coded gateway may own the external listener; otherwise the supervisor can handle built-in routing and dispatch to gateway programs.
4. **Operate.** Apply exported SQL migrations from `migrations/<database>/` before a new image starts. Arrange cron POSTs separately. Supply network isolation, credentials, permissions, delivery resources, retention, persistent volumes where needed, TLS, autoscaling, backups and monitoring. An image is not a database migration job, a queue provisioner or a scheduler. CI for a linked app can need CLI authentication; do not embed CI credentials in build output.

**Source discrepancy worth testing.** The [live infrastructure guide](https://encore.dev/docs/self-host/configure-infra) describes placeholder infrastructure entries. The [2.0.6 generator](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_cli/src/infra.rs#L812-L877) emits topology/config and placeholder origins but does not construct a complete database, bucket, Redis, topic or secret inventory there. Check the actual output against the model rather than assuming missing keys mean a resource is unused. Similarly, `hosted_workers` is emitted by the generator even though the [published infrastructure schema](https://encore.dev/schemas/v2/infra.schema.json) inspected for this snapshot does not enumerate it. Editor schemas are not a substitute for release-specific parser/runtime validation.

### Runtime binding checklist

| Keys | Meaning and checks |
|---|---|
| `metadata`, `graceful_shutdown`, `hosted_services`, `hosted_gateways`, `hosted_workers` | Environment identity, shutdown budget and placement for this image. Worker names are `<service>.<worker>`. Each service should map to one image in the topology. |
| `services`, `gateways`, `frontends`, `app_configs` | Routes, per-service `env`, public origins, path/CSRF/CORS overrides, resolved application values. First origin is canonical; at most one gateway can have a subsequent `"*"` catch-all origin. The sole gateway gets it in generated configs. This host fallback is distinct from path exposure. |
| `service_discovery`, `auth` | Remote name → `base_url` plus optional auth override; services in one image are wired automatically. Key-based signing authenticates metadata **between containers**, not application users. `--unsigned`/`noop` entrusts private calls to the network; a public-facing gateway still treats unsigned traffic as public. Never expose an unsigned private service listener to untrusted networks. |
| `sql_servers`, `clickhouse_servers` | Exactly one configured Postgres mapping per declared database. Supply host, database/user mapping and TLS. Omitted Postgres TLS config can permit plaintext fallback; specifying a CA requires TLS. Cloud SQL `gcp_iam` uses an IAM database user and TLS instead of a password. ClickHouse uses HTTP(S) URLs and database/user mappings. |
| `redis` | Server, logical database/index, auth, key prefix and TLS, or explicit `in_memory` (default false). Unlike Postgres the documented Redis default requires TLS. |
| `pubsub` | Provider type `nsq`, `gcp_pubsub` or `aws_sns_sqs`. Map logical names to actual broker topics and subscriptions. GCP push needs ID, service account and matching JWT audience. AWS needs the SNS topic ARN and queue URL. |
| `object_storage` | `gcs` or `s3`; optional custom S3 endpoint and `force_path_style` for compatible services such as MinIO. Public buckets require `public_base_url`. URL construction appends the object key, not the storage `key_prefix`. |
| `secrets`, `services.<name>.env` | Prefer `{"$env":"VARIABLE_NAME"}` references rather than checked-in values. Service variables override the container environment for that service's processes. Secret templates resolve at startup. |
| `tracing`, `logs`, `metrics` | OTLP HTTP/protobuf or gRPC destinations. No destinations means no remote export, not no context propagation or console output. Head ratio defaults to 1 with most-specific rule winning; cache key capture defaults off. Metrics default to cumulative temporality and 60 s export interval. |

Sources: [infra configuration](https://encore.dev/docs/self-host/configure-infra), [generator defaults](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_cli/src/infra.rs#L68-L149), [supervisor responsibilities](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_cli/src/daemon/build/docs/adr/0007-the-supervisor-is-the-containers-edge.md), [network trust boundary](https://github.com/encoredev/encore/blob/v2.0.6/crates/encore_gateway/docs/adr/0007-noop-trusts-the-network-where-no-public-request-arrives.md).

## Acceptance tests

These are proposed black-box comparisons, not instructions to duplicate Rust internals. Start with one small reference app: `catalog` owns a Postgres `books` database, private `covers` bucket and `book.added` topic. `indexer` consumes the topic in a `search` worker. `reports` reads `books` by name. `edge` publishes only `/books` and `/books/{id}`. Add ClickHouse, Redis, a second gateway or a second subscriber only in tests that require them.

Record the CLI build, SDK lockfile version, provider/driver, environment, effective settings and test mode. Compare normalized graphs, grants, routes, status/body/headers, stored state and ordered observations. Discard unstable IDs, timestamps and port numbers except where equality or uniqueness is the assertion. Use fake credentials, disposable storage and bounded waits. A passing local case does not prove a provider-specific guarantee.

### Model and network

| ID | Stimulus | Required evidence |
|---|---|---|
| M1 | Move the `books` declaration to another file while keeping its name and adjusting the migration path. Bind it in `reports`. | Still one database; distinct source bindings. `reports` gets reader operations from `.read()` and direct `catalog` queries get writer operations. A rename of the logical ID is visible as a different resource. |
| M2 | Try a local constructor, computed name, duplicate option, `a-b` plus `a_b` buckets, unresolved `named`, stored resource alias, call from unowned code and indirect service lookup, one fault at a time. | Each fails before provisioning, at the offending location. Duplicates show the earlier definition. A service-created handle passed to the same helper succeeds. A test helper alone adds no production grant. |
| M3 | Declare only an HTTP spec; add a gateway with no rules; then add `/books/{*tail}` and finally `/books`. | Direct service access works throughout. Gateway initially returns 404, then reaches `/books/7` and `/books/` but not `/books`, finally reaches all three. No method-level filtering inferred from HTTP spec metadata. |
| M4 | Add a literal `/books/latest`, parameter and catch-all. Repeat an identical rule, then give another service the equivalent parameter template. Rewrite `/v2/{id}` to `/books/{id}` with a query. | Most specific route wins, duplicates collapse, indistinguishable targets fail. Rewritten path and query arrive intact; a destination using an unbound parameter is rejected. |
| M5 | Use OpenAPI without `operationId`, external refs, executable GraphQL in SDL, or an unknown gRPC method. Then replace with valid documents and generate clients twice. | Invalid inputs fail; regeneration is stable. Internal operations are callable from generated service clients but absent from the gateway client. HTTP passthrough has no fabricated typed method. |
| M6 | On a coded gateway record hooks A and B, a short-circuit and a timed-out required hook. Submit an untrusted credentialed cross-origin write and an invalid path under default settings. | Request order A→B, response B→A; short-circuit never invokes the target. Default timeout fails closed (503). Cross-origin write fails 403, invalid path 400, before service execution. CORS disabled alone does not disable CSRF. |
| M7 | Give a peer a prefixed base URL; call with and without an initial slash. Set a request field, make a nested call and redirect a test request to a controlled external origin. | Both peer paths keep the prefix. Nested work receives the field and trace. No request-context value reaches the external origin. A field supplied by a public client cannot replace a gateway-established identity. |
| M8 | Set encoded fields exactly at and just over 4 KiB, 1 KiB for a `.pubsub()` field, and 8 KiB aggregate. Run parallel requests with distinct tenants. | In-range values round-trip; excessive values fail at set time. No tenant crosses requests. Subscribers receive only opted-in fields. |
| M9 | Violate a deny policy on a database writer, then downgrade it to warn. | Both findings identify the service/resource edge. Local run continues. Policy check fails only for deny in this pair. |

### State and delivery

| ID | Stimulus | Required evidence |
|---|---|---|
| D1 | Provision SQL migrations 2 and 10 plus a nonmatching file. Restart. Add a deliberately failing migration in a disposable instance. | Numeric order, no replay of applied files. Uncommitted Postgres batch rolls back; dirty state blocks further migration. ClickHouse can retain the first successful statement of a failing file. |
| D2 | Exercise zero, one and two rows; drop an uncommitted transaction; write using a read-only connection string. | `query_one`/`query_opt` differ on zero, both reject two. Dropped changes invisible. Read connection rejects writes with `25006`. |
| D3 | Race two create-only uploads. Read `abcdef` at range `1..4`; update metadata then conditionally replace content, then try the stale revision. Interrupt a streamed upload. | One creator wins, one precondition failure. Range yields `bcd`. Metadata alone preserves the comparison; stale content revision fails. No partial object appears. A private public-URL request fails. |
| D4 | Exercise versioned overwrites, signed URL defaults, retention extension/shortening and lifecycle rules with 29- vs 30-day infrequent transitions. | Older version still readable; signed URLs default to one hour and reject an excessive TTL. Retention cannot be shortened. Invalid transitions fail at parse time. Verify S3 marker/R2 exceptions separately on the relevant provider. |
| D5 | Reuse a key in two Redis namespaces. Queue an invalid slot between writes, then a valid pipeline with WRONGTYPE before a write. Race a watched transaction, force 64 conflicts, then drop an EXEC acknowledgement. | No cross-namespace reads. Local refusal sends nothing; a server error fails the batch but the later write runs. Only conflicts retry; commit once, abort after persistent contention, never replay an uncertain EXEC. |
| D6 | Publish one event to two matching subscriptions and one filtered-out subscription. Fail one handler until the attempt budget is exhausted. | Independent matching deliveries with the same topic ID; no filtered delivery. One succeeds without waiting for the other. Failed item becomes releasable dead letter. Verify provider-specific minimum attempts separately. |
| D7 | Publish A1, A2 and B1 keyed by entity. Make A1 fail, then dead-letter and release it. Batch an empty key and separately 1,001 valid messages. | A2 does not pass A1 while A1 is pending; B1 can progress. Released A1 joins the tail. Both invalid batches send nothing. In a separate provider-failure test, retain per-item successes. |
| D8 | Replay a business event with two successful publishes, including on an `.exactly_once()` topic. Simulate successful database commit followed by publish failure. | No assumption of publish deduplication or cross-resource rollback. Assert idempotency or recovery only when the application explicitly implements it. |
| D9 | Validate `45m`, `7h`, `24h`, a five-field UTC cron and a six-field schedule. Trigger a job twice with the same execution ID. | `7h` and six fields rejected; valid intervals anchored at UTC midnight. No default timer in local run/test. Manual POSTs have empty bodies and the repeated execution ID. Deduplication is the handler's responsibility. |

### Lifecycle, isolation and operations

| ID | Stimulus | Required evidence |
|---|---|---|
| O1 | Overlay a nested config, replace a list, delete a key with JSON `null`, change a valid value while holding a snapshot, then submit an invalid update. | Correct merge and default restoration. Old snapshot remains coherent, next valid read changes without restart, invalid update preserves the last good value. Invalid initial config blocks startup. |
| O2 | Use fake service-local values with the same secret name. Override one in a test. Separately exercise unset and empty values on the chosen release. | Values stay scoped. Debug output hides contents. Missing required local value is empty, missing deployed value fails on read. Only the newer optional API distinguishes unset from configured empty. |
| O3 | Run two tests concurrently against the same fixture and key names. Change rows, objects and Redis in one. Ask a peer for data and explicitly deliver a failing event twice. | Independent copies, peer 501, no implicit consumer. Second explicit delivery sees attempt 2 regardless of the production retry schedule. Loading a fixture after first use fails. |
| O4 | Repeat as system tests, propagating the test ID through HTTP and an event. Wait for `settled` across an empty snapshot followed by a late delivery; use an unrelated worker loop in a separate shared-data suite. | Real peer response and eventual persisted consumer effect in the initiating test only. No manual delivery needed. Background work without test context is not mistaken for isolated work. Require a fresh 60 ms of quiet after the delivery. A timeout reports outstanding work or insufficient quiet. |
| O5 | Start two worktrees from one default namespace. Detach and reattach; edit a shared dependency. Compare a smoke check with service tests. | Different ports/sessions, copied starting data but empty queues, independent writes. Detach preserves the session; affected dependents rebuild. Smoke check can see checkout data; service tests cannot. |
| O6 | Trace a gateway → service → peer → publish → delivery chain with a synthetic sensitive field. Observe a worker shutdown while a handler still uses SQL. | Correlated logs/spans; redaction in deployed mode or with `--redact` does not mutate live payloads. No new fetches after drain starts; active work can finish before infrastructure closes. Separate deadline overrun yields failure, not false success. |
| O7 | Build two images and a grouped image, generate runtime bindings for development and preview, inspect metadata and run against disposable infrastructure. | No real credentials embedded. Correct remote discovery vs co-location, component/worker placement, canonical gateway origins and preview overlay. Explicitly supplied migration and scheduler steps are necessary. Validate actual bindings, not just generator exit status. |
| O8 | In an authorized managed sandbox compare the per-service usage graph with the granted identities for split and grouped workloads. Remove a stateful declaration from a proposed change only. | Distinguish logical permissions from workload union, show pending IAM changes and require explicit confirmation before stateful deletion. Without such a sandbox mark managed behavior **unverified**, not locally proven. |

For repeatable comparisons, use the [versioned SDK integration tests](https://github.com/encoredev/encore/tree/v2.0.6/sdk/rs/encore/tests) for concrete outcomes and the [live Rust documentation index](https://encore.dev/docs/rs/llms.txt) to detect drift. Record differences as **version-specific**, **provider-specific**, **not supported**, or **not yet verified**. In particular, do not describe a simulated local grant, queue, test clock or telemetry sink as a managed-cloud guarantee.
