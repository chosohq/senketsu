# Using the runtime

## Three boundaries

`Catalog` contains data safe to publish locally. `Application` dispatches the service selected by the compiled public router. `Inspector` has a separate method for each privileged local operation. The CLI reads the plan with jq, not a source regex, and creates local resources from the same names. The application is responsible for constructing the plan. It is not a static analysis of every call site.

A service entry has a name, an optional domain, folder and description, the services it calls, and its routes. A resource has a `kind`, `name`, owning `service` and optional `detail`. Subscriptions name their topic in `detail`; jobs use a schedule string. For other resources `detail` is a non-sensitive description. Use the same handles to declare names and do work, as in [the storefront](../examples/storefront/main.blood). The demo runs four logical services in one process. A catalog is not a sandbox.

`configure` returns `None` after printing the validated `plan` and `Some(runtime)` to serve. It resolves `PORT` (default 9400), `SENKETSU_DEV=1` and `SENKETSU_BIND_ALL=1`. Development and binding all interfaces together are refused. Without development mode the dashboard routes and assets are not loaded.

In development the runtime snapshots the [generated dashboard](../bin/README.md#local-development) from `dashboard/.output/public` or a trusted `SENKETSU_DASHBOARD` directory at startup (32 MiB total, up to 4,096 assets). It mounts `/` and exact static file paths, not a catch-all. Browser hash links stay on `/`; unknown paths still return 404. Fingerprinted Nuxt assets are privately cacheable, while HTML, build metadata and `/dev/*` responses use `no-store`. Keep executable scripts in same-origin files for the dashboard's content security policy. Developer POSTs require `X-Senketsu: dashboard`.

The [external profile](../deploy/secure/README.md) sets `SENKETSU_SECURITY_PROFILE=external`, prevents both developer mode and wildcard binding, and limits discovered peers and the database and cache adapters to dedicated loopback providers. The storefront runs migrations separately under a different PostgreSQL identity in this mode. Use `deploy`, not `run`, for this stack.

`senketsu.deployment_target()` reads `SENKETSU_TARGET` (`self-hosted` by default, or `aws`/`gcp`). Unknown targets and cloud targets without external security fail validation. On a cloud target the storefront loads `ReportsKey` through the [cloud SDK](../sdk/cloud/README.md) before serving and starts no local receipt consumer. A separate Blood `worker` relays committed outbox entries and consumes the cloud subscription. The API still dispatches the daily job. See [delivery and recovery](../deploy/targets.md#delivery-and-recovery) for duplicate handling and failure modes.

An app can supply `Lifecycle.Idle` and `Inspector.None` if it needs no background actions or management operations. `Runtime.run` composes the service router, optional dashboard and HTTP listener. `Server.listen` is available separately for an existing `http.App`. `/healthz` is liveness; `/readyz` calls `Lifecycle.ready`. The storefront checks PostgreSQL and Redis. The default server limits requests to 64 KiB, accepts up to 512 open connections and allows five seconds to drain on SIGTERM or SIGINT. Background handlers should have explicit work and time limits. An inline handler executing a blocking operation can still delay shutdown.

## Calling another service

An outgoing application call requires the target in the caller's `calls` list. `plan.resolve("checkout", "pricing")?` reads the operator-supplied `SENKETSU_SERVICE_PRICING` origin. Provide `http.Client` at the root. `client.call<Input, Output>(mut ctx, "POST", "/quote", input)?` uses JSON, a five-second total timeout and a 1 MiB response limit, and fails on non-2xx status or invalid output. `GET` and `HEAD` send no body. The helper does not follow redirects. Treat service URLs as trusted configuration, never as request parameters. Providing a literal origin via `plan.client` does not forward request fields.

The public gateway does not accept caller-supplied identity or trace headers as internal context. For authenticated internal transports, set `RequestInfo.parent` to the peer's `traceparent` and explicitly import the fields you accept. For example:

```blood
let tenant: senketsu.RequestField<str> = senketsu.RequestField { name: "tenant", pubsub: true }
tenant.set(mut ctx, "north")?
let current = tenant.get(ctx)?
```

Resolved clients attach `x-senketsu-meta-ctx-<name>` as unpadded base64url JSON. `tenant.from_peer(mut ctx, req)?` decodes a known header on a **trusted** inbound request. The library does not authenticate peers. Do not use this setter on an internet-facing handler. There are at most 64 fields, 4 KiB per encoded value (1 KiB for `pubsub`), and 8 KiB total encoded values. `ctx.message_fields()` returns only opted-in attributes; explicitly include that map in your message schema and decode it on receipt. These values are not included in a `Trace`.

## Instrumentation

The gateway records method, service, status and route **pattern** and returns `X-Trace-Id`. Use `ctx.begin(senketsu.Operation { service: "orders", name: "SELECT orders", kind: "database", resource: "orders", detail: template })` and `ctx.end(ok)` around downstream work. Record static SQL templates and low-cardinality names, never argument values, payloads, URLs with credentials or arbitrary errors. `ctx.log` is for safe diagnostic text. Automatic tracing of arbitrary third-party calls is not provided.

`Telemetry.Local` keeps an in-process journal of at most 200 traces and 2 MiB of serialized records, with at most 128 spans per trace. Completed records larger than 256 KiB are counted but not retained. `GET /dev/metrics` reports request/error counters, accumulated durations and retained bytes; completion counts include background work. [OTLP](../sdk/export/README.md) is an opt-in layer. Flush before tearing down the provided client and layers.

## Storefront invariants

- The input is a shopper name, total in integer minor units and a currency in the [checkout policy](../examples/storefront/checkout.json). The API is a demonstration, not a payments service. Orders are immutable through the API. A repeated create is **another order**.
- The insert and publication share one PostgreSQL transaction. The receipt consumer claims work in bounded batches, writes by order ID with a create-only precondition and then acknowledges. A retry can see an existing receipt. An upload failure schedules another attempt. A read can return 404 before delivery.
- A single-order read uses a 60-second Redis cache. Cache failures fall back to Postgres. Direct SQL edits can make a cached order stale. The list returns up to 100 orders newest first.
- `daily-summary` counts by currency. It is manual locally, scheduled at midnight UTC in the non-development example. A unique execution ID prevents retried executions from duplicating report rows. This scheduler does not elect a leader or persist missed ticks.
