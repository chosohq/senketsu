# Release status

**Suitable for local evaluation with synthetic data. Not cleared for production.** The [comparison](encore-rs.md#acceptance-tests) defines more than a list of APIs. Each row here names what can be exercised and where the comparison stops. None of the tests certify customer workloads or a cloud deployment.

**Upgrade the broker before workers.** Run the matching release's `broker_schema` and registration step with the migration identity. In the split example this uses the matching `senketsu-storefront` migration image, not the worker image. The new `paused` column defaults to false. Old workers ignore it, and old publishers don't understand the new expression filters. Drain old processes before enabling those features. Keep the delivery history trigger confined to disposable development databases.

| Reference scenarios | Implemented here | Not equivalent yet |
| --- | --- | --- |
| M1–M4 · app model | Compiled Blood catalog, [static discovery across local packages](../codegen/discovery/README.md), ownership and declared use checks, domain and call graph, [path rules and rewrites](../sdk/routing/README.md) | Complete manifest semantics, all SDK operations, arbitrary aliases and dynamic resource use |
| M5–M9 · calls and policy | [Bounded OpenAPI JSON and YAML](../codegen/README.md), [GraphQL](../codegen/graphql/README.md) and [unary and streaming gRPC](../sdk/grpc/README.md) subsets, [authenticated private calls](../sdk/peers/README.md), ordered gateway hooks, origin checks, W3C context, opted-in event fields, [policy lint and permission previews](../policy/README.md) | Full API specs, production streaming transport, cancellable hook deadlines and automatic runtime policy enforcement. Context fields are not identity proofs. |
| D1–D2 · SQL | PostgreSQL migrations, drift checks and rollback, separate migration/runtime and reader identities, [opt-in replica selection and failover at checkout](../sdk/database/READERS.md#replica-routing), typed row cardinality, [ClickHouse dirty migrations](../sdk/clickhouse/README.md) | Managed discovery, lag monitoring, fencing and promotion; ClickHouse clustering, native protocol and automatic recovery |
| D3–D4 · objects | Local [ETag and revision conditions, streaming writes, versioned ranges, holds, lifecycle previews and opt-in execution](../sdk/storage/CONDITIONS.md); [S3 and Cloud Storage adapters](../sdk/cloud/README.md) with opt-in metadata, conditions, ranges, versions and signed links | Live URL acceptance and IAM, large streaming and multipart transfers, provider versioning setup, R2, automatic tier migration, provider immutability and cross-host file coordination |
| D5 · Redis | [Namespaced typed commands, pooled connections, pipeline results and up to 64 WATCH attempts](../sdk/jobs/REDIS.md) | Cluster and replica routing, IAM refresh, blocking operations, stream consumer groups and arbitrary scripts |
| D6–D8 · events | [PostgreSQL fanout](../sdk/broker/README.md) with JSON, UTF-8, raw bytes and Protobuf, checked attribute expressions, prevalidated batches, per-key ordering, lease renewal, retention and confirmed acknowledgements; [release](inspect.md#pubsub) wakes retries in place, requeues dead letters at the tail or discards filter exclusions; cloud outbox, SNS/SQS and Pub/Sub pull, ack and retry | Backlog reconciliation on filter change, live cloud broker verification, cloud ordering/filtering, full CEL, schema compatibility and cloud encoding parity. Confirmed acknowledgements are not publish deduplication or exactly-once processing. Consumers must tolerate redelivery. |
| D9 · jobs | UTC cron and aligned intervals, manual replay, [durable missed runs and fenced leases](../sdk/jobs/DURABILITY.md), idempotent report insert | Remote delivery, managed scheduler failover. The example dispatches in process. |
| O1–O2 · settings | Scoped redacted secrets, explicit local/test defaults, [local dotenv and private TOML reload](settings.md), cloud secret reads, [layered JSON and validated snapshot reloads](../sdk/storage/CONFIG.md) | Coordinated cross-process updates, full configuration language, platform-managed overlays and live IAM verification |
| O3–O5 · developer experience | [Explicit per-test scopes](../sdk/testing/README.md) with isolated SQL, Redis and buckets, manual and automatic event delivery, tracking and settlement; [detached watch sessions](sessions.md), [stopped namespace forks and smoke checks](namespaces.md), [CLI inspection](inspect.md) and [read-only stdio MCP](../cli/mcp/README.md) | Transparent interception, automatic process discovery outside the session registry, cached fixture clones, automatic copy-on-write, platform and HTTP MCP |
| O6 · telemetry | Nuxt trace waterfall joins publishes and deliveries. Structural logs, optional OTLP traces, [scoped application metrics](../sdk/metrics/README.md), worker drain and bounded local journal with `run --redact`. [Opt-in OpenAPI policy](../sdk/export/README.md#openapi-recording) suppresses endpoint text and masks explicit JSON log copies. | Automatic payload capture, general protocol redaction, instrumentation of arbitrary libraries and managed log/metric storage |
| O7–O8 · deployment | [Three targets](../deploy/targets.md), [workspace image builds](../deploy/workloads/README.md), [isolated Compose workloads](../deploy/isolated/README.md), [provider operation grants](../deploy/roles/README.md), Kubernetes, Terraform previews, automatic HTTPS, [managed data authentication](../deploy/managed/README.md), [private admin roles and audit events](../sdk/access/README.md), [local recovery drills](../deploy/operations/README.md) | Live IAM, clusters, public ACME and DNS validation, managed previews, production rollout, enterprise federation and durable audit storage |

## How to verify

On pull requests and pushes to `main`, all five [Actions jobs](../.github/workflows/check.yml) must pass.
`verify` runs `bin/senketsu test` for both storefront and hello, including fresh Blood proofs and live HTTP tests for each.
It also checks the storefront policy, live debugger and PostgreSQL migration CLI.
`cli` runs the discovery, generation and local development suites in a separate checkout.
`isolation` builds the storefront and provider images once on its runner for the role, multi-worker, recovery and managed-data tests.
`resilience` covers private networks, data services, code generation and workloads; `deployment` validates charts, local ACME and Terraform.
No job uses another job's build output or proof results.

Use the [root instructions](../README.md#verify) on a clean checkout. The container smoke test requires local Docker, the image built from this revision, and no external account:

```sh
bash tests/container.sh
bash tests/external.sh
```

The first test creates a disposable network, volume, PostgreSQL and Redis. It starts the service with a read-only root filesystem and no Linux capabilities, checks readiness and that the developer API isn't mounted, submits an order, verifies its receipt and checks clean shutdown. It restarts the container and verifies both the order and object persisted. The second exercises the [external security profile](../deploy/secure/README.md) against certificate-authenticated PostgreSQL, Redis and ingress. Cleanup runs on exit. For Terraform validation, run the [offline plan and mock tests](../deploy/README.md#verification). `bin/senketsu plan` emits the same document as `/dev/catalog` without opening the HTTP listener.

The [full verification sequence](../README.md#verify) additionally exercises:

- `tests/deploy.sh`: the three Compose targets with public TLS off, staging and production, plus invalid target/profile combinations.
- `tests/cloud.sh`: includes `tests/external.sh`, tests provider image startup and shutdown without networking, then uses an in-memory bridge fixture for the real Blood API and worker. Separate Go race tests exercise both official cloud SDKs against stub HTTP transports. This is **not** an end-to-end cloud test.
- [Native ACME check](../deploy/acme/README.md): local HTTP-01 issuance, mTLS and anonymous rejection, restart with Pebble paused, and automatic certificate replacement with and without a restart. No public CA calls.
- `tests/chart.sh`: renders and validates Helm configurations including the optional cloud CPU autoscaler and the separate API/worker identity matrix, then locally checks HAProxy certificate replacement and authentication. It does not run a cluster, metrics server, identity webhook or cert-manager controller.
- `tests/peers.sh`, `tests/codegen.sh` and `tests/policy.sh`: real isolated mTLS calls, identical internal and gateway client snapshots from equivalent [OpenAPI JSON and YAML](../codegen/README.md) and live loopback calls, policy findings and baseline changes. These are explicit SDK and CLI contracts, not a compiler proof about every use.
- `tests/graphql.sh`, `tests/sessions.sh`, `tests/debug.sh` and `tests/workloads.sh`: generated client calls, two simultaneous Nuxt-backed checkouts, live trace linkage and read-only queries, compiled storefront grants and three local library images.
- `tests/namespaces.sh` copies stopped checkout data into two independent worktrees, exercises HTTP smoke checks and checks for queue isolation and rollback on a failed copy.
- `tests/settings.sh` and `tests/settings-watch.sh` check isolated file loading, invalid updates and foreground and detached reloads. `tests/debug.sh` exercises the queue inspector, including pause, dead-letter release, delivery and read-only preview mode.
- `tests/replicas.sh` uses a disposable primary and streaming standby, stops the primary and promotes the standby. It verifies failure behavior without replaying application queries.
- `tests/images.sh`, `tests/roles.sh` and `tests/isolated-cloud.sh`: build native entries, verify role denials, enforce distinct mTLS database users, restart the API and worker separately and deliver using local files and two provider emulators.
- `tests/access.sh` checks default-deny administrative routes and rotating credentials in a private network. `tests/grpc-streaming.sh` exercises all three stream directions over loopback h2c, including an independent bidirectional client.
- `tests/scaffold.sh` adopts an existing workspace member and runs a generated two-service app. `tests/permissions.sh` checks offline AWS and GCP role previews and rejects operation grants outside declared access.
- `tests/discovery.sh` checks compiler-derived grants against the native catalog and rejects unsupported access. `tests/grpc.sh` uses `protoc` and curl with HTTP/2 to verify a Blood server and generated client over loopback.
- `tests/multiworker.sh`: includes the cloud fixtures, commits twelve orders before starting three workers, rejects one publish, stops and restarts the workers, delivers duplicates and checks receipt bytes, empty outbox, parent span links and absence of the synthetic shopper in structural logs.
- `tests/managed.sh`, `tests/clickhouse.sh`, `tests/recovery.sh` and `tests/staging.sh`: disposable TLS and authenticated database/cache servers, interrupted ClickHouse migrations, cold restoration, rollback, and the staging tool against local TLS fixtures. A default rollback run changes configuration on the same binary. Supply two images for a true version-to-version test.

## Performance methodology

Build with `BLOOD_CPU=generic bin/senketsu build`, then `docker build -t senketsu-storefront .`. With `wrk` installed, run `SENKETSU_BENCH=1 bash tests/container.sh`. This measures an order read after cache warm-up and a PostgreSQL list with one order, each for ten seconds at 16 keep-alive connections and two client threads. Watch for errors and verify data before interpreting throughput. It is not an internet or TLS benchmark and is not a comparison with Encore.

One run on 2026-12-27 of the original local alpha (before external providers), Linux x86-64, two vCPUs and 8 GiB shared by `wrk`, the storefront and Docker services, Blood 0.0.25, PostgreSQL 17, Redis 7:

| Request | Responses | Requests/s | Median | p99 |
| --- | ---: | ---: | ---: | ---: |
| `GET /orders/1` (warm cache) | 257,007 | 25,448 | 600 µs | 2.30 ms |
| `GET /orders` (one row) | 182,763 | 18,096 | 837 µs | 2.39 ms |

`wrk` reported no socket errors or non-success responses in these runs. The test does not validate every response body during load.

The HTTP router is compiled once. Database and Redis leases are bounded, timed operations use a monotonic clock, and the journal caps spans, rows and encoded bytes. The handler reactor and local worker tick currently perform blocking operations inline. A stalled dependency can delay unrelated work. Run independent sustained concurrency, slow-consumer, outage and restart tests before setting latency or availability objectives.

## Production gates

1. **Toolchain and security.** The external profile keeps TLS and PostgreSQL authentication outside Blood on the reference path. It does not resolve the [upstream compiler limitations](blood.md). Independently review the native boundary, network isolation, service identity, certificate rotation, secret distribution, redaction and ingress.
2. **Access and isolation.** Separate migration privileges from runtime roles, scope each service to required resources, authenticate internal calls, test tenant isolation and keep administrative APIs off the public plane. Replace the sample's optional reports token and public order routes before handling real data.
3. **Provider evidence.** Validate AWS, Google Cloud and self-hosting in isolated, authorized staging environments. Test real permissions, public DNS, issuance and renewal, private key rotation, failover, backups, restores, retries, dead letters, rolling migration compatibility and rollback. A Terraform plan is not that evidence.
4. **Operations.** Define SLOs, data retention, support boundaries, on-call ownership and recovery objectives. Collect load, soak and fault-injection results against representative workloads and audit the build/release supply chain. Independent approval is required before serving customer traffic.
